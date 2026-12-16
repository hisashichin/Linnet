#!/usr/bin/env python3
"""Prepare the local bird model folder used by BirdIdentifier. Development tool; the app never runs Python.

Inputs (not stored in this repository):
  model.safetensors, classes.json   warden123/BirdTrace-FastViT-MA36-10K, CC BY-NC 4.0, non-commercial use only
  reference.csv                     official eBird taxonomy, as kept in a library's ImportLogs/TaxonomyReferences
Needs: torch, numpy, coremltools 9.0, Xcode command line tools.

  convert_birdtrace.py model.safetensors classes.json reference.csv OUTPUT_DIR --taxonomy 2025
"""
import argparse, collections, csv, hashlib, json, pathlib, re, struct, subprocess, tempfile, unicodedata
import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

WEIGHTS_SHA256 = "81d698a8457a9c40d67e6d20d18ebe24f9d164b7083717b9f18a08a99f9f0ca6"
CLASSES_SHA256 = "db040636f828b4d676d2cd7754ca02a56784f58fa4108309fa039dde46394daa"


def load_safetensors(path):
    with open(path,'rb') as f:
        n=struct.unpack('<Q',f.read(8))[0]; h=json.loads(f.read(n)); h.pop('__metadata__',None); buf=bytearray(f.read())
    dt={'F32':torch.float32,'I64':torch.int64}
    out={}
    for k,v in h.items():
        a,b=v['data_offsets']
        out[k]=torch.frombuffer(buf,dtype=dt[v['dtype']],count=(b-a)//(4 if v['dtype']=='F32' else 8),offset=a).reshape(v['shape']).clone()
    return out


class CB(nn.Module):
    def __init__(s,i,o,k,st=1,p=0,g=1):
        super().__init__(); s.conv=nn.Conv2d(i,o,k,st,p,groups=g,bias=False); s.bn=nn.BatchNorm2d(o)
    def forward(s,x): return s.bn(s.conv(x))
class SE(nn.Module):
    def __init__(s,d):
        super().__init__(); s.reduce=nn.Conv2d(d,int(d*0.0625),1); s.expand=nn.Conv2d(int(d*0.0625),d,1)
    def forward(s,x): return x*torch.sigmoid(s.expand(F.relu(s.reduce(x.mean((2,3),keepdim=True)))))
class MobileOne(nn.Module):
    def __init__(s,i,o,k,st=1,p=0,g=1,act=True,scale=True,branches=1,se=False):
        super().__init__()
        s.rbr_skip=nn.BatchNorm2d(i) if i==o and st==1 else None
        s.rbr_conv=nn.ModuleList([CB(i,o,k,st,p,g) for _ in range(branches)]) if branches else None
        s.rbr_scale=CB(i,o,1,st,0,g) if k>1 and scale else None
        s.se=SE(o) if se else nn.Identity(); s.act=act
    def forward(s,x):
        out=0
        if s.rbr_skip is not None: out=out+s.rbr_skip(x)
        if s.rbr_scale is not None: out=out+s.rbr_scale(x)
        if s.rbr_conv is not None:
            for c in s.rbr_conv: out=out+c(x)
        out=s.se(out)
        return F.gelu(out) if s.act else out
class RepMixer(nn.Module):
    def __init__(s,d):
        super().__init__()
        s.norm=MobileOne(d,d,3,1,1,d,act=False,scale=False,branches=0); s.mixer=MobileOne(d,d,3,1,1,d,act=False)
        s.layer_scale=nn.Parameter(torch.ones(d,1,1))
    def forward(s,x): return x+s.layer_scale*(s.mixer(x)-s.norm(x))
class FFN(nn.Module):
    def __init__(s,d):
        super().__init__(); s.conv=CB(d,d,7,1,3,d); s.fc1=nn.Conv2d(d,4*d,1); s.fc2=nn.Conv2d(4*d,d,1)
    def forward(s,x): return s.fc2(F.gelu(s.fc1(s.conv(x))))
class RepBlock(nn.Module):
    def __init__(s,d):
        super().__init__(); s.token_mixer=RepMixer(d); s.convffn=FFN(d); s.layer_scale=nn.Parameter(torch.ones(d,1,1))
    def forward(s,x):
        x=s.token_mixer(x); return x+s.layer_scale*s.convffn(x)
class MHSA(nn.Module):
    def __init__(s,d):
        super().__init__(); s.h=d//32; s.qkv=nn.Linear(d,3*d,bias=False); s.proj=nn.Linear(d,d)
    def forward(s,x):
        B,C,H,W=x.shape; x=x.flatten(2).transpose(1,2); N=H*W
        q,k,v=s.qkv(x).reshape(B,N,3,s.h,32).permute(2,0,3,1,4).unbind(0)
        a=((q*32**-0.5)@k.transpose(-2,-1)).softmax(-1)
        return s.proj((a@v).transpose(1,2).reshape(B,N,C)).transpose(1,2).reshape(B,C,H,W)
class AttnBlock(nn.Module):
    def __init__(s,d):
        super().__init__(); s.norm=nn.BatchNorm2d(d); s.token_mixer=MHSA(d); s.convffn=FFN(d)
        s.layer_scale_1=nn.Parameter(torch.ones(d,1,1)); s.layer_scale_2=nn.Parameter(torch.ones(d,1,1))
    def forward(s,x):
        x=x+s.layer_scale_1*s.token_mixer(s.norm(x)); return x+s.layer_scale_2*s.convffn(x)
class LKB(nn.Module):
    def __init__(s,i,o):
        super().__init__(); s.lkb_origin=CB(i,o,7,2,3,i); s.small_conv=CB(i,o,3,2,1,i)
    def forward(s,x): return s.lkb_origin(x)+s.small_conv(x)
class PatchEmbed(nn.Module):
    def __init__(s,i,o):
        super().__init__(); s.proj=nn.Sequential(LKB(i,o),MobileOne(o,o,1,1,0,1))
    def forward(s,x): return s.proj(x)
class RepCPE(nn.Module):
    def __init__(s,d):
        super().__init__(); s.pe=nn.Conv2d(d,d,7,1,3,groups=d)
    def forward(s,x): return s.pe(x)+x
class FastViT(nn.Module):
    def __init__(s,n):
        super().__init__(); L=[6,6,18,6]; D=[76,152,304,608]
        s.patch_embed=nn.Sequential(MobileOne(3,76,3,2,1),MobileOne(76,76,3,2,1,76),MobileOne(76,76,1))
        net=[]
        for i in range(4):
            if i==3: net.append(RepCPE(608))
            net.append(nn.Sequential(*[(AttnBlock if i==3 else RepBlock)(D[i]) for _ in range(L[i])]))
            if i<3: net.append(PatchEmbed(D[i],D[i+1]))
        s.network=nn.ModuleList(net); s.conv_exp=MobileOne(608,1216,3,1,1,608,se=True); s.head=nn.Linear(1216,n)
    def forward(s,x):
        x=s.patch_embed(x)
        for m in s.network: x=m(x)
        return s.head(s.conv_exp(x).mean((2,3)))


class Prepared(nn.Module):
    """Takes 0-255 RGB, so the app never repeats the normalization."""
    def __init__(s, model):
        super().__init__(); s.m = model
        s.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        s.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))
    def forward(s, x): return s.m((x / 255.0 - s.mean) / s.std)


