# ToneZero (formerly ToneFit)

|   |   |
| - | - |



> English | [简体中文](README_zh-CN.md)

ToneZero silences the spoken notice played at the start and end of iPhone/iPad call recordings — "This call will be recorded" on English devices, 「此通话将被录音」 on Chinese ones — so neither side of the call hears it. Tap once in the app, or let Shortcuts or Siri do it: with the screen locked, while charging, on a schedule, or by voice. Rather than shipping one fixed silent file, ToneZero reads this device's own recording tones and generates silence that matches them, at each tone's own original length by default. iOS puts the spoken notice back after a system update or language change; one more run silences it again. Three sounds stay audible by design: the "du… du… du…" countdown beeps at the start, the short "dang" that opens the recording, and the periodic tone during a long call.

> **Status** — 3.0. The unsigned IPA is on [Releases](https://github.com/GeekinGH/ToneZero/releases); add the [source](#install) to SideStore, AltStore or Feather to get updates. Pairing, silence and a working call recording have all been confirmed together on a device.

## Contents

- [What ToneZero does](#what-tonezero-does) · [Requirements](#requirements) · [Install](#install)
- [First run: five minutes](#first-run-five-minutes) · [Everyday use](#everyday-use)
- [Letting it silence by itself](#letting-it-silence-by-itself) · [Saying it to Siri](#saying-it-to-siri) · [Inside LiveContainer](#inside-livecontainer)
- [When something goes wrong](#when-something-goes-wrong) · [Common questions](#common-questions) · [Limits](#limits)
- [Want the reasoning?](#want-the-reasoning) · [License and attribution](#license-and-attribution)

## What ToneZero does

Three files hold the recording tones, and they are not the same kind of audio: an AAC `.m4a` and two `.caf` files that may be Opus or PCM depending on the device and language. A silent file has to match the original's container, codec, sample rate and channels, or iOS can stop producing the recording. ToneZero therefore reads the originals first and builds the silent copy on the phone; it only falls back to the app's bundled files when a slot is optional and absent.

What ToneZero **cannot** change:

- The three "du… du… du…" countdown beeps and the short "dang" that starts the recording.
- The periodic tone that plays during a long call.

All of these are played by iOS from its read-only system volume, outside the files ToneZero can reach. Keep a single recording to roughly four minutes or less to avoid the periodic tone.

Features:

- **Silence generated for this device.** Three lengths, chosen with single-choice cards rather than a slider. **Original length** is the default: every tone is rebuilt at exactly its own original length — packet-aligned, with the encoder's priming compensated — so three tones of different lengths stay three different lengths. **Generated minimum** writes about 0.04 s (two packets; the generator's floor) and **Bundled minimum** writes the fixed files shipped in the app (m4a 0.01 s, each caf 0.02 s). iOS starts recording only after the notice finishes, so the shorter choices start the recording sooner; they are marked experimental because only original length has been confirmed on other devices.
- **Two write channels, chosen by one real test.** The **direct channel** (hotd0g through `siriactionsd`) reads and writes the tones directly: no pairing, no tunnel, no Wi-Fi, and **no iOS version gate** — the test on the phone decides. The **paired channel** (Airlift over the LocalDevVPN loopback tunnel) needs Wi-Fi, a pairing file and the tunnel, and only works on iOS/iPadOS 18.1 – 27.2 beta 2. The wizard tests the direct channel once with a read-only probe and remembers the route; later runs go straight down that route without testing again.
- **A wizard that follows the route.** Welcome → silence length → test the direct channel → *[paired only]* connect the device → *[paired only]* pairing → apply silence → done. That is five steps on the direct channel and seven on the paired channel. When the direct channel works and the paired channel's iOS window is still open, the test step also lets you choose the paired channel to set up instead.
- **The paired channel checks its transport first.** On the paired channel, Wi-Fi and the LocalDevVPN tunnel must be connected before anything is attempted. Home says which one is missing and does not start Check, Restore or Silence until it is there; the wizard will not continue past the Connect the device step until both rows read Connected; Pairing setup's Check connection answers immediately when either is missing.
- **Locking, on the direct channel only.** After silence is written, the tone files can be locked so iOS cannot put the originals back. It is off by default and switched on by you. The paired channel does not support locking.
- **Originals always have a way back.** Originals are copied to a backup before the first write; restoring is one tap. Without a backup, changing the system language once makes iOS rebuild the originals.
- **Checked by waveform.** Check decodes the files and measures the peak, so silence written by another tool counts too.
- **Quick mode for locked screens.** The Shortcut action and the silence phrase write the bytes cached by an earlier unlocked run in one pass, without reading the originals: about four seconds with the screen locked. Home has a line that says whether it will work right now, with the cache time and file count, or why not.
- **Siri, Shortcuts and a URL scheme.** Three actions in the Shortcuts library, three built-in Siri phrases, and `tonezero://silence`, `tonezero://check`, `tonezero://restore`.
- **The log lives on the phone.** View, copy, export or clear the runtime log in the app; pairing codes are redacted on export. Nothing is collected or uploaded, there is no account and no analytics.
- **Legal and licence notices inside the app.** The disclaimer, GPL-3.0 attribution, repository and source URL ship with the app, so a forwarded IPA keeps them.

## Requirements

- **An iPhone or iPad on iOS/iPadOS 18.1 or later.** Native call recording starts at 18.1; there are no recording tones before that.
- **The paired channel only works on 18.1 – 27.2 beta 2.** 27.2 beta 1 (`24B5084k`) and beta 2 (`24B5089g`) are allowed by build number; from 27.2 beta 3 (`24B5099f`) onward — including 27.2 (`24B119`), 27.2.1 (`24B156`) and later — Apple has closed AirTraffic and the paired channel is unavailable. **The direct channel is never gated by a version number**: whether it works is decided by the test on the phone, on any iOS from 18.1 up.
- **For the paired channel: Wi-Fi, the LocalDevVPN loopback tunnel and a pairing file.** Cellular does not work; every read and write goes through LocalDevVPN's loopback tunnel, so the tunnel has to be connected first. On iOS 27+ you can pair on the phone itself (Settings › Privacy & Security › Developer Mode › Pair with ToneZero); earlier versions need a pairing file made on a computer with [iloader](https://github.com/nab138/iloader) or [idevice\_pair](https://github.com/jkcoxson/idevice_pair) and imported in Pairing setup. The direct channel needs none of this.
- **For the direct channel: a carrier.** hotd0g borrows a FileProvider bookmark to obtain its access blob. ToneZero looks in its own Documents folder (the backup folder makes it visible in Files), then iCloud Drive, then other FileProvider storage it can see. If the direct channel reports **no carrier**, open iCloud Drive, or make sure **On My iPhone › ToneZero › ToneZeroBackups** is visible in Files, then test again.
- **A sideloading tool and a certificate that keeps the Bundle ID.** SideStore, AltStore or Feather (any tool that signs an unsigned IPA). The app's Bundle ID is `com.tonezero.app`. A free Apple ID, a paid developer certificate and an Ad-Hoc profile all work, **as long as the signed app's application identifier matches `com.tonezero.app`** — not a wildcard and not a rewritten ID. Tools that rewrite the ID by default (Signulous writes `app.xxx.yyy`) must have **Match provisioning identifier** switched on; otherwise the direct channel fails with a signature mismatch before it touches any file. ToneZero requests no Siri entitlement, uses no App Group and needs no iCloud container. A free Apple ID signature lasts seven days; SideStore and AltStore refresh it for you.

## Install

### Option A: add the source (recommended)

Add this URL to the source list in SideStore, AltStore, Feather or LiveContainer:

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

ToneZero then appears in your signing tool and new releases show up there. The source file is rewritten by CI after every release. A shareable introduction to the source is in [docs/source-intro.md](docs/source-intro.md).

### Option B: download the IPA

Download the latest `ToneZero-v*-unsigned.ipa` from [Releases](https://github.com/GeekinGH/ToneZero/releases) and sideload it with your own certificate.

The IPA is **unsigned and not on the App Store**; your signing tool re-signs it. The first launch opens a setup wizard (five steps on the direct channel, seven when the paired channel is needed or chosen); every step can be skipped and resumed later from Home. The direct-channel test is read-only: it reads the tones and never writes anything. The Wi-Fi/tunnel step, the pairing step and the lock choice are described in [The wizard, illustrated](#the-wizard-illustrated).

> For the extra limits inside a container, see [Inside LiveContainer](#inside-livecontainer).


### Signing and the Bundle ID

- **Keep `com.tonezero.app`.** The direct channel checks the signed app's application identifier against the Bundle ID, and refuses a wildcard or a mismatched one before reading any carrier or file. Signulous users: switch on **Match provisioning identifier**.
- **Re-signing with a different ID installs a second app.** Back up and export first; routing, pairing and backups live in the old app's container and do not move across.
- **Nothing is stored outside the app's container** except what you export: there is no App Group, no iCloud container and no keychain sharing with other apps.

### Upgrading from 2.x

Install 3.0 over 2.x with the same Bundle ID; it is an update, not a new app.

- **Backup, pairing file and status are kept.** On first launch 3.0 moves the pairing file and the status journal from `Documents` into the app's private `Application Support/ToneZero` folder, once. The original-tone backup stays where it is, in `Documents/ToneZeroBackups`, still visible in Files.
- **The cache is reused** where it still matches this device, so quick mode carries on.
- **The wizard offers an upgrade path.** If it finds data from 2.x it says so on the welcome step, and a pairing file that is already present can be adopted without pairing again: only the direct test, the Wi-Fi/tunnel check and applying silence are left to do.
- **The channel is remembered across updates in 3.x**, so an update does not ask you to pick a channel again. Reinstalling clears it, and the first run tests the channel again.
- **A system update or a language change still invalidates the quick-mode cache**, and needs one unlocked run.

### Upgrading from ToneFit

ToneFit (`com.tonefit.app`) is a different app from ToneZero (`com.tonezero.app`); its backup, pairing and status do not carry over:

1. In ToneFit, export a ZIP from **Settings › Pairing & Files › Backup Files** — originals and pairing file.
2. Install ToneZero and import that pairing file in Pairing setup (or pair again).
3. Change the system language once so iOS rebuilds the tones, then tap **Back Up Original Tones**.
4. Silence → check → make a test call, then delete ToneFit.

## First run: five minutes

Three things to know before you start:

- **Only the spoken start/end notice is silenced.** "This call will be recorded" (or its local-language equivalent) disappears for both sides. The three "du… du… du…" countdown beeps, the short "dang" and the recurring tone in a long call come from the read-only system volume and stay. Keep each recording under about four minutes to avoid the recurring tone.
- **The other party no longer hears that the call is being recorded.** In some places the law requires that notice, and removing it may be illegal. Use this only where it is allowed and you have the necessary consent.
- **Uninstalling or reinstalling deletes the backup and the pairing.** Export a ZIP first if you want to keep them.

The flow:

1. **Open ToneZero** and follow the wizard: silence length → test the direct channel → *(only if the paired channel is needed or chosen)* Wi-Fi and tunnel check → pairing → apply silence → done. The direct channel skips the Wi-Fi, tunnel and pairing steps completely.
2. **Pair** only on the paired channel — the step most people get stuck on; see [below](#pairing-those-six-dots-want-your-unlock-passcode).
3. **Apply silence** on the wizard's silence step. It backs up the originals first, then generates and writes the silence at the chosen length. On the direct channel the step also asks whether to lock the tone files after writing. A full run on the paired channel measured about 21 seconds, because the read goes through the tunnel; on the direct channel the files are read and written in place. Keep ToneZero open until it finishes.
4. **Make a test call**: record about ten seconds and listen at the start. If "This call will be recorded" is gone, the notice is silenced; the "du… du… du…" beeps and the "dang" remain by design. This is the only way to confirm what you will hear.
5. Back in the app the status card should read **Silenced**. Tap **Check** if you want it confirmed.

### The wizard, illustrated

The screenshots below come from a Chinese-language device (iOS 27.0.1); the English labels are the ones in the app's English interface. A paired-channel run has seven steps; a direct-channel run has five. Both are shown.

**Step 1: Welcome.** What the app does, the legal notice, that the originals can always be brought back (from a backup or by changing the system language), and what stays audible.

![Welcome step](docs/screenshots/wizard-welcome.webp)

**Step 2: Choose the silence length.** Original length (default), Generated minimum (about 0.04 s) or Bundled minimum (0.01–0.02 s). The choice is shared with Settings › Silence customisation.

![Silence length step](docs/screenshots/wizard-length.webp)

**Step 3: Test the direct channel.** ToneZero reads the originals once and never writes here. On this device the direct channel works, and because the paired channel's iOS window is still open, the step offers both routes. With **Direct channel** selected, the Wi-Fi and pairing steps drop out of the plan — 5 steps in total.

![Direct channel works, both routes offered](docs/screenshots/wizard-detect-result.webp)

With **Paired channel** selected instead, the Wi-Fi/tunnel step and — if there is no pairing file yet — the pairing step are added back: 7 steps.

![Paired channel selected](docs/screenshots/wizard-detect-paired.webp)

**Step 4 of 7 (paired channel only): Connect the device.** Both rows must read Connected before Continue is available: Wi-Fi, and the LocalDevVPN loopback tunnel. The direct channel never shows this step and needs neither.

![Connect the device](docs/screenshots/wizard-environment.webp)

**Step 5 of 7 (paired channel only): Pair this iPhone.** Once a pairing file exists — imported, or created on this iPhone — the step shows it and unlocks Continue. The next screen is Pairing setup.

![Pairing file found](docs/screenshots/wizard-pairing-found.webp)

**Pairing setup.** Connection status (Wi-Fi, tunnel), the pairing file, the option to pair on the device on iOS 27+, and **Check connection**, which tests a read through the paired channel. If Wi-Fi or the tunnel is missing, Check connection says so at once instead of waiting.

![Pairing setup sheet](docs/screenshots/pairing-setup.webp)

**Apply silence (paired channel, Step 6 of 7).** ToneZero backs up the originals, then generates the silence to this device's spec at the chosen length and writes it. Continue stays disabled until the write succeeds.

![Apply silence, paired channel](docs/screenshots/wizard-silence-step.webp)

**Apply silence (direct channel, Step 4 of 5).** Only this route shows the lock card: **Lock tone files** after the write, off unless you turn it on. *This capture has slightly older spacing than the released layout; the text and behaviour are current.*

![Apply silence, direct channel, with the lock card](docs/screenshots/wizard-silence-step-direct.webp)

**After the write.** "Recording tone silenced", the device state shown as already silenced, and the lock choice still there. The closing hint points to the test call on the last step.

![Silence applied, direct channel](docs/screenshots/wizard-silence-applied.webp)

**Done (direct channel, Step 5 of 5).** Make a short test call. **Check** is optional and never blocks Finish; here it confirmed the tones are silent and reported the loudest peak as −∞ dB.

![Done, checked](docs/screenshots/wizard-done-checked.webp)

The repository also holds the system screens for on-device pairing (`developer-mode.webp`, `pair-confirm.webp`, `passcode-entry.webp`, `pairing-code.webp`) and the remaining captures (`wizard-detect.webp`, `wizard-pairing-step.webp`, `pairing-setup-notice.webp`, `wizard-silence-wifi-prompt.webp`, `wizard-silence-applied-paired.webp`, `wizard-done.webp`, `home-original.webp`, `settings-full.webp`), all in `docs/screenshots/`.

### Pairing: those six dots want your unlock passcode

Only needed on the **paired channel**.

1. In Pairing setup tap **Start pairing**; the button changes to "Waiting for pairing…".
2. Open **Settings › Privacy & Security › Developer Mode › Pair with ToneZero**.
3. That screen asks for your **unlock passcode** first — the six dots are the lock-screen code, not a pairing code.
4. Only then does the device connect, and **the 6-digit pairing code appears inside ToneZero** (in a notification), not in Settings. Type it into the pairing sheet.

> Do not wait for a pairing code on the Settings screen; it never appears there. On iOS versions below 27 there is no such screen: make a pairing file on a computer with iloader or idevice_pair and import it with **Import pairing file**.

After pairing, connect **LocalDevVPN** (tap **Open LocalDevVPN**, then Connect), return to ToneZero, and tap **Check connection**. When it reports "Connection works" the paired channel is ready. The tunnel must stay connected whenever the paired channel is used; Home and the wizard will not start an operation without it.

### Why a backup is worth having

The backup is optional for silence and restore, but **quick mode (locked-screen silence) needs one**: that path never reads back, so if a write ever went wrong the backup is the only way home. Quick mode also needs one earlier full run, which takes the backup as it goes.

Tap **Back Up Original Tones** once; the button then becomes **Restore original tone**.


## Everyday use

**Look.** The app is always dark, in both system appearances: a deep navy canvas with hairline-bordered panels, rounded type, an azure-to-cyan signal accent drawn from the icon, indigo for the paired route and amber for cautions. System sheets, pickers and alerts are dark too. Home runs from top to bottom: the TONEZERO wordmark, a row with the current-channel pill and the **Settings** chip, the status console, the lock block, the locked-screen line, the two action buttons, the **Change log** row and the **Good to know** card.

**Motion.** Quiet, but visible. The wordmark has a soft signal bloom behind the letters, three cyan-edged ripples that cross the whole word about every five seconds, and a beacon dot whose ring expands. Buttons stay still (static outline, press scale only); the top glow of the background brightens and dims slowly. Two one-shot scenes mark real success: writing silence sends two ripples out of the status dial with a small shoal of cyan-white fireflies rising, and locking gathers amber fireflies into the lock glyph while unlocking releases cyan ones outward. With **Reduce Motion** switched on, all of this stays still and the scenes are skipped; the toast still confirms the action. Settings › System compatibility has a **Motion effects** row ("Full motion" / "Reduced by system") so a still interface is never mistaken for old hardware.

| Where | What it tells you |
|---|---|
| **Status console** | A status eyebrow (e.g. Confirmed, Original, Recheck due), the large result line, the detail with time, and the small **Check** chip. The tick-ring dial repeats the state as a glyph. |
| **Lock block** | Under the console's divider: **Tone files locked / Tone files not locked** on the direct channel, with a **Lock now / Unlock** chip and the icon-tile scene; on the paired channel it says **Locking not available on the paired channel**. A warning icon always reminds you: unlock before uninstalling ToneZero — a locked tone stays silent and iOS cannot rebuild it. |
| **Locked-screen line** | One line: whether a locked-screen run can work right now — cache time and file count, or the reason it cannot. |
| **Main button** | "Silence recording tone", then "Reapply silence" once it has been applied. While working, a progress layer covers the buttons for at least half a second, so a fast direct write never just flashes. |
| **Second button** | "Back Up Original Tones" with no backup, "Restore original tone" once there is one. Restoring asks for confirmation; if locking is on, the dialog says the files will be unlocked and stay unlocked. |
| **Change log** | Time and result of each run, on its own page. |

Results: a success or check result appears as a short toast at the top and disappears by itself after a few seconds. Only a failure stays, as a dismissible banner.

Home after a check on the direct channel: "Silenced · confirmed", the tones locked with the reminder to unlock before uninstalling, and the main button now reading "Reapply silence". This capture predates the locked-screen line described below; the line sits between the lock block and the buttons.

![Home after a check](docs/screenshots/home-confirmed.webp)

Restoring asks first. With locking on, the dialog also says the files will be unlocked and stay unlocked afterwards.

![Restore confirmation](docs/screenshots/home-restore-confirm.webp)

### Reading the status line

| Shows | Means |
|---|---|
| Silenced · confirmed | Written, and a check measured silence |
| Silenced · not confirmed | Written, never checked afterwards |
| Silenced · not confirmed after restart | Same, and the phone restarted since — the usual reason the notice comes back |
| Silence lost | A check found sound again; tap the main button |
| Original tones | Never silenced, or restored |

The status line is a **record**, not a live reading. ToneZero is not a background service; it looks only when you open it or a Shortcut or Siri calls it.

### The locked-screen line (quick mode)

Quick mode writes the bytes that an earlier, unlocked run generated for this device, in one pass and without reading anything. It is what makes a locked-screen automation take about four seconds. The same line appears on Home and in Settings › Quick mode:

- **Green "Locked-screen silence ready · cached 20:03 · 3 files"** — a locked run will work, about four seconds. Both a validated cache and a usable original backup exist.
- **Amber "not ready · tap Silence once with the screen unlocked"** — no cache yet: the device has never had a full run, or the cache was deleted.
- **Amber "not ready · the system was updated" / "the system language changed" / "the app's silence generator changed"** — the cache predates tones that iOS has since rebuilt, or predates a new generator. It is refused rather than risked; one unlocked **Silence** rebuilds it.
- **Amber "not ready · damaged: `<file>`" / "missing `<file>`" / "unreadable"** — the cached copy does not match its manifest or is incomplete. One unlocked **Silence** rebuilds it; **Forget cached silence** in Settings › Quick mode clears it entirely.
- **Amber "not ready · no usable original backup"** — quick mode never reads back, so it refuses without a backup. One unlocked **Silence** takes the backup and the cache together.

Changing the silence length is the one case that repairs itself: Settings › Quick mode says "The selected length takes effect the next time silence is applied; the copy used for the lock screen is rebuilt right away." The cache copy is regenerated on the phone with no read and no tunnel, and the tones on the device switch length at the next **Silence**.

A restart does not invalidate the cache (the tones' format is unchanged), so after a reboot the next locked run is still a single write. A system update or language change does invalidate it.

### Check, restore, change log

- **Check** reads the files back, decodes them into a waveform and measures the peak (silent at or below −60 dBFS). It does not compare bytes with what ToneZero itself wrote, so silence from another tool or from before a reinstall counts too. It reports the loudest peak, or every file that still has sound with its level in dB. "Unable to check" means nothing could be read this time, not that the silence is broken.
- **Restore** writes the backed-up originals back and leaves the files unlocked. Without a backup it says the originals are already in place; changing the system language once (Settings › General › Language & Region) also makes iOS rebuild them.
- **A background write cannot check itself.** A locked-screen run, or a manual run that reused the cache, writes without reading back and can only report "written". The status stays "not confirmed" until you tap **Check** (or run a full unlocked Silence).
- **Change log** is a list of what ToneZero observed. A missing entry means it was not observed, not that it did not happen.

### Locking the tone files

Locking sets the immutable flag on the tone files so that iOS cannot put the originals back — even across a restart. Home and Settings always read the lock state back from the files rather than keeping their own copy.

- **Direct channel only.** The paired channel does not support locking; Home says "Locking not available on the paired channel".
- **Off by default.** Switch it on from Home's lock block (**Lock now**, with a confirmation) or from Settings › Locking. **Unlock** runs immediately. The switch always reflects what the device reports, and Settings lists the files that are locked.
- **Writes handle the lock for you.** Every write unlocks first, writes, checks the waveform, and re-locks afterwards. A restore unlocks and leaves the files unlocked.
- **Unlock before uninstalling.** A locked tone stays silent and iOS cannot rebuild it; if you remove ToneZero while the files are locked, they stay silent until you reinstall and unlock. The lock block and the lock confirmations say this every time.
- **A leftover lock is shown.** If a lock exists after an update or a reinstall, Home and Settings show the files as locked with **Unlock now**.


### Settings

Settings is grouped by kind of data: the channel, the silence length, locking, the originals, quick mode, logs, system compatibility, and about.

- **Channel** — the **Current channel** row is a dropdown between **Direct channel** and **Paired channel**. Choosing the other one asks for confirmation, then probes it read-only; a failure keeps the current channel and explains the cause in the channel section (no pairing file, tunnel not connected, files locked, unexpected reply), with shortcuts to **Pairing setup** and **Loopback settings**. **Detect channel automatically** opens the wizard again to re-test. **Pairing setup**, **Loopback settings** and **Share pairing file** appear only while the paired channel is current or before any channel is chosen; on the direct channel they are hidden behind one explanatory line. Outside the paired window, the paired option is disabled and the section says why. The remembered channel lives inside the app; reinstalling clears it, so the first run tests again.
- **Silence customisation · experimental** — the three lengths as single-choice cards. The selected length is shared app state: choosing one in the wizard shows in Settings at once, and the quick-mode copy is rebuilt right away.
- **Locking** — the same switch as Home, the current state, **Unlock now**, and the uninstall warning. Hidden on the paired channel.
- **Original Tone Backup** — the backup page: the three originals with size, duration, peak and backup time (tap a row to preview), **Read system tones** to read what is installed now, **Export backup as ZIP** (originals plus the pairing file) and **Browse backup folder**.
- **Quick mode** — the locked-screen readiness line, **Browse silence cache folder**, and **Forget cached silence** (asks first; the next unlocked Silence rebuilds it).
- **Runtime Log** — **View Log**, **Save log to disk** (off by default; while it is off the log stays in memory and is gone when the app exits), **Export Log** and **Clear Log**. An export is named `tonezero-log-<date>-<time>.txt` and has pairing codes redacted.
- **System compatibility** — this device and iOS build; the direct channel's last on-device verdict (works, not available with the reason, or not tested) with the upstream tested range (hotd0g has been tested on iOS 15.0–27.3 RC; ToneZero does not gate it by version); the paired channel's status for this iOS; and **Motion effects**.
- **About & License** — version, GPL-3.0 notice, credits with links, the repository and the source URL with a copy button.

Settings top: the Current channel dropdown open (direct or paired), and the three silence lengths as single-choice cards below it.

![Settings: channel and silence length](docs/screenshots/settings-top.webp)

### Where the files live

| What | Where | Visible in Files? |
|---|---|---|
| Original-tone backup | `Documents/ToneZeroBackups` | Yes: **On My iPhone › ToneZero › ToneZeroBackups** |
| Pairing file, status journal | `Application Support/ToneZero` | No: private to the app, file-protected, excluded from device backups |
| Remembered channel | `Application Support/AccessRoute.json` | No: private to the app |
| Quick-mode cache | `Application Support/ToneZeroSilenceCache` | No: private to the app |

The backup is deliberately visible in Files: it holds only copies of the system tones, and that visibility also gives the direct channel a carrier when iCloud Drive is off. 2.x installs and early 3.0 betas kept pairing and status in Documents; the first launch moves them once into the private folder and leaves the backup where it is. Uninstalling deletes all of it — export a ZIP first.

## Letting it silence by itself

A restart or a system update brings the spoken notice back. Rather than tapping every time, let a Shortcut — or Siri — do it on a schedule or when the charger goes in.

### Why there is no one-tap import link

Apple removed "Allow Untrusted Shortcuts" in iOS 15: a `.shortcut` file in a repository only reports an error, and `shortcuts://import-workflow?url=` fails the same way. The only one-tap route left is an iCloud share link, which a person has to create with their own Apple ID. So what follows is the **action order**: faster to follow than to hunt for a link, and nobody's Apple ID involved.

### The action order

On the direct channel a Shortcut is a single action — there is no tunnel to raise:

```
Silence announcement   →  ToneZero
```

On the paired channel the tunnel has to be raised first and closed afterwards:

```
1  Enable LocalDevVPN   →  LocalDevVPN
2  Wait                 →  5 seconds
3  Silence announcement →  ToneZero
4  Show Notification    →  body uses the output of 3 (optional)
5  Wait                 →  3 seconds
6  Disable LocalDevVPN  →  LocalDevVPN
```

Steps 1, 2, 5 and 6 exist only for the paired channel's tunnel. The fourth decides whether you can see the result in a notification; the first three decide whether a locked screen can run at all. A screenshot of a device setup (2.1.0 era) is in `docs/shortcuts/01-actions.jpg`.

- **Step 1 uses LocalDevVPN's own Enable action, not "Open App".** Enable raises the tunnel in the background; "Open App" brings an interface forward, which a locked device refuses with `The request to open … failed`.
- **The 5 seconds in step 2 is cold-start headroom.** Two seconds is not enough on most devices, and step 3 is then refused before anything is written.
- **Leave "Show When Run" off on the silence action**, if your iOS version shows that switch. With it on, the action becomes a foreground action and a locked screen cannot run it.
- **Step 4 is optional but worth keeping.** It shows the value step 3 returned: a leading `Success` means it was written; `Failed` is followed by the reason.

Step 5 holds three seconds so the write lands before the tunnel closes.

### Step by step (paired channel)

1. Open **Shortcuts** and tap **+**.
2. Tap **Add Action**, search **LocalDevVPN**, and choose **Enable LocalDevVPN**. (If your version only offers "Open App", LocalDevVPN is older; Enable appears after an update. A locked run with "Open App" fails.)
3. Tap **+** again, search **Wait**, set it to **5 seconds**.
4. Tap **+** again, search **ToneZero**, and pick **Silence announcement**. Expand the action, make sure **Show When Run** is off if it is shown.
5. Tap **+** again, search **Show Notification**. Clear the body, long-press the field → **Insert Variable** → the output of the previous step. This step can be skipped.
6. Tap **+** again, add **Wait** for **3 seconds**, then search **LocalDevVPN** and choose **Disable LocalDevVPN**.
7. Name it in the top right — say "Silence tones" — and save.

On the direct channel, do only step 1 and step 4 (plus step 5 if you want a notification).

### Attaching it to an automation

1. Shortcuts → **Automation** → **+**.
2. Choose **Time of Day** (06:30 daily, for example) or **Charger**.
3. Choose **Run Immediately** and make sure **Ask Before Running** is off — with it on, a locked screen just posts a prompt and waits for a tap.
4. Either paste the actions straight into the automation (recommended — one place to change), or add **Run Shortcut** and point it at the one you saved.
5. To share one flow between two conditions, tap **or** between the triggers while editing and add the second one; the actions are shared. A time trigger covers the regular case; a charger trigger catches the rest.
6. Done.

### Confirming that it ran

- **Watch the notification**: step 4 shows what step 3 returned. A leading `Success` means the write went through (about four seconds from cache; a full on-screen run takes longer); `Failed` is followed by the reason — no cache yet, tunnel not connected, no backup, the system refused the write. On the paired channel the tunnel has to be up before the action runs; a Shortcut that raises it itself is the reliable way.
- **Watch the log**: **Settings › Runtime Log › View Log**. Every run starts with `intent: silence`, and a cached write is logged as `applyCached` with its result.

### Things that trip people up

- **Five seconds still fails (paired channel)**: some devices start colder; raise it to eight. Do not keep stacking waits — background execution has a time limit of its own.
- **A locked run fails with `The request to open … failed`**: the automation holds **Check** or **Restore**, or step 1 uses "Open App", or "Show When Run" is on. Keep only the action that runs in the background.
- **The first run after a restart is 1–5 minutes late**: iOS defers a missed trigger until the device is next active. Set the time a few minutes earlier, or add a second time. The charger trigger is unaffected.
- **A locked run fails after a language change or iOS update**: the cache was invalidated. Unlock, open the app, silence once; then it works again. Home's locked-screen line says which case you are in.
- **A locked run fails on the paired channel while the phone is on cellular**: the tunnel needs Wi-Fi. Add a Wi-Fi condition, or accept that the run fails when away from Wi-Fi.
- **The charger trigger keeps posting notifications**: it runs every time power connects. If that is too much, keep step 4 only in the time automation.


## Saying it to Siri

The three actions are registered as Siri phrases as well. Each phrase runs one action:

| Say (in the device's language) | Action | What happens |
|---|---|---|
| "Is ToneZero active?" · 「ToneZero 是否已静音」 | Check announcement | Reads the tones and reports whether they are silent. Needs a read, so it brings the app to the foreground. |
| "Silence with ToneZero" · 「ToneZero 立即静音」 | Silence announcement | Writes the cached copy in one pass, about four seconds. Runs in the background, so it works with the screen locked. |
| "Restore with ToneZero" · 「ToneZero 还原提示音」 | Restore announcement | Writes the backed-up originals back. Needs a read, so it brings the app to the foreground. |

What the silence phrase needs:

- **Quick mode ready.** If Home's locked-screen line is amber, the phrase refuses and tells you to open the app and silence once with the screen unlocked.
- **Direct channel: nothing else.** No tunnel and no Wi-Fi are involved, which makes this the one to use from a locked screen.
- **Paired channel: the tunnel must already be connected.** A Siri phrase runs a single action and cannot raise LocalDevVPN first. You can keep the tunnel up beforehand, or — better — build the Shortcut from the previous section (Enable LocalDevVPN → wait → Silence announcement → …) and add *that* to Siri: open the Shortcut in Shortcuts, tap **⋯** → **Add to Siri**, and record a phrase. That route also works on a locked screen for the paired channel. The built-in "Is ToneZero active?" and "Restore with ToneZero" phrases remain usable whenever the tunnel and pairing are already up.

The same three actions are in the Shortcuts library under the names **Silence announcement**, **Check announcement** and **Restore announcement**. iOS shows the Siri phrases and Shortcuts actions only for an app installed normally (SideStore, AltStore, Feather); a LiveContainer guest does not register them.

## Inside LiveContainer<a id="inside-livecontainer"></a>

A guest inside LiveContainer never registers with iOS, so **Siri cannot see the three phrases and Shortcuts cannot see the three actions**. Two further limits come with the guest identity:

- **The direct channel is not expected to work in a container.** It checks that the signed app's identifier matches the Bundle ID `com.tonezero.app`; a guest runs under the host app's signing identity instead. Expect a signature mismatch there, and use the paired channel (with pairing, Wi-Fi and the LocalDevVPN tunnel inside the container) if you need to stay in LiveContainer.
- **No background automation.** Nothing in a container can run from a locked-screen automation.

For the full 3.0 feature set — direct channel, quick-mode Shortcuts, Siri phrases — install with SideStore, AltStore or Feather. In a container, call the app through a link instead; the `tonezero://` scheme is the same one the intents use:

**Silence:**

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9zaWxlbmNl
```

**Check:**

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9jaGVjaw%3D%3D
```

**Restore:**

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9yZXN0b3Jl
```

Hover a block and use its copy button, or put one in a Shortcut's **Open URL** action. Three limits, up front:

- **It always opens the app.** A link cannot run in the background, so it only works unlocked and the screen switches.
- **On a locked screen nothing happens at all.** Measured on a device: the app does not start and the log records nothing. That is the system, not a setting.
- **No result comes back.** There is no return value inside a container; the outcome stays in the app.

## When something goes wrong

| Symptom | What to do |
|---|---|
| Home says **Wi-Fi Required** | Paired channel only: connect to Wi-Fi. The tunnel does not work over cellular. |
| Home says **Loopback Tunnel Required**, and Check / Restore / Silence are disabled | Paired channel only: open LocalDevVPN, tap Connect, return to ToneZero. Wi-Fi alone is not enough. |
| Home says the **loopback tunnel is not responding** | Disconnect and reconnect LocalDevVPN, or restart the phone. On an unusual subnet, change the device IP in **Settings › Loopback settings**. |
| The wizard will not continue past **Connect the device** | Both rows must read Connected — Wi-Fi and the loopback tunnel. Turn on the tunnel; if it is already on, reconnect it. The direct channel never shows this step. |
| Pairing setup's **Check connection** says Wi-Fi or the tunnel is missing | That is the answer, not a failure of the check: connect Wi-Fi / LocalDevVPN, then run Check connection again. |
| The pairing screen sits on six dots or "Waiting for pairing…" with no code | It wants your **unlock passcode**. The pairing code appears in a ToneZero notification afterwards. If it still fails, import a pairing file made on a computer. |
| Home says **The paired channel is not available** | From 27.2 beta 3 Apple has closed AirTraffic, which affects only the paired channel; the tones are left alone. Tap **Re-detect channel** to use the direct channel (no version gate; the probe decides). To restore the originals, change the system language once, or let a passing direct channel restore them. |
| The direct channel fails with a **signature mismatch** | The signed app's application identifier is not `com.tonezero.app` — usual with tools that rewrite the Bundle ID. Set the tool to match the provisioning identifier (Signulous: **Match provisioning identifier**), re-sign and reinstall. A wildcard or mismatched identifier is refused before any file is touched. |
| The direct channel says **no carrier** | hotd0g has no FileProvider bookmark to borrow. Turn on iCloud Drive, or make sure **On My iPhone › ToneZero › ToneZeroBackups** is visible in Files (opening the app once creates it), then test again. |
| The direct channel says the **Library refused** or the **service is unavailable / stuck** | The signature matched but `siriactionsd` refused the read or did not respond. Reboot, reopen the app and test again; if it still refuses and this iOS is inside the paired window (18.1 – 27.2 beta 2), switch to the paired channel. |
| The direct channel says a **required original is missing** or **could not be read** | A required tone is absent or unreadable. Change the system language once so iOS rebuilds the tones, then test again. |
| The direct channel test fails, and the wizard goes on to Wi-Fi and pairing | Expected: the direct test did not pass, so the paired channel is the remaining route. If this iOS is outside the paired window too, the wizard ends by saying no channel is available; test again later from Settings. |
| Silence fails, saying a tone could not be read | Silence must match the original's exact spec, so it is not written blind. Change the system language once and retry. |
| Silence reports success, but not confirmed | A locked-screen run and a cached run only write; they cannot read back. Tap **Check** with the screen unlocked to confirm. |
| The locked-screen line is amber: **not ready · tap Silence once** | No cache yet. Unlock, open ToneZero and run **Silence** once; it also takes the backup. |
| The locked-screen line says **system updated**, **language changed** or **generator changed** | The cache predates the change and is refused. One unlocked **Silence** rebuilds it. |
| The locked-screen line says **damaged / missing / unreadable** | A cached file is broken or gone. One unlocked **Silence** rebuilds it, or clear it with **Forget cached silence** in Settings › Quick mode. |
| The locked-screen line says **no usable original backup** | Quick mode refuses without a backup. One unlocked **Silence** creates both backup and cache. |
| A locked-screen Shortcut failed with "cache unavailable" after a length change | The locked-screen copy is rebuilt on the phone when the length changes, so a length change alone no longer invalidates it. If the line still says not ready, run **Silence** once with the screen unlocked. |
| A locked-screen Silence fails on the paired channel | Wi-Fi and the tunnel must be connected. Build the Shortcut with Enable LocalDevVPN → wait → Silence (see [The action order](#the-action-order)). |
| An automation ran minutes late | The first one after a restart does; iOS defers the trigger until the device is active. Set it a few minutes early, or add a second time. |
| A locked automation fails with `The request to open … failed` | That is **Check** or **Restore**, or step 1 uses "Open App" instead of Enable, or "Show When Run" is on. Keep only the action that runs in the background. |
| The spoken notice came back after a restart | Expected: iOS reinstalls the default tones at boot. Silence once more — from the app, a Shortcut or "Silence with ToneZero". With the cache valid it is a single write. |
| The channel was forgotten after reinstalling | The remembered channel lives inside the app. The first run tests again; a pairing file has to be imported again too. |
| Where is the backup? Files cannot find it | **On My iPhone › ToneZero › ToneZeroBackups**. Exporting a ZIP from **Original Tone Backup** is still the safest copy. |
| What to do before uninstalling | Unlock the tone files if they are locked (Home or Settings), then export the ZIP from **Original Tone Backup** — it holds the originals and the pairing file. Uninstalling deletes all of it. |
| The periodic tone still plays during a long recording | It sits on the read-only system volume. Keep recordings under about four minutes. |


## Common questions

**Which channel will my phone use?** Whichever the test in the wizard proves. The direct channel is always tried first; if it reads the tones it is remembered and no pairing, Wi-Fi or tunnel is asked for. The paired channel is set up only if the direct channel fails and this iOS still allows it, or if you choose it on purpose. You can test the other channel later from Settings › Channel.

**Do I need Wi-Fi or LocalDevVPN?** Not on the direct channel — it does not touch the network. Yes on the paired channel, every time: Wi-Fi, the tunnel connected, and the pairing file.

**Does it affect recording?** No. The silent file is generated with the original's container, codec (same format where possible), sample rate and channels, and call recording does not depend on what those files contain. By default each tone is exactly as long as its own original; the two shorter experimental lengths start the recording sooner.

**Can the other party tell?** They no longer hear the spoken "this call is being recorded" notice, so they are not told by voice. The countdown beeps and the "dang" — and the periodic tone in a long call — are unaffected and still audible, so the recording is not completely silent. Removing the notice is both the feature and the legal risk; see [the first three points](#first-run-five-minutes).

**How do I get the originals back?** With a backup, tap **Restore original tone**. Without one, change the **system language** once (Settings › General › Language & Region) and iOS rebuilds them. If the files are locked, unlock first — restoring does it for you.

**Why do they come back after a restart?** iOS reinstalls the default tones at boot. Silence once more; the cache is still valid, so it is a single write of about four seconds.

**Does updating the app lose anything?** No. Backup, pairing, cache and the remembered channel stay across 3.x updates. 2.x upgrades are migrated once on first launch as described in [Upgrading from 2.x](#upgrading-from-2x). Updating iOS or changing the language invalidates the cache and needs one unlocked run.

**Does it work with a free Apple ID or a shared certificate?** Yes, as long as the signed app keeps the identifier `com.tonezero.app`. Free Apple ID, paid developer and Ad-Hoc profiles all work for the direct channel; the check is on the signed identity, not on the kind of certificate. A tool that writes a different identifier (`app.xxx.yyy`) must be set to match the provisioning identifier, and it then installs as a new app — export the backup and pairing file first.

**Is anything private in the log?** The log records device operations, timings and error codes. Pairing codes are redacted on export. It is kept in memory by default and disappears when the app exits unless "Save log to disk" is on. Nothing is sent anywhere.

**Does locking survive a reinstall?** Yes — that is the point of it. The immutable flag lives on the files, not in the app, so a locked tone stays silent through reinstalls and iOS cannot rebuild it. Reinstall ToneZero, unlock from Home or Settings, then restore or re-silence. This is why locking is off by default and every confirmation reminds you to unlock before uninstalling.

**New phone?** Test the channel and pair again there; the silence is generated for that device. Export a ZIP from the old phone first if you want a copy.

## Limits

- **Only the spoken start/end notice is silenced.** The "du… du… du…" countdown beeps and the "dang" at the start, and the periodic tone during a long recording, come from the read-only system volume. Keep each recording under about four minutes to avoid the recurring tone. [Why](TECHNICAL_DESIGN.md#system-volume-vs-user-domain).
- **A restart or a system language change brings the originals back.** After a restart, silence once — in the app, from a Shortcut, or with "Silence with ToneZero". A restart does not invalidate the cache, so that run is a single write; a language change or an iOS update does invalidate it, and a locked run is refused until one unlocked run rebuilds the cache.
- **A background run cannot prove its own result.** It reports "written", not "confirmed", until a check or an unlocked full run confirms it.
- **A later iOS may close the paired channel.** From 27.2 beta 3 Apple closed AirTraffic; a remembered paired route refuses operations and asks you to re-test. The direct channel does not go through AirTraffic, is not gated by version, and is decided only by the test on the phone. If neither channel is available, the originals can still be rebuilt by changing the system language once.
- **Locking is a one-way door without the app.** A locked tone stays silent through uninstalls and restarts, and iOS cannot rebuild it. Unlock before removing ToneZero. Only the direct channel supports locking.
- **LiveContainer is a reduced environment.** No Siri phrases, no Shortcuts actions, no background automation, and the direct channel is not expected to pass its signature check there.
- **Legal notice.** Once the tones are silenced the other party no longer hears the spoken recording notice. Use this only where the law allows it and the necessary consent exists. The same notice is fixed on Home and on the wizard's welcome step.

## Want the reasoning?

Why quick mode never reads, why a system update forces a rebuild, how each channel reaches the tones, and why the countdown beeps cannot be removed — that is all in the [Technical Design](TECHNICAL_DESIGN.md). Everyday use does not need it.

## License and attribution

ToneZero is released under GPL-3.0; see [LICENSE](LICENSE). It began as a rework of [AirBeep](https://github.com/LinkPass888/AirBeep) (GPL-3.0) and keeps AirBeep's pairing, loopback-tunnel and container-access pipeline, replacing the fixed bundled silence with silence generated from this device's own tone; ToneZero is a separate project, not an AirBeep release, and ships under the GPL-3.0 licence with the original `LICENSE`. It incorporates the [hotd0g](https://github.com/lostfnm/hotd0g) disclosure-tone access shim by way of [Facet](https://github.com/huami1314/Facet) (both GPL-3.0; the shim's full source and licence notices ship with the app). The `AirliftFFI` native core is built from [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) (MIT, notice in [Vendor/AirCard/LICENSE](Vendor/AirCard/LICENSE)); ToneZero does not fork it — every change is an additive patch in [scripts/airlift-read-file.patch](scripts/airlift-read-file.patch), rebuilt from a pinned commit in CI. Dynamic generation of a same-spec silent file on the device is based on [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence). AppIntents, the `tonezero://` URL scheme and the pairing-code notification are adapted from [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS) (MIT; full notice in [Vendor/AirliftSilence-iOS/LICENSE](Vendor/AirliftSilence-iOS/LICENSE)). Full thanks to the AirBeep, hotd0g, Facet, AirCard, AirliftSilence and ios-calltone-silence contributors are in the [Technical Design](TECHNICAL_DESIGN.md#license-and-attribution) and in **Settings › About & License** inside the app.
