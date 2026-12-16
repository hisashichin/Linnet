<p align="center"><img src="Docs/Images/icon.png" width="128" alt="Linnet"></p>
<h1 align="center">Linnet</h1>
<p align="center"><b>按每次出行，整理观鸟记录和照片</b></p>
<p align="center"><a href="README.md">English</a> · <a href="README.ja.md">日本語</a> · <b>简体中文</b></p>
<p align="center"><a href="https://github.com/hisashichin/Linnet/releases/latest"><img src="Docs/Images/download-zh.svg" height="44" alt="下载 Mac 版"></a></p>
<p align="center"><sub>免费 · 需要 macOS 26 或更新版本</sub></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/home-dark.jpg">
    <img src="Docs/Images/home-light.jpg" alt="首页：当年的作品、下一步要做的事、最近加入图鉴的物种" width="860">
  </picture>
</p>

观鸟回来，eBird 里有一份清单，存储卡里有一堆 RAW。Linnet 把两者放到一起：照片归到拍摄当天的出行，鸟种在你的 Mac 上识别，留下来的照片成为你自己的图鉴。

## 一份清单，就是一次出行

导入 eBird 寄来的数据文件，每份清单成为一次出行，带着地点、时间和物种。照片按拍摄时间归到当天。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/outing-dark.jpg">
    <img src="Docs/Images/outing-light.jpg" alt="一份清单，就是一次出行" width="860">
  </picture>
</p>

## 模型给出鸟名，由你确认

能认一万多种鸟的模型在 Mac 上运行，结合 eBird 的地区名录给出候选，和当天的清单并排显示。按数字键就能确认。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/identify-dark.jpg">
    <img src="Docs/Images/identify-light.jpg" alt="模型给出鸟名，由你确认" width="860">
  </picture>
</p>

## 挑出要留的，接着去 Lightroom 修

同一组连拍放在一起，边对比边评星、留用或排除。结果写进 RAW 旁边的 .xmp，Lightroom 直接读取。自动评分只作参考，你采纳了才写入。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/select-dark.jpg">
    <img src="Docs/Images/select-light.jpg" alt="挑出要留的，接着去 Lightroom 修" width="860">
  </picture>
</p>

## 用自己的照片做成图鉴

照常从 Lightroom 导出，Linnet 会读取导出的文件夹。每种鸟有自己的一页：你的照片、观察记录和 IUCN 等级，编号一经发出就不再改变。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/species-dark.jpg">
    <img src="Docs/Images/species-light.jpg" alt="用自己的照片做成图鉴" width="860">
  </picture>
</p>

另外还有可以按鸟名、地点和日期搜索的照片墙，以及按地区和科的统计。几个人可以共用一个资料库，记录各归各的。鸟名可以用中文、日文或英文显示。

## 照片始终在你手里

- **不动原片**：不移动、不改名、不改写 RAW，只在旁边写 .xmp。
- **资料都在你的 Mac 上**：没有账号，也没有服务器，照片不会上传。
- **只为四件事联网**：物种名称和地区名录、保护等级、Apple 地图、App 的新版本。

## 安装

1. 从[最新发布](https://github.com/hisashichin/Linnet/releases/latest)下载 DMG，把 Linnet 拖进“应用程序”。
2. App 没有经过 Apple 公证，第一次打开会被系统拦下。到**系统设置 › 隐私与安全性**，点**仍要打开**。
3. 按提示完成设置，导入 eBird 清单。

有新版本时，左下角会出现一个图标，什么时候更新由你决定。

> [!NOTE]
> **使用前请留意**
>
> - 目前只在一台 Apple 芯片、macOS 27.2 的 Mac 上用过。
> - 识鸟模型和 eBird 资料只限非商业使用。
> - Linnet 的备份只包含资料库。RAW 和导出的照片请另外备份。

## 给开发者

使用 Swift、SwiftUI、SQLite、Core ML 和 Metal。唯一的第三方依赖是用来更新的 [Sparkle](https://sparkle-project.org)。

[自己构建](Docs/BUILDING.zh-CN.md) · [架构](Docs/ARCHITECTURE.md) · [数据模型](Docs/DATA_MODEL.md) · [设计规范](Docs/UI_DESIGN_SYSTEM.md) · [更新记录](CHANGELOG.md)

## 来源与许可

代码使用 [MIT 许可证](LICENSE)，不包括 App 图标。下列内容按各自的许可使用：

| 内容 | 来源 | 许可 |
|---|---|---|
| 物种名称与分类 | [eBird](https://ebird.org) · 康奈尔鸟类学实验室 | eBird 条款，仅限非商业使用 |
| 保护等级 | IUCN 红色名录，经 [AviList v2026](https://www.avilist.org) | CC BY 4.0 |
| 识鸟模型 | [BirdTrace](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) · warden123，已转换为 Core ML 格式 | CC BY-NC 4.0 |
| 国家与省级边界 | [Natural Earth](https://www.naturalearthdata.com) | 公共领域 |
| 图标 | [Lucide](https://lucide.dev) | ISC |
| 自动更新 | [Sparkle](https://sparkle-project.org) | MIT |

截图里的记录都是虚构的，照片是 Wikimedia Commons 上的 CC0 或公有领域作品，[作者名单在这里](Docs/SCREENSHOTS.md)。

Linnet 与 eBird、康奈尔鸟类学实验室、IUCN 和 Adobe 没有关联。Linnet 是赤胸朱顶雀的英文名，一种胸前带红色的小鸟。
