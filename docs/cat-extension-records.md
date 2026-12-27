# 恢复 Cat 右键菜单和清理重复扩展记录

## 检查右键菜单是否已启用

在「系统设置 → 通用 → 登录项与扩展 → 扩展 → Finder」中打开 Cat 的开关。也可以从「Cat 设置 → 通用 → 权限」进入系统设置。回到访达，右键点击本地文件验证菜单。 [Apple 的扩展设置说明](https://support.apple.com/zh-cn/guide/mac-help/mtusr003/mac)

如果扩展已启用、登记路径正确，菜单仍未出现，按 Option–Command–Esc，选择「访达」，点击「重新开启」后再试。

需要核对状态和扩展实际来自哪个应用时，在终端运行：

```sh
/usr/bin/pluginkit -m -v -i iuxt.cat.FinderSyncExt
```

行首的 `+` 表示已启用，`-` 表示已禁用。输出的路径应指向平时使用的 Cat。终端中也可以为当前用户启用扩展：

```sh
/usr/bin/pluginkit -e use -i iuxt.cat.FinderSyncExt
```

## 本地构建如何避免重复登记

日常使用建议固定从 `/Applications/Cat.app` 启动，用 `./build.sh` 更新。脚本会登记安装版并检查扩展路径和启用状态。仅编译时，在 Xcode 选择项目自带的 `Cat` 或 `FinderSyncExt` 方案，命令行也请使用 `-scheme`。

```sh
xcodebuild -project Cat.xcodeproj -scheme Cat -configuration Debug -destination 'platform=macOS' build
```

Xcode 会在构建末尾将应用登记到 Launch Services。[Swift Build 的应用登记逻辑](https://github.com/swiftlang/swift-build/blob/main/Sources/SWBTaskConstruction/TaskProducers/OtherTaskProducers/ProductPostprocessingTaskProducer.swift#L654-L680)

两个共享方案都在构建结束后调用[清理脚本](../scripts/clean-extension-records.py)，仅撤销本次 `Build/Products/<配置>/Cat.app` 的登记。测试和调试启动 Cat 时，macOS 可能再次登记这个副本。两个方案都会在停止运行后再次清理，`Cat` 方案也会在测试结束后清理。脚本保留构建文件和访达扩展开关。[Xcode 方案的后置操作](https://developer.apple.com/documentation/xcode/customizing-the-build-schemes-for-a-project)

直接用 `-target` 构建、手动打开其他副本或挂载安装镜像不会触发方案的后置操作。自定义输出目录不符合上述路径结构、构建被强制中断时也可能留下记录。若有旧登记，在项目根目录先预览以下两条命令，确认路径后去掉 `--dry-run` 执行。

```sh
# 已失效的 Cat 或 RClick 路径
python3 scripts/clean-extension-records.py --dry-run
# 当前项目的 Xcode 构建副本，保留日常使用的安装版
python3 scripts/clean-extension-records.py --dry-run --keep-installed /Applications/Cat.app
```

## 查找重复登记

在 macOS「系统设置 → 通用 → 登录项与扩展」中选择「按 App」，有时会看到多条名为 Cat 的「文件提供程序」记录。不同路径的应用副本可能各占一条。

在同一个终端窗口执行以下步骤。先定义查询和撤销系统登记时用到的命令路径。

```sh
CAT_LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Support/lsregister
```

用 Swift 列出当前系统能找到的 Cat 应用副本。需要已安装 Xcode 或 Xcode 命令行工具。

```sh
/usr/bin/swift -e '
import AppKit
for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "iuxt.cat") {
    print(url.path)
}
'
```

如果没有开发工具，可以直接查询 Launch Services 的登记。这个列表也可能包含已经不存在的历史路径。

```sh
"$CAT_LSREGISTER" -dump | /usr/bin/awk '
    /^bundle id:/ { path = "" }
    /^path:/ {
        path = $0
        sub(/^path:[[:space:]]*/, "", path)
        sub(/ \(0x[[:xdigit:]]+\)$/, "", path)
    }
    /^identifier:[[:space:]]+iuxt\.cat[[:space:]]*$/ && path != "" {
        print path
        path = ""
    }
' | /usr/bin/sort -u
```

需要核对访达扩展来自哪一份应用时，再查 PlugInKit。即使这个命令只返回一条扩展，仍应按应用路径核对系统设置里的重复条目。

```sh
/usr/bin/pluginkit -m -A -D -v -i iuxt.cat.FinderSyncExt
```

## 撤销指定旧副本的登记

先确认平时使用的 Cat 路径。它可能在 `/Applications`、`~/Applications`，也可能是你正在使用的本地构建。把下面的示例路径换成查询结果里确定不用的旧副本。目标应是完整的 `.app` 路径。

如果查询结果里有 `/Volumes/Cat/Cat.app`，那是已挂载安装镜像中的副本。确认常用版本已经装好后，在访达边栏推出 Cat 镜像，再查询一次。

```sh
old_app="$HOME/路径/旧构建/Cat.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old_app/Contents/Info.plist"
```

确认输出是 `iuxt.cat`，同时路径与要保留的副本不同，再执行以下命令。每次处理一个路径。命令会撤销系统登记，应用包和用户数据仍留在磁盘上。

```sh
"$CAT_LSREGISTER" -u "$old_app"
```

## 验证清理和恢复登记

重新运行「查找重复登记」中的应用路径查询，然后重新打开「系统设置 → 通用 → 登录项 → 扩展」。确认旧路径和对应条目消失，常用副本仍能查到。如果旧路径还在，再针对同一路径执行一次撤销命令并复查。

如果撤销了需要使用的副本，可以用同一个路径恢复登记。

```sh
"$CAT_LSREGISTER" -f "$old_app"
```

通过 [build.sh](../build.sh) 安装时，脚本还会根据 DerivedData 中的项目信息撤销从当前源码目录构建的旧副本登记。安装脚本和[发布打包脚本](../scripts/build.py) 在退出前都会再次清理本次临时构建的登记，以应对构建中途失败的情况。
