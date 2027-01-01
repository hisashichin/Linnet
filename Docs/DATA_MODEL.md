# 数据模型

## 当前：Schema V12

V7–V12 都是增量迁移：只新建表、索引、触发器或新增列（V12），不改写已有表的字段、UUID 或任何文件。迁移前先生成可验证的预迁移副本，失败时结构、迁移历史和版本号一起回滚。

- **V7 个人图鉴收录**（2026-12-24 起 `permanent_number` 只是收录的先后，界面上的编号按首见日期现算，见 README“图鉴编号”；表和触发器不变）：`lifedex_profiles` 每人一行，记下一个永久编号；`lifedex_entries` 每人每个物种最多一行，永久编号在同一人内唯一，由触发器按 `next_number` 分配，写入后物种和编号不可改、不可删；`lifedex_runs` 记录每次收录的计划与回执（1.2.9 起只含这次新增或变了的物种；自动收录的 `input_fingerprint` 是这些物种的证据指纹，先预览再应用的是整库指纹，用来发现预览之后别人改过），`lifedex_evidence_assessments` 记录观察 / 照片证据的认定（verified / excludedTest / needsReview），`lifedex_events` 记录认定、拆分、合并。runs 和 events 只增不改。迁移本身不写入任何编号。证据（`LifeDexEvidenceQuery`）打开资料库时整读一次，之后留在内存里跟着改：SQLite 逐行报告写入（`SQLiteChangeLog`），只重读变了的记录和照片，再重算它们涉及的物种；成员、物种、名称对照、拆分合并变了，有删除，别的连接写过，或 SQLite 的改动计数对不上时，退回整读。改收录规则时，`testTheKeptEvidenceFollowsEveryChange` 随机做几百步操作，逐步核对两种读法结果相同；新读一张表时要加进 `LifeDexEvidenceQuery.tables`。 依据有三种：观察、已确认的成片、鉴定台确认过的原片（2026-12-26 起；每位成员每种鸟只取最早一张，记在 `state_json` 的 `evidence` 里，`kind` 为 `original`、`recordID` 是 `originals` 的 ID；不写 `lifedex_evidence_assessments`，因为确认本身就是本人的决定）。
- **V8 分类同步**：`taxonomy_documents` 缓存取回的官方分类记录（来源、外部 ID、分类版本、许可、来源网址、SHA-256），`taxonomy_bindings` 把内部物种绑定到某个分类版本里的外部概念，`taxonomy_reviews` 记录需要人工处理的差异（是否阻止身份变更），`taxonomy_sync_events` 记录同步过程。四张表都只增不改。eBird 拆分后旧代码变成合称（slash）、而新版中只有一个物种沿用原学名时：若这个物种的每条观察都来自 eBird、且其分类编号在最新已安装版本里正指这个物种（照片上有这个物种的鉴定时不算），就把内部物种另绑定到新代码、更新名称核验，并在 `library_metadata` 写 `taxonomy.review.settled.<审核 ID>`（来源代码、新代码、版本、依据的观察）；有这条记录的审核不再阻止身份、不再算待审核。导入结束、分类同步结束和打开资料库时各检查一次。
- **V9 原片决定**：RAW 留在资料库外，`originals` 按人物、文件名主干、相机时间（含小数秒）唯一记录一张原片，另存相机、上次路径和大小；`original_identifications` 记录对原片的决定（某个物种或“不是鸟”），带批次 ID 以便整批撤销，被替换的决定软删除并指向替代者，可选保存模型建议的代码与分数。星级和旗标写在原片旁的 .xmp 里，不进数据库；JPEG、HEIF 原片没有 .xmp，2026-12-24 起它们的星级和旗标存在 `library_metadata`（键 `original.marks.v1.<成员>|<文件名主干>|<相机时间>`，没有拍摄时间时用文件大小），清空后删除该行。同样存在 `library_metadata` 的还有：`original.place.v1.<成员>|<文件名主干>|<相机时间>`（人工修正的拍摄时间、指定的出行；改时间时，已做的鉴定随 `originals.captured_local` 一起移动）和 `outing.photos.v1.<UUID>`（由照片建成的出行：成员、日期、起止时间、名称、坐标、地点、省份代码；它的物种不另存，读取时从当天原片的鉴定和成片的物种得出；有清单覆盖时不列出，清单作废后又会出现）；`work.place.v1.<成片 ID>`（人工把一张成片归入的出行，优先于拍摄时间和 GPS；那次出行不在了就不起作用）。成片修正的拍摄时间不在这里，写在它自己的 `corrected_capture_local`；因原片修正而跟随的（2026-12-25），另有 `work.time.v1.<成片 ID>` 记下显示的时间和跟随之前的值，原片恢复时退回。`original.time.pending.v1.<成员>|<文件名主干>|<相机时间>` 是还没写进 .xmp 的修正时间，写好即删。
- **V10 非鸟类标记**：`photo_non_birds` 每张被标为“不是鸟”的成片一行，只记标记时间；照片删除时随之删除。跟着原片标上的（2026-12-31），另在 `library_metadata` 记 `original.inherited.nonbird.v1.<成片 ID>`（标记的时间、是否仍由规则维持）：时间和标记对得上才是跟来的，原片改判时收回；标记没了而这条仍有效，是人取消的，不再标上。`original.inherited.nonbird.followed.v1` 表示以前的原片已补过一次。标记不改动 JPEG，也不影响原片。
- **V11 改鉴定沿用编号**（2026-12-24 起不再写入：编号按首见日期现算后不需要沿用或收回；表和已有的记录保留，下面是当时的做法）：`lifedex_reidentifications` 记录每次“eBird 改鉴定后新物种沿用原编号”的更正（成员、编号、前后物种、收回的编号、原因、原记录 JSON、备份位置），不可修改或删除。更正本身在一个事务里进行：先给数据库做快照（资料库 `Snapshots/`，不含照片；日常改动与结构升级前的快照各保留最近 5 份），图鉴编号账本的保护触发器只在该事务内解除，提交前恢复；只在旧物种已无记录、新物种的依据就是那条记录、且新物种是最新编号时可用。 2026-12-16 起收录新物种时自动沿用（`carryOverReidentifiedSpecies`）：旧编号直接改属新物种，没有领过新号，`released_number` 记 0。 2026-12-24 起撤销刚做的鉴定时，可以收回它才发出的最新编号（`takeBackNumbers`）：前后物种记同一个，`released_number` 记收回的号，原记录的 JSON、发放时间都在 `payload_json` 里；这种物种已没有任何记录，所以不另做快照。
- **V12 成片留在成片文件夹**：`photos` 增加 `folder_path`（成片在摄影师成片文件夹里的相对路径；文件夹本身按成员存在本机设置里，不进资料库）和 `folder_modified_ms`（上次读取时的修改时间，只重读新增或变化的文件），另建 `photos_folder_idx`。这类成片的 `relative_path` 是不指向任何文件的占位键 `Photos/@folder/<照片 ID>.jpg`（`PhotoFolderKey`）。升级时只给数据库做快照，不复制整个资料库；备份只包含资料库自己的文件。

