# Building Linnet

English · [简体中文](BUILDING.zh-CN.md)

You need Xcode; development and tests use macOS 27.2 and Xcode 27.2. [Sparkle](https://sparkle-project.org) is the only dependency, and Xcode fetches it on the first build. The opening animation is drawn with Metal. If the build stops with “missing Metal Toolchain”, install it once (about 840 MB):

```sh
xcodebuild -downloadComponent MetalToolchain
```

## Run it from Xcode

Open `NatureAtlasStudio.xcodeproj`, choose the scheme `NatureAtlasStudio` and press ⌘R. The project keeps the app's former name. This development copy has its own library in `LocalLibraries/XcodeRun` and does not touch the one you use every day.

## Build the everyday app

```sh
xcodebuild -project NatureAtlasStudio.xcodeproj -scheme NatureAtlasStudio \
  -configuration Release -derivedDataPath .build/xcode build
```

The app is `.build/xcode/Build/Products/Release/Linnet.app`. It opens the same library as the released app and checks for updates too; an update replaces it with the released version.

## The bird model

The released app comes with the model, this repository does not. Without it everything else works, and you look species up by hand. To convert it yourself:

1. Download `model.safetensors` and `classes.json` from [BirdTrace-FastViT-MA36-10K](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K). The model is CC BY-NC 4.0: no commercial use.
2. Get the eBird taxonomy as CSV, 2025 version, from the downloads of the [Clements Checklist](https://www.birds.cornell.edu/clementschecklist/).
3. In a Python environment with `torch`, `numpy` and `coremltools` 9.0, run:

```sh
python3 Scripts/convert_birdtrace.py model.safetensors classes.json eBird_taxonomy_v2025.csv \
  LocalModels/BirdTrace --taxonomy 2025
```

Build again and the model goes into the app. You can also choose the converted folder in the app, under Settings › Outings & Identification › Identification Model.

## Tests

```sh
bash Scripts/verify.sh
```

This runs the Swift package's tests and the Xcode tests. A few need the bird model or a sample library that is not published; they skip themselves.

After adding or removing Swift files or resources, run `python3 -I Scripts/generate_project.py`. Do not edit `project.pbxproj` by hand.

## Where things are

| Folder | What is in it |
|---|---|
| `Sources/NatureAtlasCore` | Data and logic, without SwiftUI or AppKit |
| `Sources/NatureAtlasApp` | The interface, one folder for each page under `Features/` |
| `Tests` | Tests of both, with made-up data |
| `Scripts` | The project file, icons, map and AviList data, and the model's conversion |
| `Docs` | [Architecture](ARCHITECTURE.md); in Chinese also the data model, the design guide and the map data |
