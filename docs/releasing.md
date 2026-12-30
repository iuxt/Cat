# 自动打包与发布

`main` 的 `VERSION` 递增后，[GitHub 工作流](../.github/workflows/release.yml)自动构建并发布 Release。版本号未增加或低于当前分支历史中的最高稳定版标签时，工作流跳过发布。工作流为发布提交创建 `vX.Y.Z` 标签，允许同一提交重试，保留其他提交已有的标签。分支策略将正式发布限定在 `main`。

## 版本命令

根目录的 `VERSION` 是唯一版本源。`scripts/version.py` 同步主应用和 Finder 扩展的 Debug、Release 配置。应用的关于页从构建后的 App 包读取版本号。

```bash
./scripts/version.py
./scripts/version.py check
./scripts/version.py sync
./scripts/version.py bump-patch
./scripts/version.py bump-minor
./scripts/version.py bump-major
```

直接运行脚本或指定 `get` 都会输出当前版本。手动编辑 `VERSION` 后运行 `sync`。`check` 只校验，版本的每一段必须在 0 到 65534 之间。升级次版本或主版本会清零低位。提交 `VERSION` 和 `Cat.xcodeproj/project.pbxproj`，然后按常规流程合入 `main`。

## GitHub Actions 签名配置

在仓库的 **Settings → Secrets and variables → Actions → Secrets** 中配置以下 Repository secrets。

| 名称 | 内容 |
| --- | --- |
| `MACOS_SIGN_IDENTITY` | 本机 `security find-identity -v -p codesigning` 输出中所选 Apple Development 身份的 40 位 SHA-1 指纹 |
| `MACOS_CERTIFICATE_P12_BASE64` | 含同一张证书及其私钥的加密 `.p12` 文件的 Base64 内容 |
| `MACOS_CERTIFICATE_PASSWORD` | 上述文件的密码 |
| `SPARKLE_PRIVATE_KEY` | 原有 Sparkle 更新签名密钥，与 Apple 证书分开管理 |

在 Mac 上可用 `base64 -i "/path/to/signing.p12" | pbcopy` 复制已有加密文件的 Base64 内容，粘贴到相应 Secret 后清空剪贴板。Base64 仅为编码。请勿将文件、编码内容或密码写入仓库、构建日志或 Release。

托管 runner 通过 `python3 scripts/build.py --github-release` 构建。只有签名脚本接收证书和密码，Xcode 构建子进程不继承这些值。脚本将证书导入临时钥匙串，核对指纹，从内到外签名并验签，退出时删除临时钥匙串。缺少配置、密码错误、证书无效或指纹不匹配都会停止发布。更换证书时需同步更新三个 Apple 签名 Secret。PR 工作流无需这些值。