CSV 导入对数字设了上限：单行数量不超过 1000 万，观察时长不超过 1440 分钟（一天），超出的行在预览里报错、整份文件不能提交。读取已有资料库时，数量求和到 Int64 上限即停、时长按最多一天计算，旧库里的异常值不会让应用无法打开。

## 保留的统计查询索引：Schema V6

V6 只增加观察年份、地点日期、个人照片年份 / 摄影师、物种关联状态和导入日志状态索引。V5 → V6 原子迁移保留全部业务值与记录元数据，失败时结构 / 历史 / 版本回滚。没有持久化统计副本或自动生成活动。

统计、Life List、待整理和地图由类型化查询按人物 / 日期读取当前有效记录。观察 species 计数要求确认、内部 rank=species 且数量非零；摄影 species 来自确认的 ready 个人照片。数字数量在 Int64 中安全累加，溢出显式返回不可用；X 和未填写分别计数。年度首见在全部历史中计算，不因筛选年份重新计为新增。

`backup.json` 不进入业务数据库。格式版本 1 保存创建时间、资料库 / 来源设备 UUID、Schema、已验证照片数，以及每个数据库 / Manifest / 文件的相对路径、字节数和 SHA-256。库内既有硬链接另记 `linkedTo`，恢复在新副本内部重建，不与来源共享 inode。清单不包含自身哈希；检查结果会暂存清单摘要，恢复前重新检查。

