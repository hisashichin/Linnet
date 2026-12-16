# 构建 Linnet

[English](BUILDING.md) · 简体中文

需要 Xcode；开发和测试使用 macOS 27.2、Xcode 27.2。唯一的第三方依赖是 [Sparkle](https://sparkle-project.org)，第一次构建时由 Xcode 下载。开场动画用 Metal 绘制，构建时若报 “missing Metal Toolchain”，先装一次（约 840 MB）：

```sh
xcodebuild -downloadComponent MetalToolchain
```

## 在 Xcode 里运行

打开 `NatureAtlasStudio.xcodeproj`（工程沿用 App 以前的名字），选择 scheme `NatureAtlasStudio`，按 ⌘R。这样运行的是开发版，资料放在项目内的 `LocalLibraries/XcodeRun`，不会碰你平时用的资料库。

## 构建日常使用的 App

```sh
xcodebuild -project NatureAtlasStudio.xcodeproj -scheme NatureAtlasStudio \
  -configuration Release -derivedDataPath .build/xcode build
```

产物在 `.build/xcode/Build/Products/Release/Linnet.app`。它与发布的版本共用同一个资料库位置，也会检查更新；更新后会换成发布的版本。

## 识鸟模型

发布的安装包带有识鸟模型，仓库里没有。没有它也能构建和使用，只是要手动搜索物种。要自己转换：

1. 从 [BirdTrace-FastViT-MA36-10K](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) 下载 `model.safetensors` 和 `classes.json`。模型使用 CC BY-NC 4.0，不得商用。
2. 从 [Clements Checklist](https://www.birds.cornell.edu/clementschecklist/) 的下载页取得 eBird 分类 CSV（2025 版）。
3. 在装有 `torch`、`numpy`、`coremltools` 9.0 的 Python 环境里转换：

```sh
python3 Scripts/convert_birdtrace.py model.safetensors classes.json eBird_taxonomy_v2025.csv \
  LocalModels/BirdTrace --taxonomy 2025
```

之后重新构建，模型会打包进 App。也可以在“设置 › 出行与识别 › 识鸟模型”里直接选择转换好的文件夹。

## 测试

```sh
bash Scripts/verify.sh
```

它运行 Swift 包测试和 Xcode 测试。少数测试需要识鸟模型或没有公开的示例资料库，没有时自动跳过。

增删 Swift 文件或资源后，运行 `python3 -I Scripts/generate_project.py` 重新生成工程，不要手工编辑 `project.pbxproj`。

## 目录

| 目录 | 内容 |
|---|---|
| `Sources/NatureAtlasCore` | 数据与业务层，不依赖 SwiftUI / AppKit |
| `Sources/NatureAtlasApp` | 界面，`Features/` 下每页一个目录 |
| `Tests` | 核心测试与界面状态测试，样例数据均为虚构 |
| `Scripts` | 生成工程、图标、地图和 AviList 数据，转换识鸟模型 |
| `Docs` | 架构、数据模型、设计规范、地图数据 |
