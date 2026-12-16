# Linnet

原生 macOS 应用，给用 eBird 记录、用相机拍鸟的人整理观鸟出行、照片和个人图鉴。

*A native macOS app for birders who photograph: it builds outings from eBird checklists, identifies birds in RAW photos on your Mac, shares star ratings with Lightroom through .xmp, and keeps a personal life list. The interface is in Simplified Chinese.*

![首页：当年作品封面、下一步和最近加入图鉴的物种](Docs/Screenshots/home.jpg)

Linnet 是赤胸朱顶雀的英文名，中文可以读作“林奈特”。

## 安装

需要 macOS 26 或更新版本。目前只在一台 Apple 芯片、macOS 27.2 的 Mac 上用过，没有在 macOS 26 和 Intel Mac 上验证过。

1. 从[发布页](https://github.com/hisashichin/Linnet/releases/latest)下载 `Linnet-<版本>.dmg`，打开后把 Linnet 拖进“应用程序”。
2. 第一次打开会被系统拦下，因为 App 没有经过 Apple 公证。到“系统设置 › 隐私与安全性”，点“仍要打开”。
3. 按初次设置填好名字、选好照片文件夹，就可以导入第一份 eBird 清单。

安装包内含识鸟模型 BirdTrace（CC BY-NC 4.0），只供非商业使用。

以后有新版本，左下角会出现一个图标，点开可以看更新内容并下载。App 每天检查一次，可以在“设置 › 关于”关掉。

![第一次打开时的欢迎页](Docs/Screenshots/welcome.jpg)

## 它做什么

1. 外出用 eBird 记清单，回来导入 eBird 的 MyEBirdData 文件，每份清单成为一次出行。
2. 在鉴定台看 RAW 原片，由本机的识鸟模型给出候选，与清单核对后确认物种。
3. 在选片台评星、留用或排除。结果写进原片旁的 .xmp，Lightroom 可以直接读到。
4. 在 Lightroom 后期后导出成片，App 读取成片文件夹，照片进入照片墙、图鉴和统计。

| 页面 | 内容 |
|---|---|
| 首页 | 当年作品封面、下一步、下一个里程碑、最近加入图鉴 |
| 出行 | 列表、月历、地图；每次出行的鉴定与选片进度 |
| 图鉴 | 拍到的物种，每种一个永久编号；物种页有 IUCN 等级、作品和出行 |
| 照片 | 成片照片墙与大图，可按鸟名、地点、日期搜索 |
| 统计 | 种数增长、按地区、按科 |
| 整理 | 导入清单、原片和成片，处理未鉴定与找不到的照片 |

## 截图

**出行**：一份清单一次出行，原片按拍摄时间归入，按物种列出。

![出行页](Docs/Screenshots/outing.jpg)

**鉴定台**：识鸟模型给出候选，右侧是当天清单，按数字键确认。

![鉴定台](Docs/Screenshots/identify.jpg)

**选片台**：同一组连拍放在一起评星、留用或排除。空心星是自动评分，只作参考。

![选片台](Docs/Screenshots/select.jpg)

**图鉴**：拍到的每种鸟一个永久编号。

![图鉴](Docs/Screenshots/species.jpg)

截图中的记录均为虚构，照片来自 Wikimedia Commons，作者与许可见 [截图里的照片](Docs/SCREENSHOTS.md)。

## 你的照片和记录

- 资料都在你的 Mac 上，没有账号，也没有服务器。识鸟在本机运行。
- 原片不会被移动、改名或改写，App 只在旁边写 .xmp 的星级和旗标。成片文件夹里已有的文件只读。
- 会联网的地方：向 eBird、IUCN、iNaturalist 等取得物种名称、地区名录和保护等级，只发送物种编号、学名和地区代码；用 Apple 地图显示地点；向 GitHub 查询和下载新版本，不发送资料库里的内容。
- eBird API 密钥和 IUCN 令牌由你自己申请，只存在本机钥匙串里。
- “创建完整备份”不包含原片、.xmp 和成片文件夹，这些需要自己另外备份。

## 构建

需要 Xcode；开发和测试使用 macOS 27.2、Xcode 27.2。唯一的第三方依赖是 [Sparkle](https://sparkle-project.org)，第一次构建时由 Xcode 下载。开场动画用 Metal 绘制，构建时若报 “missing Metal Toolchain”，先装一次（约 840 MB）：

```sh
xcodebuild -downloadComponent MetalToolchain
```

在 Xcode 中打开 `NatureAtlasStudio.xcodeproj`，选择 scheme `NatureAtlasStudio`，按 ⌘R 运行。这样运行的是开发版，资料放在项目内的 `LocalLibraries/XcodeRun`，不会碰正式资料库。

要得到日常使用的 App：

```sh
xcodebuild -project NatureAtlasStudio.xcodeproj -scheme NatureAtlasStudio \
  -configuration Release -derivedDataPath .build/xcode build
```

产物在 `.build/xcode/Build/Products/Release/Linnet.app`。它与发布的版本共用同一个资料库位置，也会检查更新；更新后会换成发布的版本。

### 识鸟模型

发布的安装包已带有识鸟模型，仓库里没有。没有它也能构建和使用，只是没有自动识别，需要手动搜索物种。要自己转换：

1. 从 [BirdTrace-FastViT-MA36-10K](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) 下载 `model.safetensors` 和 `classes.json`。模型使用 CC BY-NC 4.0，不得商用。
2. 从 [Clements Checklist](https://www.birds.cornell.edu/clementschecklist/) 的下载页取得 eBird 分类 CSV（2025 版）。
3. 在装有 `torch`、`numpy`、`coremltools` 9.0 的 Python 环境里转换：

```sh
python3 Scripts/convert_birdtrace.py model.safetensors classes.json eBird_taxonomy_v2025.csv \
  LocalModels/BirdTrace --taxonomy 2025
```

之后重新构建，模型会打包进 App。也可以在“设置 › 出行与识别 › 识鸟模型”里直接选择转换好的文件夹。

### 测试

```sh
bash Scripts/verify.sh
```

它运行 Swift 包测试和 Xcode 测试。少数测试需要本机的识鸟模型或示例资料库，没有时自动跳过。

增删 Swift 文件或资源后，运行 `python3 -I Scripts/generate_project.py` 重新生成工程，不要手工编辑 `project.pbxproj`。

## 目录

| 目录 | 内容 |
|---|---|
| `Sources/NatureAtlasCore` | 数据与业务层，不依赖 SwiftUI / AppKit |
| `Sources/NatureAtlasApp` | 界面，`Features/` 下每页一个目录 |
| `Tests` | 核心测试与界面状态测试，样例数据均为虚构 |
| `Scripts` | 生成工程、图标、地图和 AviList 数据，转换识鸟模型 |
| `Docs` | [架构](Docs/ARCHITECTURE.md)、[数据模型](Docs/DATA_MODEL.md)、[设计规范](Docs/UI_DESIGN_SYSTEM.md)、[地图数据](Docs/MAP_DATA.md) |

## 已知限制

- 界面只有简体中文。
- Lightroom 打开时会缓存星级，可能把 App 写的星级覆盖回旧值。选片结束后重启 Lightroom 即可读到新的星级。
- 备份没有加密，也没有多台设备之间的同步。

## 许可

代码以 [MIT 许可证](LICENSE)发布。App 图标（`AppIcon.icon` 和 `AppPlate`）不在许可范围内，发布改版时请换成自己的图标。

下列第三方内容按各自的许可使用。识鸟模型和 eBird 资料只限非商业使用，商业用途需另行取得权利人许可。

| 内容 | 来源 | 许可 |
|---|---|---|
| 物种名称与分类 | [eBird](https://ebird.org) · 康奈尔鸟类学实验室 | 按 eBird 条款，仅限非商业使用 |
| 保护等级 | IUCN 红色名录，经 [AviList v2026](https://www.avilist.org) | CC BY 4.0 |
| 识鸟模型（只在安装包里，不在仓库内；由原模型转换为 Core ML 格式） | [BirdTrace FastViT-MA36](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) · warden123 | CC BY-NC 4.0 |
| 国家与省级边界 | [Natural Earth](https://www.naturalearthdata.com) | 公共领域 |
| 图标 | [Lucide](https://lucide.dev) | ISC |
| 自动更新 | [Sparkle](https://sparkle-project.org) 2.11.0 | MIT |

本项目与 eBird、康奈尔鸟类学实验室、IUCN 和 Adobe 没有关联。