公开的应用签名包含证书持有人信息，可能包括邮箱。Apple Development 是开发证书，不能替代面向 Mac App Store 外分发的 [Developer ID 与公证](https://developer.apple.com/macos/distribution/)。

## 本地打包

```bash
bash scripts/build.py
```

打包需要 Xcode 27 和 Go 1.26 或更新版本。脚本默认构建 macOS 27+ 的 Apple Silicon（arm64）版本，嵌入 OpenPGP 引擎。与 `./build.sh` 一样，默认选择钥匙串中唯一的 Apple Development 身份，也可通过 `MACOS_SIGN_IDENTITY` 指定完整名称或指纹。仅本地临时打包可用 `MACOS_SIGN_IDENTITY=- bash scripts/build.py`。产物默认放在 `.build/release/packages/`，可用 `--build-dir` 指定构建目录。默认先校验版本一致性，`--no-check` 可跳过这一步。以 `3.0.1` 为例，产物包括：

```text
Cat-v3.0.1.dmg
Cat-v3.0.1.dmg.sha256
Cat-v3.0.1.app.zip
Cat-v3.0.1.app.zip.sha256
```

GitHub 工作流通过 `scripts/deploy.py` 判断是否需要发布、验证这些文件的校验和，并生成发布参数和 Release 正文。工作流使用 `contents: write` 权限创建 Release 并上传附件。构建和打包日志在 Actions 中保留 14 天。

打包退出时会清理本次的 Xcode 构建目录和签名中间文件。发布包、校验和及日志保留在输出目录。

也可以指定 Intel 或 Universal 架构。不同架构的文件名相同，分别指定构建目录可以保留各自的产物。最低系统版本仍为 macOS 27。

```bash
bash scripts/build.py --arch x86_64 --build-dir .build/release-intel
bash scripts/build.py --arch universal --build-dir .build/release-universal
```

### DMG 布局和校验

本地和 GitHub Actions 共用 `scripts/build.py`。优先使用 `brew install create-dmg` 安装的工具，缺少时自动使用系统的 `hdiutil`。两条路径均无需启动 Finder 或安装 Python 第三方包。

镜像卷名使用 `Cat-v<版本号>`。打包时将 `Resources/dmg.svg` 复制为卷内的 `.background/install.svg`，并在 `Resources/dmg.DS_Store` 模板的副本中更新背景 Alias。修改版本号无需重新制作模板。模板仅包含一个叶节点，保存窗口、图标视图和两个图标的位置。若要更换模板，请同步检查 `scripts/dmg.py` 中的记录结构和布局校验。

生成镜像后，脚本将其只读挂载到临时目录，检查卷名、应用版本、Applications 软链接、SVG、Finder 布局和背景引用。只有校验并卸载成功后才会将本次产物和 SHA256 文件移入 `packages/`。运行以下命令可用临时镜像测试版本变化、备用打包和错误布局拦截。

```bash
python3 scripts/test-dmg.py
```

## 更新日志

在包含完整历史和标签的仓库中运行 `python3 scripts/deploy.py notes` 即可预览 GitHub Release 正文，无需打包或签名。发布时，`assets` 将同一份正文写入构建目录的 `release-notes.md`，由工作流直接上传。

脚本在当前提交可达的 `vX.Y.Z` 正式标签中选择低于待发布版本的最高版本，跳过预发布标签和重试时已存在的本版标签。从该标签之后到 `HEAD`，按提交时间倒序列出最多 100 条原始标题。合并提交和仅变更版本号的标题不计入上限。完整提交记录链接指向两个标签的 GitHub 对比页。首次发布从全部历史生成，链接指向本次标签的提交列表。

如需手写补充，在 [CHANGELOG.md](../CHANGELOG.md) 中按现有格式添加对应版本的二级标题。该节内容会放在自动列表之前，安装说明保留在正文末尾。`[Unreleased]` 和其他版本的说明不会带入本次发布。例如，发布 `3.2.3` 时可写成以下形式。

```markdown
## [3.2.3]

### Highlights

首次使用新功能时，请在设置中启用它。
```

## Sparkle 应用内更新

在「设置 → 关于 → 检查更新」手动启动 Sparkle。Cat 通过 `SPUUserDriver` 用 SwiftUI 显示版本说明、下载进度、错误提示和安装选项。Sparkle 负责检查更新、验证签名、下载、安装和重新启动。应用读取 GitHub 最新正式 Release 的 [appcast.xml](https://github.com/iuxt/Cat/releases/latest/download/appcast.xml)，检查签名和应用标识，再根据 `CFBundleVersion` 判断是否有更新。主应用和扩展的构建版本均跟随 `VERSION`，发布新版时需递增。应用默认不在后台检查或安装。

手动检查时，应用立即显示检查窗口，同时启动 Sparkle 检查并通过 GitHub Releases API 获取最新正式版正文（超时 3 秒）。如果 Sparkle 先找到更新，窗口先显示签名清单中的日志，收到匹配的正文后再刷新。更新窗口仅使用标签与 Sparkle 检出的版本一致的正文，显示补充说明、更新日志和完整提交记录链接。发布时，脚本也会将不含安装说明的 Markdown 嵌入签名清单。API 限流、超时、正文缺失或版本不一致时，窗口使用清单中的日志。旧版 HTML 说明通过 SwiftUI 的 `WebView` 显示，禁用脚本和外部资源，点击网页链接会打开默认浏览器。

Release 工作流仅在生成更新清单时读取 GitHub Actions 仓库密钥 `SPARKLE_PRIVATE_KEY`。值为 Sparkle 导出的 Base64 格式 Ed25519 私钥。对应公钥保存在主应用 `Info.plist` 的 `SUPublicEDKey`。私钥应保存在仓库外并妥善备份。Sparkle 签名和 Apple 代码签名相互独立。

本地先运行上面的打包命令，再执行以下命令验证发布产物并生成签名清单。路径可包含空格。

```bash
python3 scripts/deploy.py assets --ed-key-file "/path/to/sparkle.key"
```

如打包时使用了 `--build-dir`，请为两条命令传入相同目录。脚本从该目录下的 `SourcePackages` 调用与应用版本匹配的 Sparkle 工具。它只将当前版本的 ZIP 写入清单，指向对应的固定版本下载地址。脚本会验证清单和 ZIP 的签名，缺少密钥或验签失败时停止发布。请将生成的 `appcast.xml` 与 ZIP 一同上传到同一正式 Release，签名后不要编辑文件。

首次迁移时，旧版用户需从 GitHub Releases 手动安装一次带 Sparkle 的版本。首个包含 `appcast.xml` 的正式 Release 发布前，线上更新源不可用。

## 安装与重试

GitHub Release 使用 Apple Development 签名，未经 Apple 公证。从旧的 ad-hoc 版本升级后可能需要重新授予隐私权限。首次启动若被 Gatekeeper 拦截，将应用拖到 Applications 并尝试启动后，按照 Apple 的说明在「系统设置 → 隐私与安全性」中允许打开。随后在系统设置中启用 Cat 的 Finder 扩展。[Apple 安装说明](https://support.apple.com/en-gb/102445)

发布包沿用本地模式的权限配置，包括 `com.apple.security.cs.disable-library-validation`。主程序与归档工具关闭 App Sandbox，Finder 扩展保留系统要求的沙盒。两种构建共用 `~/Library/Application Support/Cat/CatDatabase.sqlite`，首次启动会[迁移旧配置](configuration-storage.md)。本地构建的 IPC 仍使用 `CatLocal/`，开发者签名构建的 IPC 仍使用 App Group。

从旧名称的版本切换到 Cat 时，请手动安装。Cat 使用新的应用标识 `iuxt.cat` 和独立数据库 `CatDatabase.sqlite`。此前从 v3.0.1 或更早版本升级到 v3.0.2 时也曾切换应用标识和数据库。

如果旧版提供「通用 → 设置管理」，请先导出设置和自定义模板。安装 Cat 后导入备份，在系统设置中停用旧版 Finder 扩展并启用 Cat，按需重新设置开机启动和文件关联。

设置备份不包含 OpenPGP 密钥。请保留旧版密钥环，在 Cat 的「OpenPGP → 密钥管理」中导入密钥并验证能解密原有文件。新版密钥环位于 `~/Library/Application Support/Cat/OpenPGP/`。

临时构建或上传失败时，可以在 Actions 重新运行同一个工作流。重试仍使用原提交的 `VERSION` 和代码。
