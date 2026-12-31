# 架构

[English](ARCHITECTURE.md) · 简体中文

两层：`LinnetCore`（Swift 包，数据与业务）和 `LinnetApp`（SwiftUI / AppKit 界面）。App 依赖 Core；Core 不引入 SwiftUI、AppKit，只用 Foundation、SQLite、ImageIO、CryptoKit、Core ML、Vision 等系统框架，没有第三方依赖；App 只多用一个 Sparkle，用来更新自己。

App 最初叫 Nature Atlas Studio。包名和资料库所在的文件夹仍用旧名，这样已有的资料库和密钥不会失联。

```text
SwiftUI 页面（Features/<页面>）
  → AppModel（@MainActor，按领域拆成 AppModel+*.swift）、OutingsModel（出行页状态）
    → LibraryWorkspace actor（打开 / 切换资料库，失败保留旧库）
      → LibraryStore actor（按功能拆成 LibraryStore+*.swift）→ Repositories → SQLiteConnection → 系统 sqlite3
  → 资料库外的文件：原片（只读扫描、.xmp 星级）、成片文件夹（只读 + 按日期复制进来）、识鸟缓存
```

## Core 模块

| 目录 | 职责 |
|---|---|
| `Database/` | `SQLiteConnection`、`SchemaMigrator`（增量迁移，结构见 [数据模型](DATA_MODEL.md)）、每个版本一份 `*Schema.swift` |
| `Library/` | `LibraryStore` actor 与按功能拆分的扩展（导入、图鉴、改鉴定、统计、原片决定、成片文件夹、分类同步等）；`LibraryWorkspace` 资料库切换；`LibraryLayout` 目录与 Manifest |
| `Repositories/`、`Models/` | 只由源代码定义的字段映射（界面不能传入 SQL）；记录、筛选、概览等值类型 |
| `Imports/` | CSV 读取、eBird / iNaturalist 适配、导入预览与比对 |
| `Outings/` | 由 eBird 清单组成出行；原片扫描与识别缓存（`~/Library/Caches/NatureAtlasStudio/Originals`）；原片复制；.xmp 星级与旗标读写 |
| `BirdID/` | Core ML 识鸟（BirdTrace）、按地区名录排序候选、自动评星的画质分、对焦点读取（尼康 Z、索尼、佳能、富士的 RAW 和直出 JPEG） |
| `Taxonomy/` | 固定校验值的 eBird 分类快照、分类接口解析、IUCN 红色名录 |
| `LifeDex/` | 个人图鉴的证据查询 |
| `Photos/` | JPEG 检查、命名、受管文件的安全写入 |
| `Backup/` | 完整备份、校验、恢复到新目录；`SafeLibraryFiles` 的目录描述符式文件操作 |

## App 结构

- `App/`：`LinnetApp`（入口）、`AppModel` 及扩展、`AtlasCommands`（菜单与快捷键）、`EBirdKeychain`（eBird 密钥只存钥匙串）、`IUCNSync`、`RedListUpdates`、`EBirdReleaseWatch`、`L10n`、`LibraryPreferences`。
- `Features/<页面>/`：Opening（开场动画，Metal 绘制）、Setup（初次设置）、Dashboard（首页）、Outings（出行、鉴定台、地图）、Species（图鉴与物种页）、Photos（照片墙、大图、检查器）、Statistics、Review（年度回顾与导出的图片）、Add（添加照片和清单，以及需要确认的事）、Organize（它后面的几页）、Import（读取 eBird 文件与名称对照）、Settings、Update（检查和安装新版本，界面自绘，只有 `SparkleUpdates.swift` 接触 Sparkle）、Navigation（左栏、根视图）、Shared（设计系统 `AtlasStyle` 与公共控件）。
- 页面只读取原片与记录；写入都经 AppModel 调用 Core。
- 偏好（检查器显隐、排序、原片文件夹、成片文件夹等）存 UserDefaults，跟本机走，不进资料库。

代码里有两处名称和界面不同：添加页的类型和导航值叫 `Inbox`，图鉴相关类型叫 `LifeDex`。

## 数据安全

- **事务**：开启外键、WAL、同步 FULL。迁移、导入和批量编辑各在一个事务里，失败整体回滚。发现高于当前支持版本的资料库时拒绝打开。
- **并发编辑**：记录带 `revision`，更新时核对；过期的编辑不会覆盖较新的修改。
- **CSV**：只读普通文件，拒绝符号链接，核对读取前后的大小与修改时间；上限 50 MB、100,000 行、256 列、单字段 1 MB。预览是只读的，写入前在写锁内重新比对，有变化就要求重新预览。
- **照片**：写入资料库的文件先暂存，核对长度与 SHA-256 并完整解码，再以不覆盖的方式发布。数据库只存相对路径。
- **原片**：不改写 RAW 和 EXIF，只在旁边写 .xmp 的星级、旗标和修正过的拍摄时间；只有添加照片时选了“移动”才换位置，核对无误后来源才移走。
- **更新**：更新信息和安装包都用 EdDSA 签名，App 核对不符就拒绝；更新只替换 App，不动资料库。
- **备份**：用 SQLite online backup，包含已提交的 WAL 内容；全部文件列入清单并带 SHA-256。恢复只写到新目录，不覆盖现有资料库。备份没有加密。
