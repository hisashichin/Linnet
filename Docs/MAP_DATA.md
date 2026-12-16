# 地图数据

App 自带国家与省级轮廓，离线绘制，用在三处：出行页的地图（世界 → 国家 → 省）、没有照片时首页封面和出行横幅的地点地图（`PlaceBackdrop`），以及统计页的省份名称。出行地图的省一级用 Apple 地图显示地点，这时 Apple 会按浏览范围请求底图；观察记录和照片不上传，也不申请定位。

地区只按 eBird 的 `State/Province` 代码汇总，不从地名或坐标推断。

## 国家与地区边界

数据来自 [Natural Earth 1:50m admin-0 map units](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_50m_admin_0_map_units.geojson)，属于 [官方 50m cultural vectors](https://www.naturalearthdata.com/downloads/50m-cultural-vectors/)。[Natural Earth 使用条款](https://www.naturalearthdata.com/about/terms-of-use/)将其置于公共领域。边界按该数据集绘制，不能用于精确测绘、街道或导航。

2026-10-23 下载原始 GeoJSON，保留多边形、岛屿与内部孔洞，坐标取五位小数。按 `ISO_A2_EH` 合并同代码 map units，未提供有效代码的单元保留独立 NE 标识。界面地区名称使用系统本地化名称。`Scripts/prepare_map_data.py` 可从下载文件重新生成 `Sources/NatureAtlasApp/Resources/world-regions.json`；正常构建与运行无下载步骤。

| 项目 | 数值 |
| --- | --- |
| 地区单元 / 多边形 / 顶点 | 250 / 1,628 / 100,218 |
| 派生 JSON 大小 | 2,071,211 字节 |
| 原始 GeoJSON SHA-256 | `b8d421aca6e9e08e8cdf09cc26af111cc3e0deba4fe915611d58ade71e8a4db0` |
| 派生 JSON SHA-256 | `c5995d2bae3c624d47ad43ac52cfa572b346928a497e1381a20866a21587b4cf` |

地图以太平洋为中心：中央经线为东经 150°。先展开相邻顶点的经度，再在大西洋接缝处分割多边形，日期变更线两侧的地点连续显示。

## 省级边界

出行地图的国家层和统计页的省份名称使用 `world-provinces.json`，2026-11-27 由 [Natural Earth 1:10m states and provinces](https://www.naturalearthdata.com/downloads/10m-cultural-vectors/10m-admin-1-states-provinces/)（[下载文件](https://naciscdn.org/naturalearth/10m/cultural/ne_10m_admin_1_states_provinces.zip)）生成，同样属于公共领域：[使用条款](https://www.naturalearthdata.com/about/terms-of-use/)写明可任意修改和分发，不要求署名（2026-12-11 核对）。

只保留有 ISO 3166-2 代码的地区，取 `iso_3166_2`、`name`、`name_zh` 和轮廓；过小的岛略去；容差 0.03°（约 3 公里），相邻两省共用的边只简化一次，交界处没有缝；坐标取三位小数。重新生成：`python3 -I Scripts/prepare_province_data.py 解压目录/ne_10m_admin_1_states_provinces 输出.json 0.03`。

| 项目 | 数值 |
| --- | --- |
| 地区 / 轮廓 / 顶点 | 4,195 / 6,573 / 205,522 |
| 派生 JSON 大小 | 3,715,618 字节 |
| 派生 JSON SHA-256 | `27ba17b02d1f625292a0bf8c9776c8175f3a9d02573c20d99bcf536b95cf5af2` |
| 原始 ZIP | 14,909,524 字节；下载时没有记录版本号和校验值 |
