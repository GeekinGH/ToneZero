# ToneZero — sideload source introduction

## Source

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

- Source file on GitHub: <https://github.com/GeekinGH/ToneZero/blob/main/altstore-source.json>
- Repository: <https://github.com/GeekinGH/ToneZero>

## What it is

ToneZero silences the spoken notice iOS plays when an iPhone/iPad call recording starts and stops ("This call will be recorded"), so the other party no longer hears it. Silence is generated from this device's own recording tones, so call recording keeps working. The IPA is unsigned: your sideloading tool signs it with your own certificate.

## What 3.0 brings

- **Two write channels, tested once and remembered.** The *direct channel* reads and writes the tones on the phone: no pairing, no tunnel, no Wi-Fi, no iOS version gate. The *paired channel* keeps the pairing file + LocalDevVPN loopback tunnel route for iOS/iPadOS 18.1 – 27.2 beta 2, and asks for Wi-Fi and the tunnel to be connected before it runs. The wizard tests the direct channel first; Settings can switch channels later.
- **A setup wizard that follows the route.** 5 steps on the direct channel, 7 on the paired channel: welcome → silence length → test the direct channel → (paired only) Wi-Fi & tunnel → (paired only) pairing → apply silence → done.
- **Silence at the length you choose.** Each tone is rebuilt at its own original length by default; two experimental shorter lengths (about 0.04 s, or the bundled 0.01–0.02 s files) start the recording earlier. Changing the length takes effect without re-reading the phone.
- **New dark "deep sea" interface.** Status console with a tick-ring dial, lock block, a locked-screen readiness line, and a Change log; motion respects Reduce Motion.
- **Quick mode, Shortcuts and Siri.** The *Silence announcement* action and the phrase "Silence with ToneZero" / 「ToneZero 立即静音」 write cached bytes in one pass, about 4 seconds, screen locked. Three actions in the Shortcuts library and three Siri phrases come built in.
- **Optional locking, backup and waveform check.** Lock the tone files (direct channel only) so iOS cannot put the originals back; back up the originals and restore them in one tap; Check decodes the files and measures the peak.
- **Privacy by default.** No account, no analytics, nothing uploaded. Logs stay on the phone and pairing codes are redacted on export.

What it does **not** remove: the three "du… du… du…" countdown beeps, the short "dang" start tone and the periodic tone in a long call — those are played from the read-only system volume.

## Requirements

- iPhone or iPad on **iOS/iPadOS 18.1 or later**.
- **Paired channel:** only iOS/iPadOS 18.1 – 27.2 beta 2 (Apple closed AirTraffic in 27.2 beta 3), plus Wi-Fi, the LocalDevVPN loopback tunnel connected, and a pairing file (on-device pairing on iOS 27+; otherwise a pairing file from iloader or idevice_pair).
- **Direct channel:** no Wi-Fi, tunnel or pairing. Needs a FileProvider carrier: iCloud Drive, or the visible folder **On My iPhone › ToneZero › ToneZeroBackups**.
- **Certificate:** free Apple ID, paid developer or Ad-Hoc all work, **as long as the signed app keeps Bundle ID `com.tonezero.app`**. SideStore, AltStore and Feather sign with the IPA's own ID, so there is nothing to set. If you download the IPA and sign it yourself, set the tool's App ID / provisioning identifier to `com.tonezero.app` (a `TEAMID.com.tonezero.app` form is accepted; wildcards are not). Tools that rewrite the ID (Signulous writes `app.xxx.yyy` by default) must have *Match provisioning identifier* switched on, or the direct channel fails with a signature mismatch. The wizard's step-3 direct-channel test tells you immediately whether the signature is right.

## Install

**SideStore / AltStore**

1. Open **Sources** and tap **+**.
2. Paste the source URL above and confirm.
3. Find **ToneZero** in the list and tap **Get / Install**. Sign in with the Apple ID the tool is configured with.

**Feather**

1. Add the source URL in Feather's sources section (or import the `altstore-source.json` file directly).
2. Open ToneZero and install; Feather signs it with your certificate.

**LiveContainer**

1. Add the source URL in LiveContainer and install ToneZero into a container.
2. LiveContainer is a reduced environment: Siri phrases and Shortcuts actions are not visible to iOS there, and there is no background automation. The direct channel is decided by a real on-device probe, not by the signing identifier: the guest sees the host's identity and reports a bundle-id mismatch, but when the host's own signature is valid the connect and read succeed and the channel works (verified on device). Try the direct channel first. If it genuinely fails, use the paired channel, or open ToneZero through `tonezero://silence` / `tonezero://check` / `tonezero://restore` links. For the full feature set, install with SideStore, AltStore or Feather.

