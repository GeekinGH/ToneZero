# 用 Linux 电脑维护 ToneZero

Linux 电脑可以当主力开发机。它跑不了 Xcode、iOS 模拟器和签名/侧载，但 GitHub Actions 会在 `xcode-27` runner 上编译、测试并打包未签名 IPA。两边通过 GitHub 交接；Mac 只在需要真机/签名验证时才用。

## 分工

| 工作 | Linux | GitHub Actions | Mac（按需） |
| --- | --- | --- | --- |
| 代码、文档、发布说明、本地化文案 | 可以 | — | — |
| 本地化 / 字符串 / 发布说明检查 | 可以 | 打标签构建也会跑 | — |
| `swiftc -parse` 语法检查 | 可以 | — | — |
| Swift 包测试 | 不行（依赖苹果框架） | 手工触发时跑 | 可以 |
| 完整 Xcode 归档 + 未签名 IPA | 不行 | 可以 | 可以 |
| 发布 Release、回写侧载源 | 可以（`git push`/`gh`） | `v*` 标签触发 | — |
| 模拟器、界面渲染、真机、签名、侧载 | 不行 | — | 可以 |

## Linux 一次性配置

1. 安装 `git`、`python3` 和 [GitHub CLI](https://cli.github.com/)。Swift 工具链可选，只用来做纯语法解析。
2. 登录 GitHub（WorkBuddy 账号不等于 GitHub 权限）：

   ```bash
   gh auth login
   gh auth setup-git
   ```

3. 克隆仓库，并把这份克隆目录设为 WorkBuddy 工作区：

   ```bash
   git clone https://github.com/GeekinGH/ToneZero.git
   cd ToneZero
   ```

   WorkBuddy 账号不会同步两台机器上的本地目录。GitHub 上的 Git 仓库才是唯一真源。

## 本地可跑的检查

```bash
python3 scripts/check-localization.py
python3 scripts/check-swift-strings.py
python3 scripts/compose-release-notes.py --check vX.Y.Z   # 改成正在准备的版本号
```

改过的 Swift 文件可以做纯语法解析，不需要苹果 SDK：

```bash
swiftc -parse path/to/ChangedFile.swift path/to/OtherFile.swift
```

## 没有 Xcode 时如何做完整编译和测试

在 `main` 上手工触发现有构建工作流：

```bash
gh workflow run release-unsigned.yml --ref main
gh run list --workflow release-unsigned.yml --limit 3
gh run watch <run-id>
```

手工运行会构建 Airlift、跑完三个 Swift 包的测试、检查本地化、归档 App 并上传一个测试 IPA。它**不会**创建 Release，也不会改侧载源，因为所有发布步骤都限定在 `v*` 标签。改动 Swift 代码、Xcode 工程或 Airlift 补丁后，合并前跑一次。

## 日常修改流程

1. 在 Linux 上改好、提交，跑上面的本地检查。
2. 推到 `main`。推 `main` 故意不触发构建。
3. 只要动了代码或工程文件，就手工触发一次构建工作流。
4. 只有模拟器、界面、签名、侧载、真实通话录音验证才交给 Mac，交接时写清具体构建版本和测试步骤。

## 从 Linux 发版

1. 在 `ToneZero.xcodeproj/project.pbxproj` 里改 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`（Debug / Release 两处都要改）。
2. 把新说明放到 `RELEASE_NOTES.md` 最前面，标题为 `## vX.Y.Z`。只有第一节会发布，旧版本说明必须留在后面。
3. 用新版本号跑三个本地检查。
4. 提交并推标签：

   ```bash
   git push origin main
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```

5. 标签触发 `xcode-27` 上的 CI：校验标签与二进制版本一致、按第一节生成正文、发布未签名 IPA，并把更新后的 `altstore-source.json` 提交回 `main`。
6. 观察并核对：

   ```bash
   gh run watch <run-id>
   gh release view vX.Y.Z
   curl -fsSL https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
   git pull --ff-only origin main
   ```

## 限制与注意

- Swift 包测试无法在 Linux 本地跑：`ToneCore` 依赖 `AVFoundation`、`AudioToolbox`、`CryptoKit`，`ToneAccess` 依赖 `Darwin` 和 `AirliftFFI`。请用手工 CI 运行代替。
- Linux 上必须自己 `gh auth login` 才能推送和触发工作流；Mac 上的登录状态不会带过去。
- IPA 保持未签名。签名由用户在本机用 SideStore、AltStore、Feather 等工具完成。
- CI 归档失败时，在 Linux 修好后重新手工触发；手工运行全绿之前不要打正式标签。