恢复保留实体和资料库身份，不创建新人物、不更改来源信息。当前不定义双向合并或多个副本并行编辑语义。

## 保留的物种与摄影结构：Schema V5

V5 增量增加图鉴 / 照片查询索引及封面触发器，不重写已有业务字段、UUID 或 JPEG。V4 保留为下方观察导入审计结构。

- `photo_taxa` 的 `status` 独立于观察鉴定。编辑接口依据有效关联聚合 Photo 状态：有 confirmed 为 confirmed；只有 candidate 为 candidate；没有关联为 unidentified。
- `is_representative` 仍是每个 Taxon 最多一个的全库人工封面。V5 数据库触发器要求其照片为未删除、ready 的 personal 记录，关联为 confirmed；照片改变角色 / 可用状态前须移除人工封面。查询同样排除外部、不可用或未确认照片，包括旧版本中可能存在的无效封面。
- `Photo.is_personal_representative` 是独立的个人作品标记，不会自动指定某个物种封面；`is_featured` 和 1–5 星也只修改元数据，不复制 JPEG。
- 物种 / 观察关联的移除使用 `deleted_at`、`updated_at` 和 revision；重新添加恢复原关联 UUID、created_at 和 origin_device_id，增加 revision。复合唯一键继续覆盖 tombstone，防止重新创建不同身份。
- `PhotoEditToken` 包含照片 revision 与物种 / 观察关联的 UUID、revision、删除状态。1–500 张照片在同一事务校验后写入；过期或无效项使整批回滚。没有通用批量撤销历史，用户可重新编辑，软删除关联可重新添加。
- 人工封面 stamp 包含 Taxon revision 和当前代表关联版本；修改封面会增加 Taxon revision，防止“指定后又清除”的旧页面覆盖新状态。
- 图鉴分别聚合观察与照片，避免多观察者 / 多照片联接导致计数相乘。观察统计排除 candidate 与精确 0；摄影统计只计确认的 personal / ready 照片。个人视角按实际观察者或摄影师匹配，外部参考不进入个人计数或封面。
- 图鉴浏览允许非 species 分类；Life List 摘要仍只统计确认的 species 内部 UUID。未知等级和属级不会变成物种。

## 保留的观察导入结构：Schema V4

V4 增量新增观察导入审计，不改写已有配置、照片和业务 UUID。

| 表 | 内容 |
| --- | --- |
| observation_import_batches | UUID、来源账号、文件名 / SHA-256 / 格式、实际观察者 UUID JSON、变化策略、running / completed / failed / cancelled、四类结果数量、错误与标准记录元数据 |
| observation_import_items | UUID、批次外键、物理起始行、原始来源记录 ID / 本地行键、可空 Observation 外键、inserted / updated / duplicate / kept / conflict / failed / cancelled、完整来源字段 JSON、更新前 ArchiveRecord JSON、原因与标准记录元数据 |

每个文件的业务写入及成功日志共用一个事务；失败或取消的独立审计只能在回滚后且存储可写时建立。导入不会自动创建 FieldSession、Photo 或照片证据关联。原始 X 为 unknown / NULL，缺失时间与偏移保持 NULL。

eBird source_item_key 为真实来源物种 ID 的本地编码，或 `name:v1:<来源学名 SHA-256>` fallback；后者不是平台 Taxon ID。来源名待确认时可注册 pending 映射，但 taxon_id 保持 NULL；跨平台合并和 species 等级必须人工确认。iNaturalist 直接保留真实 Observation ID，Checklist 外键为空。

## 保留的 JPEG 导入结构：Schema V3