def name_key(text):
    return re.sub("[^a-z0-9]", "", unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower())


def species(classes, reference):
    by_name = collections.defaultdict(list)
    with open(reference, encoding="utf-8-sig") as f:
        for row in csv.DictReader(f): by_name[name_key(row["PRIMARY_COM_NAME"])].append(row)
    result = []
    for item in json.load(open(classes)):
        rows = by_name.get(name_key(item["species_name"]), [])
        exact = [r for r in rows if r["CATEGORY"] == "species"] or rows
        if len(exact) != 1: raise SystemExit(f"No single eBird taxon for {item['species_name']}")
        r = exact[0]
        result.append({"index": item["index"], "ebirdCode": r["SPECIES_CODE"], "scientificName": r["SCI_NAME"],
                       "englishName": r["PRIMARY_COM_NAME"], "category": r["CATEGORY"]})
    return result


def sha256(path): return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()


def main():
    p = argparse.ArgumentParser(); p.add_argument("weights"); p.add_argument("classes"); p.add_argument("reference"); p.add_argument("output")
    p.add_argument("--taxonomy", required=True); a = p.parse_args()
    if sha256(a.weights) != WEIGHTS_SHA256 or sha256(a.classes) != CLASSES_SHA256: raise SystemExit("Checksum mismatch")
    out = pathlib.Path(a.output)
    if out.exists(): raise SystemExit(f"Refusing to overwrite {out}")
    labels = species(a.classes, a.reference)
    model = FastViT(len(labels))
    model.load_state_dict({k.removeprefix("backbone."): v for k, v in load_safetensors(a.weights).items()}, strict=True)
    with torch.no_grad(): traced = torch.jit.trace(Prepared(model.eval()).eval(), torch.rand(1, 3, 384, 384) * 255, check_trace=False)
    ml = ct.convert(traced, inputs=[ct.ImageType(name="image", shape=(1, 3, 384, 384), color_layout=ct.colorlayout.RGB)],
                    outputs=[ct.TensorType(name="logits", dtype=np.float32)], minimum_deployment_target=ct.target.macOS14,
                    compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
    ml.license = "CC BY-NC 4.0"; ml.author = "BirdTrace"
    out.mkdir(parents=True)
    with tempfile.TemporaryDirectory() as tmp:
        package = pathlib.Path(tmp) / "BirdTrace.mlpackage"; ml.save(str(package))
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(package), str(out)], check=True, stdout=subprocess.DEVNULL)
    (out / "species.json").write_text(json.dumps(labels, ensure_ascii=False))
    (out / "manifest.json").write_text(json.dumps({
        "name": "BirdTrace FastViT-MA36", "version": "10K", "license": "CC BY-NC 4.0 (non-commercial use only)",
        "attribution": "BirdTrace, warden123; FastViT architecture by Apple", "source": "https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K",
        "weightsSHA256": WEIGHTS_SHA256, "taxonomyVersion": "eBird " + a.taxonomy, "classCount": len(labels)}, indent=2))
    print(f"{len(labels)} classes -> {out}")


if __name__ == "__main__": main()
