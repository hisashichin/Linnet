<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/icon-dark.png">
    <img src="Docs/Images/icon-light.png" width="140" alt="Linnet のアイコン：青空の前の鳥">
  </picture>
  <h1>Linnet</h1>
  <p><strong>探鳥の記録、写真、ライフリストを、ひとつの Mac アプリに</strong></p>
  <p>
    <img src="https://img.shields.io/badge/release-coming%20soon-2f6fe0?style=flat-square" alt="最初のリリースは準備中">
    <img src="https://img.shields.io/badge/macOS-26%2B-59636e?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 以降">
    <a href="LICENSE"><img src="https://img.shields.io/badge/code-MIT-59636e?style=flat-square" alt="コードは MIT ライセンス"></a>
  </p>
  <p><a href="README.md">English</a> · <b>日本語</b> · <a href="README.zh-CN.md">简体中文</a></p>
  <p><b>インストーラは近日公開します。</b>このページ上部の <b>Watch › Custom › Releases</b> を選ぶと、公開時に通知が届きます。</p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/home-dark.webp">
    <img src="Docs/Images/ja/home-light.webp" alt="ホーム：今年の作品、次の作業、最近ライフリストに加わった種" width="860">
  </picture>
  <p><a href="#機能">機能</a> · <a href="#インストール">インストール</a> · <a href="#写真は手元のまま">プライバシー</a> · <a href="#よくある質問">よくある質問</a> · <a href="#開発者向け">開発者向け</a> · <a href="#クレジットとライセンス">クレジット</a></p>
</div>

探鳥から帰ると、eBird にはチェックリスト、カードにはたくさんの RAW。Linnet はこの 2 つを結びつけます。写真は撮った日の探鳥に入り、写っている鳥は Mac の中で識別され、選んだ写真が自分だけのライフリストになります。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/flow-dark.svg">
    <img src="Docs/Images/ja/flow-light.svg" alt="カードからライフリストまで：読み込み、識別、選別、Lightroom で現像、ライフリスト" width="860">
  </picture>
</p>

## 機能

### チェックリスト 1 つが、1 回の探鳥に

eBird から届くデータファイルを読み込むと、チェックリストごとに場所、時刻、見た鳥がまとまり、写真は撮影時刻をもとにその日の探鳥へ入ります。チェックリストのない日も、写真から探鳥を作れます。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/outing-dark.webp">
    <img src="Docs/Images/ja/outing-light.webp" alt="1 回の探鳥：場所と時刻、作業の進み具合、撮影した種" width="860">
  </picture>
</p>

### 鳥の名前は Mac が提案、決めるのは自分

1 万種以上を見分けるモデルが Mac の中で動きます。その国で記録のある鳥も考え合わせた候補が、その日のチェックリストと並んで表示され、数字キーで確定できます。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/identify-dark.webp">
    <img src="Docs/Images/ja/identify-light.webp" alt="カワセミの識別：右に候補、その下にその日のチェックリスト" width="860">
  </picture>
</p>

### 残す写真を選んで、続きは Lightroom で

連写は 1 組にまとまり、星、採用、除外をキーボードで付けていけます。RAW の場合、結果は写真の隣の .xmp に書き込まれ、Lightroom がそのまま読み取ります。自動の評価も出ますが、採用するまで何も書き込みません。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/select-dark.webp">
    <img src="Docs/Images/ja/select-light.webp" alt="ミユビシギの連写 4 枚から選別" width="860">
  </picture>
</p>

### 自分の写真でつくるライフリスト

いつもどおり Lightroom から書き出せば、Linnet がそのフォルダを読み取ります。鳥ごとのページに、写真、観察の記録、IUCN のランクがまとまります。番号は初めて見た順に付き、eBird の Life List と同じ並びです。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/species-dark.webp">
    <img src="Docs/Images/ja/species-light.webp" alt="ライフリスト：撮影した種と番号、日付" width="860">
  </picture>
</p>

### ほかにも

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/bird-dark.webp">
        <img src="Docs/Images/ja/bird-light.webp" alt="種のページ">
      </picture>
      <b>種のページ</b><br>写真、観察の記録、分類、保全状況を 1 ページに。
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/photos-dark.webp">
        <img src="Docs/Images/ja/photos-light.webp" alt="写真の一覧">
      </picture>
      <b>写真の一覧</b><br>仕上げた写真を探鳥ごとに。鳥の名前、場所、日付で探せます。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/statistics-dark.webp">
        <img src="Docs/Images/ja/statistics-light.webp" alt="統計">
      </picture>
      <b>統計</b><br>ライフリストの伸びを、年、地域、科ごとに。
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ja/calendar-dark.webp">
        <img src="Docs/Images/ja/calendar-light.webp" alt="カレンダーで見る探鳥">
      </picture>
      <b>リスト、カレンダー、地図</b><br>探鳥を 3 通りの見方で。
    </td>
  </tr>
</table>

- **カメラの時計がずれていたら**、カメラごとに 1 回直すだけで、そのカメラの写真すべてに反映されます。RAW の新しい時刻は .xmp に書き込みます。
- **1 つのライブラリを数人で**使えます。記録は人ごとに分かれます。
- **画面は日本語、英語、中国語（簡体字）**から選べます。鳥の名前の言語は別に設定できます。

