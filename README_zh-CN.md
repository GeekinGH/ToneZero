# ToneZero

> [English](README.md) · 简体中文

ToneZero 静音的是 iPhone / iPad 通话录音开头和结尾那句**人声告知**「此通话将被录音」。静音之后录音里就没有这句话，通话双方都听不到这条告知。你在 App 里点一下就能静音，也可以交给快捷指令或 Siri，锁屏、充电、定时都行。

> **状态**：3.0。未签名 IPA 在 [Releases](https://github.com/GeekinGH/ToneZero/releases)；把[侧载源](#安装)加到 SideStore、AltStore 或 Feather 就能收到更新。配对、静音和真实通话录音已在真机上一起验证过。

## 目录

- [它能做什么、不能做什么](#它能做什么不能做什么)
- [安装](#安装)
- [首次使用：两种通道分开走](#首次使用两种通道分开走)
- [日常使用](#日常使用)
- [快捷指令](#快捷指令)
- [Siri](#siri)
- [常见问题（A&Q）](#常见问题aq)
- [许可与致谢](#许可与致谢)

## 它能做什么、不能做什么

先讲清楚边界，免得装完发现「怎么还有声音」：

**能静音**：开头和结尾那句人声告知。存进文件里的那句话没了，通话双方都听不到。

**不能静音**，因为它们不走这些文件，而是 iOS 从只读系统卷直接播放：

- 开头那三声「嘟…嘟…嘟…」倒计时；
- 录音开始那一声短促的「叮」；
- 长通话中周期响起的提示音（把单次通话控制在 4 分钟内就不会遇到）。

静音件是三个文件：一个 AAC 的 `.m4a`，两个 `.caf`（编码看设备和语言，可能是 Opus，也可能是 PCM）。替换件的容器、编码、采样率、声道必须和原件对得上，否则 iOS 可能干脆不生成录音文件。三档时长任你选，和向导第 2 步、设置里的选项是同一处：

- **原件等长**（默认）：按每条原件自己的时长精确重建，按编码 packet 对齐、补回 priming。三条原件长短不一，静音件也保持不一。
- **生成最短**（约 0.04 秒）：两个 packet，已是生成器的下限。
- **内置极限**（0.01–0.02 秒）：写入 App 自带的三个固定静音文件，m4a 0.01 秒、两个 caf 各 0.02 秒。这是全包里最短的一档，但固定字节不会跟着 iOS 的格式变化走。

后两档标着「实验性」，因为目前只有「原件等长」在其他设备上确认过。iOS 要等告知声播完才开始录音，所以两档短的能让录音更早开始。「检查」会把文件读回来解码成波形测峰值，别的工具写进去的静音也能认出来。

ToneZero 不是后台常驻服务，状态行是你打开它、或快捷指令 / Siri 调它时的一次记录。系统更新、改系统语言都会把告知声放回来，再静音一次就好。

> 法律提醒：静音之后，对方不会再听到「此通话将被录音」这句话。有些地区要求保留这句告知，去掉它可能违法。请只在法律允许、且已取得必要同意的场合使用。首页和向导欢迎页也写了这句话。

## 安装

### 添加源（推荐）

把下面的地址加到 SideStore、AltStore、Feather 或 LiveContainer 的源列表：

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

之后 ToneZero 会出现在你的签名工具里，有新版本也会在那里提示。CI 每次发版后自动更新这个文件。源的独立介绍见 [docs/source-intro.md](docs/source-intro.md)。

### 手动下载 IPA

从 [Releases](https://github.com/GeekinGH/ToneZero/releases) 下载最新的 `ToneZero-v*-unsigned.ipa`，用自己的证书侧载。

IPA **未签名、也不在 App Store**，签名工具会重新签。首次打开进入向导，直写通道 5 步、配对通道 7 步，每一步都能跳过，之后从首页补做。直写通道的检测是只读的，只读文件、不写任何东西。

> LiveContainer 里还有一些额外限制，见 [常见问题](#常见问题aq)。

### 签名与 Bundle ID

安装方式决定你要不要动签名设置。

**从源安装（SideStore / AltStore / Feather）。** 这些工具按 IPA 里自带的 Bundle ID 签名，不用你设置，装出来的应用标识就是 `com.tonezero.app`。免费 Apple ID 也可以，SideStore / AltStore 每七天会自动续签。

**下载 IPA 用其他工具或证书自己签。** 大多数侧载工具在签名时可以指定 App ID / Bundle ID / provisioning identifier，把它设成 `com.tonezero.app`。检查接受这个精确值，也接受带团队前缀的 `团队ID.com.tonezero.app`；通配符（`*`、`.*`）和其他标识一律拒绝。证书类型不限：免费 Apple ID、付费开发者、Ad-Hoc 都能过，也不需要 Siri 权限。有些工具默认改写标识，最常见的是 Signulous，它会写成 `app.xxx.yyy`；在那儿打开 **Match provisioning identifier**，让标识保持 `com.tonezero.app`。

**怎么确认签对了。** 向导第 3 步的直写检测是只读的，以真机实测为准：先真正连接、读一个提示音，再下结论。通道能用就判可用，哪怕签名标识不一致（LiveContainer 里就是这样）。只有当 XPC 连接本身失败、同时标识也不一致时，才报签名不匹配；读文件失败则保留它自己的原因。装好之后到 设置 › 系统兼容性 看「直写通道」一行和失败原因，设置 › 运行日志 › 查看日志里还会记一条签名摘要（`appid=`、`bundle=`、`identifiesAs=`、`bundleMatch=`）。

换成别的 ID 会装成第二个 App：路由、配对和备份都留在旧 App 的容器里，先导出 ZIP。不主动导出，数据就不出 App 容器：没有 App Group、没有 iCloud 容器，也不和其他 App 共享钥匙串。

### 从 2.x 升级

同一个 Bundle ID 直接覆盖安装，是升级，不是第二个 App。

- **备份、配对文件、状态都保留。** 首次启动时 3.0 会把配对文件和状态日志从 `Documents` 一次性搬进私有的 `Application Support/ToneZero`。原件备份不搬，仍在 `Documents/ToneZeroBackups`，文件 App 里照常可见。
- **缓存的静音件只要还匹配这台设备就继续可用**，快速模式不受影响。
- **向导认得这是升级**：欢迎页会说明，已有配对文件可直接复用，不必重新配对。剩下的是直写检测、Wi-Fi / 隧道检查和应用静音。
- **选好的通道在 3.x 各版本之间保留**，不用重选；重装会清掉，首次启动重新检测。

## 首次使用：两种通道分开走

两条通道都能改到提示音文件，但前置条件完全不同。**向导先只读检测直写通道，通过就记住这条路线，以后不再测。** 向导步数随通道变：直写 5 步，配对 7 步。下面分开讲，先看你要走哪条。

| | 直写通道 | 配对通道 |
|---|---|---|
| 怎么读写 | 经 `siriactionsd` 直接读写本机文件 | 经 Airlift 走 LocalDevVPN 回环隧道 |
| 前置条件 | 不需要配对、隧道、Wi-Fi；**没有 iOS 版本闸门**，由本机检测决定 | 需要 Wi-Fi、配对文件、隧道已连；仅 iOS / iPadOS 18.1 – 27.2 beta 2 |
| 向导步数 | 5 步 | 7 步 |
| 文件锁定 | 支持（默认关） | 不支持 |
| 快捷指令 | 一条动作即可 | 要先拉起隧道，共六条动作 |

下面所有截图来自中文设备、中文界面（iOS 27.0.1）。英文设备的同一套界面截图见 [README.md](README.md)，放在 `docs/screenshots/en/`。

### 通道 A：直写（5 步）

1. **欢迎页**：说明这个 App 做什么、法律提醒、原件怎么找回（恢复备份或改系统语言）、哪些声音不会消失。

   ![欢迎页](docs/screenshots/wizard-welcome.webp)

2. **选静音时长**：原件等长（默认）、生成最短（约 0.04 秒）、内置极限（0.01–0.02 秒）。三档说明见上文。

   ![选择静音时长](docs/screenshots/wizard-length.webp)

3. **检测直写通道**：这一步只读原件，不写任何东西。这台设备上直写可用，且配对通道的 iOS 窗口还开着，所以两条都可选。选 **Direct channel**，Wi-Fi、隧道、配对三步会直接从流程里消失，总共 5 步。

   ![直写可用，两条通道都可选](docs/screenshots/wizard-detect-result.webp)

4. **应用静音（第 4/5 步）**：先备份原件，再按选定时长在手机上生成并写入。**只有直写通道这一步有锁定卡片**：写完之后是否锁定提示音文件，默认关。

   ![直写通道应用静音，带锁定卡片](docs/screenshots/wizard-silence-step-direct.webp)

   写完的结果行告诉你已静音，备份行确认原件已经备份，底部提示去最后一步打个测试电话。

   ![静音完成](docs/screenshots/wizard-silence-applied.webp)

5. **完成（第 5/5 步）**：打个约十秒的测试电话，听开头。「此通话将被录音」没了就成功；「嘟…嘟…嘟…」和「叮」按设计还在。**检查**是可选的，不挡着点完成。

   ![完成并检查](docs/screenshots/wizard-done-checked.webp)

回到首页，状态卡显示「Silenced」，主按钮变成「Reapply silence」：

![检查后的首页](docs/screenshots/home-confirmed.webp)

### 通道 B：配对（7 步）

第 1、2 步和直写一样（欢迎、选时长）。第 3 步检测后如果选 **Paired channel**，Wi-Fi / 隧道和配对两步会回到流程里，共 7 步。

1. **检测时选配对通道**：

   ![选择配对通道](docs/screenshots/wizard-detect-paired.webp)

2. **连接设备（第 4/7 步，仅配对）**：两行都必须显示 Connected 才能点「继续」：Wi-Fi 和 LocalDevVPN 回环隧道。打开 **LocalDevVPN** 点 Connect 再回来；配对设置里的 **Check connection** 显示「连接正常」才算这条通道就绪。缺哪一项就在状态卡下面点名。**从这一步起，直到你不再用配对通道，隧道都要连着**；中途断开，首页和向导会点名缺什么，并把检查、恢复、静音三个按钮压暗，不会让你白白等超时。直写通道根本不出现这一步，也不需要这两样。

   ![连接设备](docs/screenshots/wizard-environment.webp)

3. **配对这台 iPhone（第 5/7 步）**：有配对文件（自己导入的，或在本机生成的）就会显示出来并解锁「继续」，然后进入配对设置。

   ![找到配对文件](docs/screenshots/wizard-pairing-found.webp)

   配对设置里能看到连接状态（Wi-Fi、隧道）、配对文件、iOS 27+ 的本机配对入口，还有 **Check connection**，它经配对通道真的读一次。Wi-Fi 或隧道没连时立刻给提示，不用等超时。

   ![配对设置](docs/screenshots/pairing-setup.webp)

   本机配对时，**六个圆点要的是你的解锁密码**，不是配对码：在配对设置点 Start pairing，按钮变成「Waiting for pairing…」，然后到 设置 › 隐私与安全性 › 开发者模式 › 与 ToneZero 配对，先输锁屏密码。

   ![开发者模式里的配对入口](docs/screenshots/developer-mode.webp)

   ![六个圆点是解锁密码](docs/screenshots/passcode-entry.webp)

   连上后，**6 位配对码出现在 ToneZero 的通知里**，不是设置页，别盯着设置页等。

   ![配对码出现在通知里](docs/screenshots/pairing-code.webp)

   iOS 27 以下没有这个入口，要在电脑上用 [iloader](https://github.com/nab138/iloader) 或 [idevice_pair](https://github.com/jkcoxson/idevice_pair) 做配对文件再导入。

   ![确认配对](docs/screenshots/pair-confirm.webp)

4. **应用静音（第 6/7 步）**：先备份原件，再按选定时长写成这台设备的规格。配对通道的读取要经过隧道，真机上完整一次约 21 秒，保持 App 开着。

   ![配对通道应用静音](docs/screenshots/wizard-silence-step.webp)

5. **完成（第 7/7 步）**：打个测试电话确认。配对通道不提供锁定。

   ![配对通道完成](docs/screenshots/wizard-done.webp)

## 日常使用

**外观**：App 始终深色，深蓝底、细边框面板、圆润字体，图标取 azure 到 cyan 的强调色，配对通道用靛蓝、警告用琥珀。系统弹窗、选择器、提醒也跟着变深。首页从上到下是字标、当前通道胶囊与 **Settings** 按钮、状态台、锁定块、锁屏静音行、两个主按钮、**Change log** 行、**Good to know** 卡片。

**动效**：都很轻。字标后面一层柔光，约每五秒三道青色涟漪掠过字标，信标点起一圈扩散。按钮除了按下缩放基本不动。只有两处短动画在操作**真正成功**时才播：写入静音时状态表盘荡出两道涟漪、升起一小簇青白萤火；锁定时琥珀萤火被吸进锁形图标，解锁时青色萤火向外散。开了系统「减弱动态效果」就全部停掉、跳过动画，但提示条仍会告诉你结果。设置 › 系统兼容性里有 **Motion effects** 一栏，让静态界面不至于被误认成手机太旧。

**状态行**有五种：

| 显示 | 意思 |
|---|---|
| Silenced · confirmed | 写好了，检查也测到静音 |
| Silenced · not confirmed | 写好了，之后没检查过 |
| Silenced · not confirmed after restart | 同上，但之后重启过，这是告知声回来的常见原因 |
| Silence lost | 检查又测到声音，点主按钮重写 |
| Original tones | 从没静音过，或已经还原 |

状态行是**记录**，不是实时读数。

**锁屏静音行（快速模式）**：快捷指令的静音动作和 Siri 的静音短语，只写上次解锁运行时给这台设备缓存好的字节，一次写入、什么都不读，锁屏下约四秒完成。首页和设置 › 快速模式显示同一行：绿色表示现在能用（带缓存时间和文件数），琥珀色给出原因（没缓存、系统更新过、语言改过、生成器换了、缓存损坏或缺文件、没有可用备份）。这些情况多数只要解锁后跑一次**静音**就能重建；改静音时长是唯一自动恢复的情况，缓存会在本机重建，不用读设备、不用隧道。重启不会让缓存失效，系统更新或改语言会。

**检查 / 还原 / 变更记录**：检查读回文件、解码成波形测峰值，≤ −60 dBFS 算静音，所以不算字节比对，别的工具写的静音也通过；它报最大峰值，或列出还有声音的文件和分贝值。「无法检查」只是这次没读到东西，静音可能没问题。还原把备份的原件写回，并把文件解锁；没备份时会告诉你原件已经在位，改一次系统语言也能让 iOS 重建。锁屏运行或复用缓存的运行只写不读，所以只报「written」，要状态变成 confirmed 得点**检查**或做一次解锁的完整静音。变更记录只列 ToneZero 看到的事，没记录不等于没发生。

**锁定**（只有直写通道支持，默认关）：给文件加不可变标记，iOS 就还原不了原件，重启也一样。首页和设置每次都从文件读回真实锁定状态。写入时会先解锁、写入、验波形、再按原样锁回去；还原会解锁并保持解锁。**卸载前先解锁**：锁住的提示音会一直静音，iOS 也重建不了，重装并解锁才会恢复。

**文件位置**：

| 内容 | 位置 | 文件 App 可见？ |
|---|---|---|
| 原件备份 | `Documents/ToneZeroBackups` | 是：我的 iPhone › ToneZero › ToneZeroBackups |
| 配对文件、状态日志 | `Application Support/ToneZero` | 否，App 私有 |
| 记住的通道 | `Application Support/AccessRoute.json` | 否，App 私有 |
| 快速模式缓存 | `Application Support/ToneZeroSilenceCache` | 否，App 私有 |

备份故意放在文件 App 可见的地方：里面只是系统提示音的副本，这份可见性还顺带给直写通道提供了一个 carrier。卸载会删掉全部内容，想留先导出 ZIP。

**设置页**按数据类别分组：通道、静音时长、锁定、原件、快速模式、日志、系统兼容性、关于。顶部「当前通道」本身是个下拉框，可在两条通道间切换（切换会先确认再做只读探测，失败则留在原通道并说明原因）；下面三张卡片选静音时长，向导里改了这里会同步变。「自动检测通道」会重新打开向导。设置里还能导出备份 ZIP、看运行日志、查系统兼容性。

![设置：通道与静音时长](docs/screenshots/settings-top.webp)

## 快捷指令

重启或系统更新可能把告知声放回来。与其每次手点，不如让快捷指令或 Siri 定时、或在插上充电器时帮你做。

先说一句：这里没有「一键导入」链接。Apple 从 iOS 15 就去掉了「允许不受信任的快捷指令」，仓库里的 `.shortcut` 文件会直接报错，`shortcuts://import-workflow?url=` 也一样。唯一的一键方式是 iCloud 共享链接，而那得有人用自己的 Apple ID 去建。所以下面给的是**动作顺序**，照着拼比找链接快，也不用把 Apple ID 交给谁。

**直写通道**只要一条动作，没有隧道要拉起：

```
静音告知  →  ToneZero
```

**配对通道**要先拉起隧道、最后收掉，共六条：

```
1  Enable LocalDevVPN  →  LocalDevVPN
2  Wait                 →  5 秒
3  静音告知             →  ToneZero
4  Show Notification    →  正文用第 3 步的输出（可选）
5  Wait                 →  3 秒
6  Disable LocalDevVPN  →  LocalDevVPN
```

几个要点：

- 第 1 步必须用 LocalDevVPN 自己的 **Enable** 动作，不要用「打开 App」。Enable 在后台拉起隧道；「打开 App」会去起界面，锁屏时直接报 `The request to open … failed`。
- 第 2 步的 5 秒是冷启动余量，多数手机 2 秒不够。
- 静音动作上的 **Show When Run** 保持关（如果你的 iOS 有这个开关）。打开就变成前台动作，锁屏跑不了。
- 第 4 步可省，但建议留着：它显示第 3 步的结果，开头 `Success` 是写好了，`Failed` 后面跟原因。

**拼一条（配对通道）**：打开快捷指令点 + → 添加动作，搜 LocalDevVPN 选 Enable → 加 Wait 设 5 秒 → 搜 ToneZero 选「静音告知」（展开确认 Show When Run 关着）→ 加 Show Notification，清空正文后长按选「插入变量」取上一步输出 → 加 Wait 3 秒 → 加 Disable LocalDevVPN → 右上角命名保存。**直写通道只做第 3 条那一步**，想要通知就再加 Show Notification。

**挂到自动化**：快捷指令 › 自动化 › + → 选「特定时间」（比如每天 06:30）或「充电器」→ 选「立即运行」、关掉「运行前询问」（开着的话锁屏只会弹个提示等你点）→ 把上面的动作直接粘进自动化（推荐，只在一处改），或用「运行快捷指令」指向保存好的那条 → 想一个流程配两个触发，就在编辑时点两者之间的「或」加上第二个 → 完成。

**确认它跑了**：看第 4 步的通知（`Success` 是写好，`Failed` 跟原因：没缓存、隧道没连、没备份、系统拒绝写入。缓存写入约四秒，完整前台运行更久），或到 设置 › 运行日志 › 查看日志，每次运行以 `intent: silence` 开头，缓存写入记成 `applyCached` 和结果。

**几个会踩的坑**：

- 5 秒还失败（配对）：有些手机启动更慢，试 8 秒。别一直加等待，后台执行有自己的时限。
- 锁屏运行报 `The request to open … failed`：自动化里混进了**检查**或**还原**，或第 1 步用了「打开 App」，或 Show When Run 开着。只留能在后台跑的动作。
- 重启后第一次运行晚 1–5 分钟：iOS 把错过的触发延到设备下次活跃。把时间提前几分钟，或加第二个时间点；充电器触发不受影响。
- 改语言或更新 iOS 后锁屏运行失败：缓存失效了。解锁、打开 App 静音一次，之后又正常。
- 配对通道在蜂窝下锁屏运行失败：隧道要 Wi-Fi。加个 Wi-Fi 条件，或接受离开 Wi-Fi 就会失败。
- 充电器触发一直弹通知：它每次接电都跑。嫌烦就只在定时自动化里留第 4 步。

## Siri

三个动作也注册成了 Siri 短语，一句一个动作：

| 说（用设备语言） | 动作 | 行为 |
|---|---|---|
| "Is ToneZero active?" /「ToneZero 是否已静音」 | 检查告知声 | 读文件判断是否静音。要读，所以 App 会到前台。 |
| "Silence with ToneZero" /「ToneZero 立即静音」 | 静音告知声 | 一次写入缓存的字节，约四秒。后台运行，锁屏可用。 |
| "Restore with ToneZero" /「ToneZero 还原提示音」 | 还原告知声 | 写回备份的原件。要读，所以 App 会到前台。 |

静音短语的条件：

- **快速模式就绪**：首页锁屏行是琥珀色的话，短语会拒绝并让你打开 App、解锁静音一次。
- **直写通道**：没有别的条件。不要隧道、不要 Wi-Fi，这是锁屏下该用的那句。
- **配对通道**：隧道必须**已经连着**。一句短语只跑一个动作，没本事先拉起 LocalDevVPN。可以提前连好隧道；更稳的是把上一节那条快捷指令（Enable LocalDevVPN → 等待 → 静音告知 → …）加到 Siri：在快捷指令里打开它，点 ⋯ → 添加到 Siri，录一句顺口的话，这样配对通道锁屏也能跑。内置的「是否已静音」和「还原提示音」只要隧道和配对就绪，随时能用。

同样的三个动作在快捷指令动作库里叫 **Silence announcement**、**Check announcement**、**Restore announcement**。iOS 只对正常安装的 App（SideStore、AltStore、Feather）显示这些短语和动作；LiveContainer 里的客人 App 不会注册。

**设置 › 快捷指令与 Siri** 会按当前系统语言列出完整短语（含应用名）、快捷指令动作名，以及三种动作对应的 LiveContainer 链接（可复制）。LiveContainer 里只能靠链接转发：链接会打开 App、拿不到返回值，也不能在锁屏下运行。

## 常见问题（A&Q）

**系统要求是什么？** iPhone 或 iPad，iOS / iPadOS **18.1 或更新**。通话录音从 18.1 才有，之前没有告知声可静音。

**配对通道的版本限制？** 只有 27.2 beta 1（`24B5084k`）和 beta 2（`24B5089g`）在允许列表里，按 build 号放行。从 27.2 beta 3（`24B5099f`，含 27.2 `24B119`、27.2.1 `24B156` 及以后）Apple 关掉了 AirTraffic，配对通道不可用。**直写通道完全没有版本闸门**，18.1 起由本机检测决定。

**配对通道还要什么？** Wi-Fi、LocalDevVPN 回环隧道和配对文件。蜂窝网络不行，每次读写都走隧道，先连上。iOS 27 及以上可以在手机上直接配对（设置 › 隐私与安全性 › 开发者模式 › 与 ToneZero 配对）；更早的系统要在电脑上用 iloader 或 idevice_pair 做配对文件再导入。直写通道这些都不需要。

**直写通道为什么说「没有 carrier」？** hotd0g 借一个 FileProvider bookmark 拿访问凭证。ToneZero 先查自己的 Documents（备份文件夹让它出现在文件 App 里），再查 iCloud Drive，再看得到的其他 FileProvider 存储。报「没有 carrier」时，打开 iCloud Drive，或确认「我的 iPhone › ToneZero › ToneZeroBackups」出现在文件 App 里，再测一次。

**用什么证书、能不能用免费 Apple ID？** 能，什么签名工具都行。见[签名与 Bundle ID](#签名与-bundle-id)：从源安装不用设置；自己签 IPA 时，标识要保持 `com.tonezero.app`，检查的是这个标识，不是证书类型。免费 Apple ID 签名七天有效，SideStore / AltStore 会自动刷新。

**我的手机会走哪条通道？** 向导检测结果那条。它总是先试直写，能读到提示音就记住，你永远不会被要求配对、Wi-Fi 或隧道。只有直写检测失败、且这个 iOS 还允许时，才会落到配对通道，或你自己选它。之后可以在设置里测另一条。

**需要 Wi-Fi 或 LocalDevVPN 吗？** 直写通道不需要，它不碰网络。配对通道每次都要：Wi-Fi、隧道已连、配对文件。

**会影响通话录音吗？** 不会。静音件的容器、编码（尽量同格式）、采样率、声道都和原件匹配，录音并不依赖文件里是什么。默认每条保持自己原来的时长；两档短的实验时长会让录音更早开始。

**对方能听出来吗？** 那句「此通话将被录音」没了，所以没有语音告知。倒计时「嘟…嘟…嘟…」、开头「叮」和长通话里的周期音照旧能听见，所以录音不是全静。去掉告知既是功能也是法律风险，见上文的边界说明。

**怎么把原件弄回来？** 有备份就点「还原原始提示音」；没有的话改一次系统语言（设置 › 通用 › 语言与地区），iOS 会重建。文件锁着就先解锁，还原会帮你解锁。

**为什么重启后告知声又回来了？** iOS 开机重装默认提示音。再静音一次就好；缓存仍然有效，只是一次写入，缓存写入约四秒。

**更新 App 会丢东西吗？** 不会。备份、配对、缓存和记住的通道都在 3.x 各版本之间保留。2.x 的升级在首次启动时迁移一次。更新 iOS 或改语言会让缓存失效，需要解锁后跑一次。

**日志里有隐私吗？** 日志记录设备操作、耗时和错误码，导出时配对码会打码。默认日志只在内存里，App 退出就没了，除非打开「保存日志到磁盘」。什么都不上传，没有账号，也没有统计。

**锁定能撑过重装吗？** 能，这正是它的意义。不可变标记在文件上、不在 App 里，锁住的提示音在卸载和重启后仍保持静音，iOS 也重建不了。重装 ToneZero、从首页或设置解锁，再还原或重新静音。这也是锁定默认关、每次确认都提醒卸载前解锁的原因。

**换手机怎么办？** 在新手机上重新检测通道、重新配对，静音件是按新设备生成的。想要旧手机的副本，先导出 ZIP。

**LiveContainer 里能用吗？** 那是受限环境：Siri 短语、快捷指令动作、后台自动化都没有。直写通道由真机实测决定，不看签名标识：客人看到的是宿主的标识、会报 Bundle ID 不一致，但只要宿主自己的签名有效，连接和读取就能成功，通道照样可用（真机已验证）。所以先试直写通道，别被那条标识不一致的提示吓退。真跑不通时再考虑配对通道，配对、Wi-Fi、隧道也得在容器里。完整功能请用 SideStore、AltStore 或 Feather 正常安装。

**搞不定的其他情况？** 见下面这张表。

| 现象 | 怎么办 |
|---|---|
| 首页显示 Wi-Fi Required | 仅配对通道：连 Wi-Fi，隧道不走蜂窝。 |
| 首页显示 Loopback Tunnel Required，检查 / 恢复 / 静音被禁用 | 仅配对通道：打开 LocalDevVPN 点 Connect，再回来。光有 Wi-Fi 不够。 |
| 首页说回环隧道没响应 | 断开重连 LocalDevVPN，或重启手机。特殊网段到 设置 › 回环设置 改设备 IP。 |
| 向导卡在 Connect the device | Wi-Fi 和隧道两行都要 Connected；隧道开着就重连。直写通道没有这一步。 |
| 配对设置的 Check connection 说缺 Wi-Fi 或隧道 | 检查本身没问题：先连上再点一次。 |
| 配对页一直停在六个圆点或 Waiting for pairing… | 那要的是解锁密码。配对码随后出现在 ToneZero 通知里。仍不行就导入电脑上做的配对文件。 |
| 首页说配对通道不可用 | 从 27.2 beta 3 起 Apple 关了 AirTraffic，只影响配对通道；提示音不会被改动。点「重新检测通道」改用直写（无版本闸门）。想还原原件就改一次系统语言，或让可用的直写通道还原。 |
| 直写通道报签名不匹配 | XPC 连接失败，且签名后的标识不是 `com.tonezero.app`，常见于改写 Bundle ID 的工具。设成匹配 provisioning identifier（Signulous：Match provisioning identifier），重签重装。只要连接和读取都正常，单凭标识不一致不会拦住通道，所以 LiveContainer 里不该出现这条。 |
| 直写通道说没有 carrier | 打开 iCloud Drive，或确认「我的 iPhone › ToneZero › ToneZeroBackups」在文件 App 里可见（打开一次 App 就会建），再测。 |
| 直写通道说 Library refused 或服务不可用 / 卡住 | `siriactionsd` 拒绝读或没响应。重启、重开 App 再测；若这个 iOS 在配对窗口内（18.1 – 27.2 beta 2），可切到配对通道。 |
| 直写通道说必需原件缺失或读不了 | 改一次系统语言让 iOS 重建提示音，再测。 |
| 静音失败，说某个提示音读不了 | 静音要和原件规格一致，不会盲写。改一次系统语言再试。 |
| 静音成功但未确认 | 锁屏运行和复用缓存的运行只写不读。解锁后点**检查**确认。 |
| 锁屏行琥珀：not ready · tap Silence once | 还没有缓存。解锁打开 ToneZero 跑一次**静音**，顺带完成备份。 |
| 锁屏行说系统更新 / 语言改了 / 生成器换了 | 缓存早于这些变化，被拒绝。解锁跑一次**静音**重建。 |
| 锁屏行说损坏 / 缺失 / 读不了 | 缓存文件坏了或没了。解锁跑一次**静音**，或在 设置 › 快速模式 里清掉。 |
| 锁屏行说没有可用备份 | 快速模式没备份就不跑。一次解锁的**静音**会同时建立备份和缓存。 |
| 改了时长后锁屏快捷指令报 cache unavailable | 时长变化时锁屏副本会在本机重建，改时长本身已经不会让缓存失效。若仍显示未就绪，解锁跑一次**静音**。 |
| 配对通道锁屏静音失败 | Wi-Fi 和隧道都要连着。按上文六条动作的快捷指令做（Enable LocalDevVPN → 等待 → 静音）。 |
| 自动化晚了好几分钟 | 重启后的第一次会这样，iOS 把触发延到设备活跃时。时间提前几分钟，或加第二个时间点。 |
| 卸载前要做什么 | 文件锁着就从首页或设置解锁，再从 **Original Tone Backup** 导出 ZIP（含原件和配对文件）。卸载会删掉这些。 |

## 许可与致谢

ToneZero 以 GPL-3.0 发布，见 [LICENSE](LICENSE)。它最早是从 [AirBeep](https://github.com/LinkPass888/AirBeep)（GPL-3.0）改出来的，保留了 AirBeep 的配对、回环隧道和容器访问管线，把固定内置的静音件换成了按本机原件生成的静音件。ToneZero 是独立项目，不算 AirBeep 的一个版本，沿用原来的 `LICENSE`，按 GPL-3.0 分发。里面包含了经 [Facet](https://github.com/huami1314/Facet) 引入的 [hotd0g](https://github.com/lostfnm/hotd0g) 提示音访问 shim（两者都是 GPL-3.0，shim 的完整源码和许可声明随 App 提供）。`AirliftFFI` 原生核心基于 [AirCard-iOS](https://github.com/mak5er/AirCard-iOS)（MIT，声明见 [Vendor/AirCard/LICENSE](Vendor/AirCard/LICENSE)）。ToneZero 没有 fork 它，所有改动都放在 [scripts/airlift-read-file.patch](scripts/airlift-read-file.patch) 里，以增量补丁的形式存在，发版时由 CI 从固定的 commit 重新编译。本机动态生成同规格静音件的做法参考了 [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence)。AppIntents、`tonezero://` URL Scheme 和配对码通知的实现改编自 [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS)（MIT，完整声明见 [Vendor/AirliftSilence-iOS/LICENSE](Vendor/AirliftSilence-iOS/LICENSE)）。对 AirBeep、hotd0g、Facet、AirCard、AirliftSilence 和 ios-calltone-silence 贡献者的完整致谢，在[技术设计](TECHNICAL_DESIGN_zh-CN.md#许可与致谢)和 App 里的 **设置 › 关于与许可**。

想了解原理（为什么快速模式不回读、系统更新为什么要重建、两条通道怎么摸到文件、倒计时为什么去不掉）：见[技术设计](TECHNICAL_DESIGN_zh-CN.md)。日常使用不需要它。
