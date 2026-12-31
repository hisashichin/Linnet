// 交互时出现的文字跟随页面语言，与访客的浏览器语言无关。
const locale=document.documentElement.lang;
const ui={
  'zh-CN':{
    film:'Linnet 短片',close:'关闭',unavailable:'短片暂时无法播放。',fit:'适合窗口',zoom:'放大',
    quiz:['赤胸朱顶雀','黄嘴朱顶雀','普通朱雀'],
    clues:['看看胸前的红色，再试一次。','留意这只鸟的灰色头部和红色额斑。'],
    reveal:'赤胸朱顶雀，英文名 Linnet。',answer:'答案',correct:'答对了',again:'再认一次',
    places:['潮风海岸','月见湿地公园','中央公园'],
    ids:{
      104:['红颈滨鹬','灰斑鸻','三趾滨鹬','看看浅灰的背和又黑又直的嘴。'],
      105:['三趾滨鹬','黑腹滨鹬','红颈滨鹬','再看看略向下弯的长嘴。'],
      107:['赤膀鸭','赤颈鸭','绿头鸭','看翅上的白色翼镜。'],
      108:['黑颈鸊鷉','小鸊鷉','凤头鸊鷉','留意嘴角浅色的小斑。'],
      110:['普通翠鸟','蓝翡翠','夜鹭','看看橙色的腹部和蓝色的背。']
    },
    week:'一二三四五六日',month:m=>'2026 年 '+m+' 月',date:(m,d)=>m+' 月 '+d+' 日',
    number:n=>'第 '+n+' 种',first:d=>'初见于 '+d,stars:n=>n+' 星',flags:['未标记','留用','排除'],
    metadata:'示例 RAW 的 .xmp 标记',confirmed:n=>'已确认 · '+n,retry:'重试',reset:'重新鉴定',pending:'待确认 · 1 张照片'
  },
  en:{
    film:'A short film about Linnet',close:'Close',unavailable:'The film couldn’t be played.',fit:'Fit to window',zoom:'Zoom in',
    quiz:['Eurasian Linnet','Twite','Common Rosefinch'],
    clues:['Look for the red on its breast.','Notice the grey head and red forehead.'],
    reveal:'It’s a Eurasian Linnet.',answer:'Answer',correct:'Got it!',again:'Try again',
    places:['Seabreeze Beach','Moonview Wetland Park','Central Park'],
    ids:{
      104:['Red-necked Stint','Grey Plover','Sanderling','Look for a pale grey back and a straight black bill.'],
      105:['Sanderling','Dunlin','Red-necked Stint','See how the bill curves down?'],
      107:['Gadwall','Eurasian Wigeon','Mallard','Look for the white patch on the wing.'],
      108:['Black-necked Grebe','Little Grebe','Great Crested Grebe','Look for the pale spot at the base of the bill.'],
      110:['Common Kingfisher','Black-capped Kingfisher','Black-crowned Night Heron','Look for a blue back and orange breast.']
    },
    week:['Mo','Tu','We','Th','Fr','Sa','Su'],month:m=>m===11?'November 2026':'December 2026',
    date:(m,d)=>(m===11?'Nov ':'Dec ')+d,number:n=>'#'+n,first:d=>'First seen '+d,
    stars:n=>n+(n===1?' star':' stars'),flags:['Unflagged','Pick','Reject'],
    metadata:'Sample XMP sidecar for a RAW file',confirmed:n=>n,retry:'Retry',reset:'Identify again',pending:'Choose a species'
  },
  ja:{
    film:'Linnet 紹介動画',close:'閉じる',unavailable:'動画を再生できませんでした。',fit:'全体を表示',zoom:'拡大',
    quiz:['ムネアカヒワ','キバシヒワ','アカマシコ'],
    clues:['胸の赤みに注目してみてください。','灰色の頭と、額の赤い部分がヒントです。'],
    reveal:'正解はムネアカヒワです。',answer:'答え',correct:'正解！',again:'もう一度',
    places:['潮風海岸','月見湿地公園','中央公園'],
    ids:{
      104:['トウネン','ダイゼン','ミユビシギ','淡い灰色の背と、まっすぐな黒いくちばしがヒントです。'],
      105:['ミユビシギ','ハマシギ','トウネン','くちばしの先が少し下に曲がっています。'],
      107:['オカヨシガモ','ヒドリガモ','マガモ','翼の白い部分に注目してみましょう。'],
      108:['ハジロカイツブリ','カイツブリ','カンムリカイツブリ','くちばしの付け根に白っぽい斑点があります。'],
      110:['カワセミ','ヤマショウビン','ゴイサギ','背中の青とおなかのオレンジがヒントです。']
    },
    week:'月火水木金土日',month:m=>'2026年'+m+'月',date:(m,d)=>m+'月'+d+'日',
    number:n=>n+'種目',first:d=>'初めて見た日　'+d,stars:n=>'星'+n,flags:['未設定','採用','除外'],
    metadata:'RAW に付随する .xmp の記録例',confirmed:n=>n+'で確定',retry:'やり直す',reset:'もう一度識別する',pending:'候補から選んでください'
  }
}[locale];