## インストール

最初のインストーラは準備中で、[Releases](https://github.com/hisashichin/Linnet/releases) で公開します。このページ上部の **Watch › Custom › Releases** を選ぶと、公開時に GitHub から通知が届きます。macOS 26 以降が必要になります。

Xcode があれば、今すぐ[自分でビルドする](Docs/BUILDING.md)（英語）こともできます。

> [!NOTE]
> **使う前に**
>
> - Linnet はまだリリースしていません。今のところ、Apple シリコン搭載の Mac 1 台（macOS 27.2）でしか使われていません。
> - 識別モデルと eBird のデータは、非商用の利用に限られます。
> - Linnet のバックアップに入るのはライブラリだけです。RAW と書き出した写真は、別にバックアップしてください。

## 写真は手元のまま

- **元の写真には手を加えません**。撮った写真は書き換えず、RAW の隣に .xmp を書くだけです。ファイルの場所が変わるのは、写真を追加するときに「移動」を選んだ場合だけです。別のディスクからは、コピーして内容を照合したあとで、元のファイルをゴミ箱に入れます。
- **すべて Mac の中にあります**。アカウントもサーバーもなく、写真がアップロードされることはありません。
- **通信するのは次の 4 つだけです**。鳥の名前と地域別リスト、保全状況、Apple の地図、アプリの新しいバージョン。

## よくある質問

<details>
<summary><b>eBird のアカウントは必要ですか？</b></summary>
<br>

Linnet は eBird のチェックリストを中心に作られていて、一緒に使うのがいちばん便利です。チェックリストがなくても、写真から探鳥を作り、識別と選別ができます。その場合、種がライフリストに入るのは、仕上げた写真ができてからです。
</details>

<details>
<summary><b>Lightroom は必要ですか？</b></summary>
<br>

なくても使えます。Linnet はフォルダにある仕上げた写真を読み取るので、書き出すアプリは問いません（JPEG、TIFF、PNG、JPEG XL、AVIF、HEIC）。星と旗は標準の .xmp ファイルに書き込みます。Lightroom 9.6 で確認済みで、Lightroom Classic と Capture One はまだ試していません。
</details>

<details>
<summary><b>どのカメラに対応していますか？</b></summary>
<br>

macOS で開ける RAW に対応しています。キヤノン、ニコン、ソニー、富士フイルム、OM SYSTEM、パナソニック、ペンタックスなどです。カメラやスマートフォンの JPEG、HEIF も使えます。こちらは .xmp を書かないため、星と旗は Linnet の中だけに保存されます。
</details>

<details>
<summary><b>別の Mac に移せますか？</b></summary>
<br>

移せます。「設定 › ライブラリ」で完全なバックアップを作り、もう 1 台の Mac で復元します。写真のフォルダもコピーし、設定で選び直してください。
</details>

ほかの質問や不具合は、[Issue](https://github.com/hisashichin/Linnet/issues/new/choose) でお知らせください。日本語、英語、中国語のどれでもかまいません。

## 開発者向け

Swift と SwiftUI、SQLite、Core ML、Metal で作っています。外部の依存は、更新に使う [Sparkle](https://sparkle-project.org) だけです。

英語：[ビルド](Docs/BUILDING.md) · [構成](Docs/ARCHITECTURE.md) · [参加のしかた](CONTRIBUTING.md) · [変更履歴](CHANGELOG.md)

中国語：[データモデル](Docs/DATA_MODEL.md) · [デザインの決まり](Docs/UI_DESIGN_SYSTEM.md) · [地図データ](Docs/MAP_DATA.md)

## クレジットとライセンス

コードは [MIT ライセンス](LICENSE)です（アプリのアイコンは対象外）。次のものは、それぞれの条件に従って使っています。

| 内容 | 提供元 | ライセンス |
|---|---|---|
| 鳥の名前と分類 | [eBird](https://ebird.org)（コーネル大学鳥類学研究室） | eBird の規約、非商用のみ |
| 国ごとの鳥のリスト | [eBird 観察データセット](https://doi.org/10.15468/aomfnb)（コーネル大学鳥類学研究室、GBIF 経由）を国ごとに整理 | CC BY 4.0 |
| 保全状況 | IUCN レッドリスト（[AviList v2026](https://www.avilist.org) 経由） | CC BY 4.0 |
| 鳥の識別 | [BirdTrace](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K)（warden123）を Core ML に変換 | CC BY-NC 4.0 |
| 国境と州境 | [Natural Earth](https://www.naturalearthdata.com) | パブリックドメイン |
| アイコン | [Lucide](https://lucide.dev) | ISC |
| 更新 | [Sparkle](https://sparkle-project.org) | MIT |

画面の記録は架空のものです。写真は Wikimedia Commons の CC0 またはパブリックドメインの作品で、[撮影者の一覧](Docs/SCREENSHOTS.md)があります。

Linnet は eBird、コーネル大学鳥類学研究室、IUCN、Adobe とは関係ありません。リネットは、胸の赤い小さなアトリの仲間（ムネアカヒワ）の英名です。
