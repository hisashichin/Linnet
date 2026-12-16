<p align="center"><img src="Docs/Images/icon.png" width="128" alt="Linnet"></p>
<h1 align="center">Linnet</h1>
<p align="center"><b>探鳥の記録と写真を、出かけた日ごとにひとつに</b></p>
<p align="center"><a href="README.md">English</a> · <b>日本語</b> · <a href="README.zh-CN.md">简体中文</a></p>
<p align="center"><a href="https://github.com/hisashichin/Linnet/releases/latest"><img src="Docs/Images/download-ja.svg" height="44" alt="Mac 版をダウンロード"></a></p>
<p align="center"><sub>無料 · macOS 26 以降 · 画面の表示は今のところ簡体字中国語のみ</sub></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/home-dark.jpg">
    <img src="Docs/Images/home-light.jpg" alt="ホーム：その年の写真、次にすること、最近ライフリストに加わった鳥" width="860">
  </picture>
</p>

探鳥から帰ると、eBird にはチェックリスト、カードには RAW がたくさん。Linnet はこの 2 つを結びつけます。写真は撮った日の探鳥に入り、写っている鳥は Mac の中で識別され、選んだ写真は自分だけのライフリストになります。

## チェックリスト 1 つが、1 回の探鳥に

eBird から届くデータファイルを読み込むと、チェックリストごとに場所、時刻、見た鳥がまとまります。写真は撮影時刻をもとに、その日の探鳥へ入ります。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/outing-dark.jpg">
    <img src="Docs/Images/outing-light.jpg" alt="チェックリスト 1 つが、1 回の探鳥に" width="860">
  </picture>
</p>

## 鳥の名前は Mac が提案、決めるのは自分

1 万種以上を見分けるモデルが Mac の中で動きます。eBird の地域別リストも考え合わせた候補が、その日のチェックリストと並んで表示されるので、数字キーで確定できます。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/identify-dark.jpg">
    <img src="Docs/Images/identify-light.jpg" alt="鳥の名前は Mac が提案、決めるのは自分" width="860">
  </picture>
</p>

## 残す写真を選んで、続きは Lightroom で

連写は 1 組にまとまり、見比べながら星を付け、採用か除外かを決められます。結果は RAW の隣の .xmp に書き込まれ、Lightroom がそのまま読み取ります。自動の評価も出ますが、採用するまで何も書き込みません。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/select-dark.jpg">
    <img src="Docs/Images/select-light.jpg" alt="残す写真を選んで、続きは Lightroom で" width="860">
  </picture>
</p>

## 自分の写真でつくるライフリスト

いつもどおり Lightroom から書き出せば、Linnet がそのフォルダを読み取ります。鳥ごとのページに、写真、観察の記録、IUCN のランクがまとまります。一度付いた番号はずっと変わりません。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/species-dark.jpg">
    <img src="Docs/Images/species-light.jpg" alt="自分の写真でつくるライフリスト" width="860">
  </picture>
</p>

ほかにも、鳥の名前や場所、日付で探せる写真の一覧と、地域や科ごとの統計があります。1 つのライブラリを家族や友人と使っても、記録は人ごとに分かれます。鳥の名前は日本語、英語、中国語から選べます。

## 写真は手元のまま

- **元の写真には手を加えません**。RAW の移動、改名、書き換えはせず、隣に .xmp を書くだけです。
- **すべて Mac の中にあります**。アカウントもサーバーもなく、写真がアップロードされることはありません。
- **通信するのは次の 4 つだけです**。鳥の名前と地域別リスト、保全状況、Apple の地図、アプリの新しいバージョン。

## インストール

1. [最新のリリース](https://github.com/hisashichin/Linnet/releases/latest)から DMG をダウンロードし、Linnet を「アプリケーション」へドラッグします。
2. Apple の公証を受けていないため、最初は macOS に止められます。**システム設定 › プライバシーとセキュリティ**を開き、**このまま開く**をクリックします。
3. 画面の案内に沿って設定し、eBird のチェックリストを読み込みます。

新しいバージョンが出ると、左下にアイコンが現れます。いつ入れるかは自分で決められます。

> [!NOTE]
> **使う前に**
>
> - 日本語と英語の画面は準備中です。
> - 今のところ、Apple シリコン搭載の Mac 1 台（macOS 27.2）でしか使われていません。
> - 識別モデルと eBird のデータは、非商用の利用に限られます。
> - Linnet のバックアップに入るのはライブラリだけです。RAW と書き出した写真は、別にバックアップしてください。

## 開発者向け

Swift と SwiftUI、SQLite、Core ML、Metal で作っています。外部の依存は、更新に使う [Sparkle](https://sparkle-project.org) だけです。

[自分でビルドする](Docs/BUILDING.md)（英語）

中国語の資料：[構成](Docs/ARCHITECTURE.md) · [データモデル](Docs/DATA_MODEL.md) · [デザインの決まり](Docs/UI_DESIGN_SYSTEM.md) · [変更履歴](CHANGELOG.md)

## クレジットとライセンス

コードは [MIT ライセンス](LICENSE)です（アプリのアイコンは対象外）。次のものは、それぞれの条件に従って使っています。

| 内容 | 提供元 | ライセンス |
|---|---|---|
| 鳥の名前と分類 | [eBird](https://ebird.org)（コーネル大学鳥類学研究所） | eBird の規約、非商用のみ |
| 保全状況 | IUCN レッドリスト（[AviList v2026](https://www.avilist.org) 経由） | CC BY 4.0 |
| 鳥の識別 | [BirdTrace](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K)（warden123）を Core ML に変換 | CC BY-NC 4.0 |
| 国境と州境 | [Natural Earth](https://www.naturalearthdata.com) | パブリックドメイン |
| アイコン | [Lucide](https://lucide.dev) | ISC |
| 更新 | [Sparkle](https://sparkle-project.org) | MIT |

画面の記録は架空のものです。写真は Wikimedia Commons の CC0 またはパブリックドメインの作品で、[撮影者の一覧](Docs/SCREENSHOTS.md)があります。

Linnet は eBird、コーネル大学鳥類学研究所、IUCN、Adobe とは関係ありません。リネットは、胸の赤い小さなアトリの仲間（ムネアカヒワ）の英名です。
