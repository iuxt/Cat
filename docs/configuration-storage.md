# Cat 配置存储

本地构建和开发者签名构建都使用 `~/Library/Application Support/Cat/CatDatabase.sqlite`。主程序通过 SwiftData 读写。Finder 扩展通过 IPC 接收菜单快照，无需访问数据库、模板或密钥目录。

## 表结构

下表使用 SwiftData 的模型名和属性名。SwiftData 管理物理表名、内部主键、索引及模型版本，业务代码按下列唯一键定位记录。

| 模型 | 唯一键 | 主要字段和用途 |
| --- | --- | --- |
| `AppEntity` | `id` | `urlString`、`itemName`、`argumentsData`、`environmentData`、继承及打开方式开关、工具栏和菜单可见性、`sortOrder` |
| `ActionEntity` | `id` | `name`、`icon`、`isEnabled`、`sortOrder` |
| `NewFileTypeEntity` | `id` | `fileExtension`、`name`、`icon`、`isEnabled`、`sortOrder`、可空的 `templatePath` 和 `openAppPath` |
| `CommonDirEntity` | `id` | `name`、`pathString`、`pathEncodingVersion`、`icon`、`sortOrder`、`isEnabled` |
| `PreferenceEntity` | `(scope, key)` | `scope: String`、`key: String`、`payload: Data`，每个设置一行 |
| `DataVersion` | `key` | `version: Int`、`updatedAt: Date`，记录初始化和数据迁移版本 |
| `BookmarkEntity` | `id` | 保留旧沙盒的 `pathString`、`bookmarkData`、`createdAt`，供旧库升级使用 |

`PreferenceEntity` 使用两个作用域。同名键可以在两个作用域中独立存在。

| scope | 内容 | 示例 |
| --- | --- | --- |
| `app` | 通用、菜单、全局启动参数、归档、OpenPGP 输出选项、输入法和监控模块开关 | `showMenuBarExtra`、`archiveCompressionLevel`、`inputMethodConfiguration`、`resourceMonitor.CPU.enabled` |
| `monitor` | 监控模块各自的显示方式、更新间隔、快捷键、图表范围及流量累计值 | `CPU_widget`、`Network_usageTotals` |

`payload` 保存单个二进制属性列表值。布尔、整数、字符串、数组和 Data 可以原样往返。输入法规则沿用原来的 JSON Data 编码。未设置的键没有记录，读取时使用代码默认值，因此显式的 false、0 和空字符串不会丢失。

导入设置或重置时，菜单表与 `app` 中受管理的键一起提交。设置导出沿用原有 plist 格式，包含菜单、允许导出的偏好和模板，监控模块细项及密钥不在导出范围内。重置监控模块时保留网络累计值。

## 首次启动与回退

1. 已存在新库时直接打开，跳过全部旧来源。重置设置、切换构建方式和再次启动均不会重新导入。
2. 新库不存在时，检查 `Application Support/CatLocal/CatDatabase.sqlite` 和 `group.iuxt.cat` 容器中的同名数据库。两份均存在时，优先使用当前构建原来的库。只有一份时使用该库。若均不存在则初始化默认菜单。已有空库保持为空。
3. 读取对应的主程序偏好、早期沙盒配置和 `iuxt.cat.resource-monitor` 偏好。只导入主程序声明的键，排除系统窗口状态等数据。App Group 中已设置的菜单布局优先。
4. 使用 SQLite 在线备份 API 将旧库连同已提交的 WAL 记录复制到临时目录。SwiftData 在副本上升级结构，写入偏好和 `unified-settings` 版本记录。再次生成完整快照后原子发布，已有目标不会被覆盖。
5. 迁移失败会报告错误，保留旧数据库和偏好，下次启动可以重试。退回旧版本时，旧程序仍使用原来的数据。新版本中的改动不会同步回旧库。

## 文件边界

- `Templates/` 存放实际文件和目录模板，表内保存引用。OpenPGP 密钥环继续使用 `OpenPGP/`。
- 登录项及默认文件关联由 macOS 管理。IPC 套接字与启动标记继续使用 Finder 扩展有权限访问的目录。
- SQLite 运行时可能创建 `-wal` 和 `-shm` 文件。备份运行中的数据库时应使用 SQLite 在线备份，单独复制主文件可能遗漏最新事务。完整迁移到另一台机器还需单独处理模板和密钥。