V3 增量加入 `photo_import_batches` 和 `photo_import_items`。保留 V1 / V2 的 UUID、照片元数据和配置，不重建旧表；失败迁移连同版本及历史一起回滚。

| 表 | 内容与状态 |
| --- | --- |
| photo_import_batches | UUID、模板、时间、revision、来源设备和删除预留；running / completed / cancelled / interrupted / needs_review / recovered |
| photo_import_items | 批次外键、预留照片 UUID、可空正式照片外键、原文件名、本机来源路径、预期 SHA-256、暂存 / 目标相对路径、PhotoFields JSON、逐项状态、错误及记录元数据 |

逐项状态为 planned / copying / staged / published / ready / duplicate / failed / cancelled / needs_review。ready Photo 与 ImportItem 在同一事务提交；照片 UUID 与文件名独立。JSON 日志与缩略图不作为数据库真相来源。

本机来源绝对路径仅用于导入审计，不写入 Manifest；恢复依赖库内的相对路径和已保存副本。批次可部分成功，取消不会删除已提交照片。相同内容默认跳过，已有照片的作者、身份和时间不被新草稿改写。

## 保留的业务结构：Schema V2

V2 采用增量事务迁移，保留 V1 的全部配置记录。所有实体以及关联表均有 UUID、created_at、updated_at、revision、origin_device_id、deleted_at。

| 表 | 主要内容及约束 |
| --- | --- |
| source_accounts | Person 外键、平台、用户名、外部用户 ID、启用状态；平台 + 用户名唯一，可为一人建立多个账号 |
| taxa | 学名、中 / 日 / 英名称、界门纲目科属种、等级、分类来源、状态；学名不设唯一约束 |
| taxon_names | 名称、语言、类型、来源；支持同物异名与额外语言，不自动合并 Taxon |
| taxon_source_mappings | 平台、原始物种 ID / 名称、分类版本、内部 Taxon、pending / confirmed / rejected；缺少来源 ID 时保持可空 |
| locations | 名称、坐标、精度米数、坐标状态、来源标识；模糊、隐藏和未知分别保留 |
| field_sessions | 活动日期、开始 / 结束墙上时间、可空 UTC 偏移、地点、备注；没有日期地点唯一键，不自动归组 |
| session_participants | 活动 ↔ 实际参与者，组合唯一 |
| checklists | eBird 来源账号、Submission ID、活动、地点、日期、时间、协议、时长、观察者人数、原始 JSON |
| observations | 独立来源记录、Checklist 可空、活动、Taxon / 鉴定状态、原始名称 / ID、数量语义、日期地点、质量级别、URL、原始 JSON |
| observation_observers | 观察 ↔ 实际观察者，独立于来源账号拥有者与摄影师 |
| photos | 个人 / 外部参考角色、pending / ready / missing 状态、相对路径、原名 / 目标名、SHA-256、摄影师、设备、地点、原始 / 修正拍摄时间、EXIF JSON、星级、精选、标题、描述、鉴定状态与展示状态 |
| photo_taxa | 照片 ↔ 多物种、候选 / 确认状态及代表图；每个物种最多一个代表图 |
| photo_observations | 照片 ↔ 观察，独立关系，禁止外部参考图作为个人观察证据 |
| photo_sessions | 照片 ↔ 野外活动，独立关系，禁止外部参考图作为个人活动摄影作品 |

### 来源身份与数据边界

- Checklist 唯一身份为来源账号 + Submission ID；Observation 为来源账号 + 平台 + 来源记录 ID + 行身份。不同账号可分别保留同一个平台 ID。
- eBird Observation 的 Checklist、账号、平台、Submission ID 通过同一复合外键核对；iNaturalist Observation 的 Checklist 必须为空。
- eBird 的行身份由导入适配器提供，缺少物种行 ID 的 fallback 边界见 V4；不使用内部 Taxon UUID 充当平台记录 ID。
- `count_kind` 为 exact / unknown / not_recorded；只有 exact 可保存 count_value。原始 X 必须对应 unknown，不接受数字 1。
- 已确认物种数按 species 等级内部 UUID 去重，候选、属级、数量为 0 的记录不计入；数字记录小计与未知记录数量分开返回。
- 没有来源物种 ID 时不伪造 ID；confirmed 分类映射必须有内部 Taxon。不同平台的对应必须显式确认。
- 日期为 ISO 日期字符串，时间为本地墙上时间，偏移可空；绝不自动补当前 Mac 时区。照片的原始 EXIF 日期与修正值独立存储。
- 外部图片没有个人摄影师 FK，原作者 / 来源 / 许可字段必填，不能变成个人观察或活动的实拍证据。
- `createPhotoRecord` 只创建 pending 元数据，不进行文件复制，也不接受 ready 状态；因此“照片元数据条数”不等于“已完成导入的 JPEG 数”。