**Manual**

Download the latest `ToneZero-v*-unsigned.ipa` from [Releases](https://github.com/GeekinGH/ToneZero/releases) and sideload it with your own certificate.

After the first launch, follow the setup wizard: choose the silence length, test the direct channel, and — only if the paired channel is needed or chosen — connect Wi-Fi and the tunnel, then pair. Finish with **Apply silence**.

## Updates

- The source always lists the newest release (CI rewrites it after each release). Refresh the source, then tap **Update** in your signing tool.
- Backup, pairing file, status and the remembered channel are kept across 3.x updates; a 2.x install upgrading to 3.0 is migrated once on first launch.
- Reinstalling clears the remembered channel and pairing file; the first run tests the channel again.
- A system update or a language change invalidates the locked-screen (quick mode) cache. Unlock the phone, open ToneZero and silence once to rebuild it.

## Reminders

- **Unsigned build.** Not on the App Store and not notarised; your tool re-signs it. A free Apple ID signature lasts 7 days — SideStore and AltStore refresh it for you.
- **Keep Bundle ID `com.tonezero.app`.** Re-signing with a different identifier installs a second app; the backup, pairing and channel do not move across.
- **Locking:** unlocked before uninstalling. A locked tone stays silent through uninstalls and restarts and iOS cannot rebuild it.
- **Legal:** once the tones are silenced the other party no longer hears that the call is being recorded. Many places require that notice. Use ToneZero only where it is legal and you have the necessary consent.

## Links

- [README](../README.md) · [README（简体中文）](../README_zh-CN.md)
- [Releases](https://github.com/GeekinGH/ToneZero/releases)
- [Technical design](../TECHNICAL_DESIGN.md) · [技术设计（简体中文）](../TECHNICAL_DESIGN_zh-CN.md)
- [License (GPL-3.0)](../LICENSE)

---

# ToneZero 侧载源介绍

## 源地址

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

- GitHub 上的源文件：<https://github.com/GeekinGH/ToneZero/blob/main/altstore-source.json>
- 仓库：<https://github.com/GeekinGH/ToneZero>

## 一句话

ToneZero 把 iPhone/iPad 通话录音开始与结束时 iOS 播放的人声告知「此通话将被录音」换成静音，对方就听不到这句告知了。静音按这台设备自己的原件生成，所以通话录音不受影响。IPA 未签名，由你的侧载工具用你自己的证书签名。

## 3.0 有什么

- **两条写入通道，实测一次并记住。** *直写通道* 直接在手机上读写提示音：不需要配对、隧道或 Wi-Fi，也不按 iOS 版本号拦截。*配对通道* 保留配对文件 + LocalDevVPN 回环隧道的方式，只支持 iOS/iPadOS 18.1 – 27.2 beta 2，且要求先连好 Wi-Fi 和隧道。向导先测直写通道；之后可在设置里切换通道。
- **按路线推进的向导。** 直写通道 5 步，配对通道 7 步：欢迎 → 静音时长 → 检测直写通道 →（仅配对）Wi-Fi 与隧道 →（仅配对）配对 → 应用静音 → 完成。
- **静音时长可选。** 默认每条按自己的原件等长重建；另有两档实验性的更短时长（约 0.04 秒，或随 App 附带的 0.01–0.02 秒文件），让录音更早开始。改档位不需要重新读取手机。
- **全新的深海视觉。** 带刻度环的状态控制台、锁定块、锁屏静音就绪行和变更记录；动效遵循「减弱动态效果」。
- **快速模式、快捷指令与 Siri。** *静音提示音* 动作和「ToneZero 立即静音」/ "Silence with ToneZero" 短语一遍写入缓存字节，约 4 秒，锁屏可用。动作库内置三个动作，另有内建三句 Siri 短语。
- **可选锁定、备份与波形检查。** 可锁定提示音文件（仅直写通道），让 iOS 无法把原件装回去；可备份原件并一键恢复；检查会把文件解码成波形并测峰值。
- **默认就在意隐私。** 没有账号，没有统计，不上传任何数据。日志只留在手机上，导出时配对码会打码。

ToneZero **不会**去除的声音：开头三声「嘟。。嘟。。嘟。。」计时音、一声「當」开始音，以及长通话中途的周期性计时音——它们由只读系统分区播放。

## 设备与证书要求

- iPhone 或 iPad，**iOS/iPadOS 18.1 及以上**。
- **配对通道：** 只支持 iOS/iPadOS 18.1 – 27.2 beta 2（Apple 在 27.2 beta 3 关闭了 AirTraffic），并且需要 Wi-Fi、已连接的 LocalDevVPN 回环隧道和一份配对文件（iOS 27 及以上可机上配对；否则用 iloader 或 idevice_pair 生成配对文件）。
- **直写通道：** 不需要 Wi-Fi、隧道或配对。需要一个 FileProvider 载体：iCloud Drive，或「文件」里看得见的 **我的 iPhone › ToneZero › ToneZeroBackups**。
- **证书：** 免费 Apple ID、付费开发者证书、Ad-Hoc 描述文件都可用，**前提是签名后的 App 保持 Bundle ID `com.tonezero.app`**。SideStore、AltStore、Feather 按 IPA 自带的 ID 签名，不用设置；下载 IPA 自己签时，把工具的 App ID / provisioning identifier 设成 `com.tonezero.app`（`团队ID.com.tonezero.app` 这种形式也算匹配，通配符不行）。会改写 Bundle ID 的工具（Signulous 默认写成 `app.xxx.yyy`）必须打开 *Match provisioning identifier*，否则直写通道会报签名不匹配。向导第 3 步的直写检测会当场告诉你签名对不对。

## 安装步骤

**SideStore / AltStore**

1. 打开 **Sources（源）**，点 **+**。
2. 粘贴上面的源地址并确认。
3. 在列表里找到 **ToneZero**，点 **Get / Install**。用工具里已登录的 Apple ID 签名。

**Feather**

1. 在 Feather 的源（Sources）里添加这个源地址，或直接导入 `altstore-source.json` 文件。
2. 打开 ToneZero 并安装，Feather 会用你的证书签名。

**LiveContainer**

1. 在 LiveContainer 里添加源地址，把 ToneZero 装进容器。
2. LiveContainer 是缩水的环境：Siri 短语和快捷指令动作在那里不会向 iOS 注册，也没有后台自动化。直写通道由真机实测决定，不看签名标识：客人看到的是宿主的身份、会报 Bundle ID 不一致，但只要宿主自己的签名有效，连接和读取就能成功，通道照样可用（真机已验证）。先试直写通道；真跑不通再走配对通道，或用 `tonezero://silence` / `tonezero://check` / `tonezero://restore` 链接打开 ToneZero。要完整功能，请用 SideStore、AltStore 或 Feather 安装。

**手动安装**

从 [Releases](https://github.com/GeekinGH/ToneZero/releases) 下载最新的 `ToneZero-v*-unsigned.ipa`，用自有证书侧载。

首次启动后按向导走：选择静音时长、检测直写通道；只有在需要或选择配对通道时，才连 Wi-Fi 与隧道、再配对。最后一步点**应用静音**。

## 更新方式

- 源里始终是最新版本（每次发版后由 CI 自动重写）。刷新源，然后在签名工具里点 **Update**。
- 备份、配对文件、状态和记住的通道在 3.x 的各次更新之间都会保留；2.x 升到 3.0 会在首次启动时迁移一次。
- 卸载重装会清掉记住的通道和配对文件，首次运行会重新检测通道。
- 升级系统或切换语言会让锁屏（快速模式）缓存失效。解锁手机、打开 ToneZero 静音一次即可重建。

## 提醒

- **未签名安装包。** 没有上架 App Store，也没有公证，需要你的工具重新签名。免费 Apple ID 的签名 7 天有效——SideStore 和 AltStore 会自动续签。
- **保持 Bundle ID `com.tonezero.app`。** 用不同标识重签会装成第二个 App，备份、配对和通道不会跟着过去。
- **锁定：** 卸载前先解锁。锁定的提示音在卸载和重启后仍保持静音，iOS 也无法重建。
- **法律提示：** 静音之后，对方不再听到「通话正在录音」的人声告知，而很多地方要求必须告知。请只在你所在地区法律允许、并已取得必要同意的前提下使用。

## 相关链接

- [README（英文）](../README.md) · [README（简体中文）](../README_zh-CN.md)
- [Releases](https://github.com/GeekinGH/ToneZero/releases)
- [Technical design](../TECHNICAL_DESIGN.md) · [技术设计（简体中文）](../TECHNICAL_DESIGN_zh-CN.md)
- [许可证（GPL-3.0）](../LICENSE)
