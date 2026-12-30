# Cat 配置存储

本地构建和开发者签名构建共用 `~/Library/Application Support/Cat/CatDatabase.sqlite`。主程序通过 SwiftData 读写，Finder 扩展通过 IPC 接收菜单快照。当前数据库版本为 2，导出设置的 plist 格式仍为版本 1。

## 表结构

下表列出 SwiftData 的模型名和业务唯一键。SwiftData 管理物理表名、内部主键及索引。

| 模型 | 唯一键 | 主要字段和用途 |
| --- | --- | --- |
| `AppEntity` | `id` | `urlString`、`itemName`、`argumentsData`、`environmentData`、继承及打开方式开关、工具栏和菜单可见性、`sortOrder` |
| `ActionEntity` | `id` | `name`、`icon`、`isEnabled`、`sortOrder` |
| `NewFileTypeEntity` | `id` | `fileExtension`、`name`、`icon`、`isEnabled`、`sortOrder`、`templatePath`、`openAppPath` |
| `CommonDirEntity` | `id` | `name`、`pathString`、`pathEncodingVersion`、`icon`、`sortOrder` |
| `PreferenceEntity` | `(scope, key)` | `type`、`value`、`data`、`updatedAt`，每项偏好一行 |
| `InputMethodRuleEntity` | `(bundleID, ruleType)` | `appName`、`sourceID`、`sortOrder`、`updatedAt`，应用级输入法规则 |
| `RuntimeState` | `key` | `type`、`value`、`data`、`updatedAt`，网络流量、下次重置时间、菜单栏位置恢复记录 |
| `DataVersion` | `key` | `version`、`updatedAt`，记录初始化和数据迁移版本 |

另外保留旧沙盒兼容表 `BookmarkEntity`，升级和重置时保留原有的目录授权记录。应用及常用目录表中闲置的 `isEnabled` 字段已移除，动作和文件类型的启用开关仍然有效。

## 偏好值与输入法规则

`bool`、`int`、`double`、`string` 和 `json` 写入文本列 `value`。二进制内容使用 `data` 列。含日期或嵌套二进制内容的旧属性列表以 `plist` 类型保留。没有记录的键使用代码默认值，显式的 false、0 和空字符串分别保留原类型。

| scope | key 示例 | type | value 示例 |
| --- | --- | --- | --- |
| `general` | `showMenuBarExtra` | bool | true |
| `finder` | `foldAppsMenu` | bool | false |
| `archive` | `compressionLevel` | int | 5 |
| `pgp` | `outputFormat` | string | asc |
| `inputMethod` | `defaultSourceID` | string | com.apple.keylayout.ABC |
| `monitor.cpu` | `enabled` | bool | true |
| `monitor.cpu` | `CPU_popup_keyboardShortcut` | json | [59,55] |

监控模块保留原有细项键名，按模块分组。无法从前缀归类的键放到 `monitor`。模块启用开关由主程序管理，监控模块独立管理细项。

每个应用可以同时有一条手动规则 `manual` 和一条自动记忆 `remembered`。手动规则优先，删除后可继续使用原来的记忆记录。自动记忆只更新相应应用的一行。开关、是否记忆和默认输入法保存在 `inputMethod` 作用域。

## 升级和回退

1. 首次打开时，主程序锁定配置目录，防止两个构建同时升级。已升级的库直接打开，跳过旧来源。
2. 如果存在上一版单库，先在同一目录创建 `CatDatabase-v1.backup`。已有备份会保留。升级只读单库中的数据，不会重新导入旧偏好或覆盖后来修改的设置。
3. 如果尚无单库，检查 `Application Support/CatLocal/CatDatabase.sqlite` 和 `group.iuxt.cat` 容器中的同名数据库。都存在时优先使用当前构建原来的库，只有一份时使用该库。读取对应的主程序、早期沙盒及 `iuxt.cat.resource-monitor` 偏好。首次安装初始化默认菜单，已有空库保持为空。
4. SQLite 在线备份 API 复制已提交的 WAL 记录。SwiftData 在临时副本中转换偏好、输入法规则、运行状态和模板路径，写入 `unified-settings = 2`。首次建库时原子发布，升级已有单库时由 SQLite 事务提交。
5. 转换失败会报告错误，保留原库。修复旧数据后可重新启动。退回上一版单库需要先退出 Cat，另存当前数据库及其 WAL、SHM 文件，再将旧备份的副本作为 `CatDatabase.sqlite` 使用。新库的后续改动不会同步回旧备份。

## 导入、重置和文件边界

- 设置导出沿用原 plist 格式。只在迁移和导入导出时转换旧的输入法 JSON。导入或重置时，菜单、主程序偏好和输入法规则在同一事务中提交。
- 监控模块细项、运行状态及密钥不在设置导出范围内。重置监控模块时保留网络累计值，清除旧的重置计划和临时位置记录。
- `Templates/` 存放实际模板。库中使用相对于该目录的路径，外部文件仍保留绝对路径。OpenPGP 密钥环继续使用 `OpenPGP/`。
- 登录项和默认文件关联由 macOS 管理。IPC 套接字与启动标记继续使用 Finder 扩展有权限访问的目录。
- 运行时可能出现 `-wal` 和 `-shm` 文件。备份运行中的数据库时应使用 SQLite 在线备份，单独复制主文件可能遗漏最新事务。完整迁移还需单独处理模板和密钥。