## 保留的基础结构：Schema V1

所有业务实体使用独立 UUID（TEXT）主键。创建 / 修改等记录元数据时间以 UTC ISO 8601 字符串保存，**不是拍摄时间**；观察日期及拍摄墙上时间的语义见上方 V2 说明。

| 表 | 关键字段 | 约束与用途 |
| --- | --- | --- |
| schema_migrations | version、applied_at | 迁移历史；与 PRAGMA user_version 一致 |
| library_metadata | key、value | 资料库 UUID、一次性默认配置标记，以及不值得单独建表的小项：`outing.photos.v1.<ID>`（由照片创建的出行，JSON：成员、日期、起止时间、地点名、坐标、`place` 已知地点、`region` eBird 地区代码；2027-01-01 起另有 `city` 市名，和 `isPinned`：照片没有位置、坐标来自选定的地点。旧版 App 读得了，只是不认这两项）、`ebird.gaps.dismissed.v1.<成员>`（设为不补记的项）、`outing.clock.dismissed.v1.<成员>`（不再提示时间差的清单号）、`cover.species.v1.<成员>\|<物种>` 与 `cover.outing.v1.<成员>\|<日期>\|<地点>\|<清单>\|<用途>`（手动选的封面和裁切，JSON；用途是 `banner` 或物种代码） |
| persons | id、display_name、photographer_code、is_active | 代码大小写不敏感唯一，界面最多输入 6 位（记录允许 12 位，旧资料库的长代码保持原样）；不代表平台账号或某次观察角色 |
| camera_devices | id、display_name、manufacturer、model、code、is_active | 设备代号独立于未来文件名保存 |
| camera_aliases | id、camera_device_id、raw_make、raw_model、normalized_make、normalized_model | 设备外键 RESTRICT；规范化 Make + Model 唯一；保留原始别名 |

`persons`、`camera_devices`、`camera_aliases` 都含：

- `created_at`、`updated_at`：UTC 时间。
- `revision`：初始 1，必须为正数。
- `origin_device_id`：创建配置的设备标识；当前来自资料库 Manifest，迁移资料库不会产生新的同步设备身份。
- `deleted_at`：可空的软删除标记。

人物、设备和别名有编辑命令。在同一事务中校验预期 revision，维护 updated_at 与 revision，保留人物 / 设备的 UUID 和历史引用。停用不是删除。

```mermaid
erDiagram
    CAMERA_DEVICE ||--o{ CAMERA_ALIAS : has
    PERSON {
        UUID id PK
        string display_name
        string photographer_code UK
        bool is_active
    }
    CAMERA_DEVICE {
        UUID id PK
        string code UK
        string manufacturer
        string model
    }
    CAMERA_ALIAS {
        UUID id PK
        UUID camera_device_id FK
        string normalized_make
        string normalized_model
    }
```

## 初始配置

新资料库不预置成员和设备（2026-12-11 起；此前每个新库自动带两位成员和四台相机，已有资料库保持原样）。成员在初次设置中填写，设备从照片的 EXIF 自动登记。`library_metadata` 的 `defaults_seeded` 仍会写入，避免旧版 App 打开新库时补上那些预置内容。测试用的两位成员和四台相机由 `Tests/…/FamilyLibrary.swift` 建立。

相机身份的规范化忽略大小写、空格及标点，仅做显式别名匹配；缺失或未知身份返回 nil，不会根据照片文件名猜相机。
