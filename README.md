# ToneZero (formerly ToneFit)

> English | [简体中文](README_zh-CN.md)

ToneZero mutes the spoken notice that plays at the start and end of iPhone/iPad call recordings. On an English device it's "This call will be recorded"; on a Chinese one it's 「此通话将被录音」. Neither side of the call hears it. You can tap once in the app, or let Shortcuts or Siri do it for you, whether the screen is locked, the phone is charging, or it's a scheduled time. Instead of shipping one fixed silent file, ToneZero reads the tones already on your device and builds silence to match them, keeping each tone's original length by default. A system update or a language change puts the spoken notice back; run it once more and it's quiet again. Three sounds stay on purpose: the "du… du… du…" countdown beeps at the start, the short "dang" that opens the recording, and the periodic tone during a long call.

> **Status:** 3.0. The unsigned IPA is on [Releases](https://github.com/GeekinGH/ToneZero/releases); add the [source](#install) to SideStore, AltStore or Feather to get updates. Pairing, silencing and an actual call recording have all been confirmed together on a real device.

## Contents

- [What ToneZero does](#what-tonezero-does) · [Requirements](#requirements) · [Install](#install)
- [First run: five minutes](#first-run-five-minutes) · [Everyday use](#everyday-use)
- [Letting it silence by itself](#letting-it-silence-by-itself) · [Saying it to Siri](#saying-it-to-siri) · [Inside LiveContainer](#inside-livecontainer)
- [When something goes wrong](#when-something-goes-wrong) · [Common questions](#common-questions) · [Limits](#limits)
- [Want the reasoning?](#want-the-reasoning) · [License and attribution](#license-and-attribution)

## What ToneZero does

Three files hold the recording tones, and they aren't all the same kind of audio. One is an AAC `.m4a`; the other two are `.caf`, which may be Opus or PCM depending on the device and language. A silent replacement has to match the original's container, codec, sample rate and channels, or iOS can stop producing the recording at all. So ToneZero reads the originals first and builds the silent copies on the phone. It only falls back to the files bundled in the app when an optional tone is missing.

What ToneZero **cannot** change:

- The three "du… du… du…" countdown beeps and the short "dang" that starts the recording.
- The periodic tone that plays during a long call.

All of these are played by iOS from its read-only system volume, outside the files ToneZero can reach. Keep a single recording to roughly four minutes or less to avoid the periodic tone.

Silence is built on the phone, not shipped as one fixed file. There are three lengths to choose from, shown as single-choice cards: **Original length** is the default and rebuilds every tone at exactly its own duration, packet-aligned and with the encoder priming compensated, so three tones of different lengths stay different lengths. **Generated minimum** writes about 0.04 s (two packets, the generator's floor), and **Bundled minimum** uses the fixed files shipped in the app (m4a 0.01 s, each caf 0.02 s). iOS starts recording only after the notice finishes, so the two shorter choices let recording begin sooner. They're marked experimental because so far only Original length has been confirmed on other devices. Check reads the files back, decodes them into a waveform and measures the peak, so silence written by another tool passes too.

Two channels can reach the tones, and one real test on the phone decides which one you get. The **direct channel** (hotd0g via `siriactionsd`) reads and writes the tones directly. It needs no pairing, no tunnel and no Wi-Fi, and there is **no iOS version check**: whether it works is up to the probe on the device. The **paired channel** (Airlift over the LocalDevVPN loopback tunnel) needs Wi-Fi, a pairing file and the tunnel connected, and only works on iOS/iPadOS 18.1 through 27.2 beta 2. The wizard runs a read-only probe of the direct channel once and remembers the route, so later runs go straight there without testing again. The wizard steps change with the route: five on the direct channel, seven on the paired channel. On the paired channel, Wi-Fi and the tunnel must be up before anything starts. Home names what's missing and keeps Check, Restore and Silence disabled until both rows read Connected, Pairing setup's Check connection answers immediately instead of waiting for a timeout, and the wizard won't move past Connect the device until both rows are green. Locking the tone files so iOS can't put the originals back is available on the direct channel only, and it's off by default.

Before the first write, ToneZero copies the originals to a backup, and restoring them is one tap. With no backup, changing the system language once makes iOS rebuild the originals. For locked screens there's quick mode: the Shortcut action and the Siri silence phrase write the bytes cached by the last unlocked run in one pass, without reading anything, which takes about four seconds. A line on Home tells you whether that will work right now: the cache time and file count if it will, or the reason if it won't.

Siri, Shortcuts and a URL scheme cover the rest: three actions in the Shortcuts library, three built-in Siri phrases, and `tonezero://silence`, `tonezero://check` and `tonezero://restore`. The runtime log lives on the phone. You can view, copy, export or clear it in the app, and pairing codes are redacted on export. Nothing is collected or uploaded, and there's no account and no analytics. The legal disclaimer, GPL-3.0 attribution, repository and source URL also ship inside the app, so they stay with a forwarded IPA.

## Requirements

- **An iPhone or iPad on iOS/iPadOS 18.1 or newer.** Native call recording arrives in 18.1; before that there are no recording tones to silence.
- **The paired channel stops at 27.2 beta 2.** Only 27.2 beta 1 (`24B5084k`) and beta 2 (`24B5089g`) are allowed, by build number. Starting with 27.2 beta 3 (`24B5099f`), which includes 27.2 (`24B119`), 27.2.1 (`24B156`) and anything later, Apple has closed AirTraffic, so the paired channel is out. **The direct channel has no version gate at all**; the probe on the phone decides, on any iOS from 18.1 up.
- **The paired channel also needs Wi-Fi, the LocalDevVPN loopback tunnel and a pairing file.** It won't work over cellular, and every read and write goes through the tunnel, so connect it first. On iOS 27 and later you can pair on the phone itself (Settings › Privacy & Security › Developer Mode › Pair with ToneZero). Older versions need a pairing file made on a computer with [iloader](https://github.com/nab138/iloader) or [idevice\_pair](https://github.com/jkcoxson/idevice_pair) and then imported in Pairing setup. The direct channel needs none of this.
- **The direct channel needs a carrier.** hotd0g borrows a FileProvider bookmark to get its access blob. ToneZero checks its own Documents folder first (the backup folder is what makes it show up in Files), then iCloud Drive, then any other FileProvider storage it can see. If the direct channel reports **no carrier**, turn on iCloud Drive or make sure **On My iPhone › ToneZero › ToneZeroBackups** shows up in Files, then test again.
- **A sideloading tool and a certificate that keeps the Bundle ID.** SideStore, AltStore or Feather will all do, or anything else that signs an unsigned IPA. The Bundle ID is `com.tonezero.app`. A free Apple ID, a paid developer certificate and an Ad-Hoc profile all work **as long as the signed application identifier matches `com.tonezero.app`**; a wildcard or a rewritten ID won't. If your tool rewrites the ID by default (Signulous writes `app.xxx.yyy`), switch on **Match provisioning identifier**, or the direct channel will fail with a signature mismatch before it touches a single file. ToneZero doesn't request a Siri entitlement, doesn't use an App Group and doesn't need an iCloud container. A free Apple ID signature lasts seven days; SideStore and AltStore refresh it for you.

## Install

### Option A: add the source (recommended)

Add this URL to the source list in SideStore, AltStore, Feather or LiveContainer:

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

ToneZero then shows up in your signing tool, and new releases appear there. CI updates the source file after every release. There's a standalone introduction to the source in [docs/source-intro.md](docs/source-intro.md).

### Option B: download the IPA

Download the latest `ToneZero-v*-unsigned.ipa` from [Releases](https://github.com/GeekinGH/ToneZero/releases) and sideload it with your own certificate.

The IPA is **unsigned and not on the App Store**; your signing tool re-signs it. The first launch opens the setup wizard, which has five steps on the direct channel and seven when the paired channel is needed or chosen. Every step can be skipped and picked up later from Home. The direct-channel test is read-only: it reads the tones and never writes anything. The Wi-Fi/tunnel step, the pairing step and the lock choice are covered in [The wizard, illustrated](#the-wizard-illustrated).

> For the extra limits inside a container, see [Inside LiveContainer](#inside-livecontainer).

### Signing and the Bundle ID

- **Keep `com.tonezero.app`.** Before reading any carrier or file, the direct channel compares the signed app's application identifier with the Bundle ID and refuses a wildcard or anything else. On Signulous, switch on **Match provisioning identifier**.
- **A different ID makes a second app.** Back up and export first; routing, pairing and backups live in the old app's container and won't follow you.
- **Nothing leaves the app's container unless you export it.** There's no App Group, no iCloud container and no keychain sharing with other apps.

### Upgrading from 2.x

Install 3.0 over 2.x under the same Bundle ID. It's an update, not a second app.

- **Your backup, pairing file and status stay.** On first launch, 3.0 moves the pairing file and the status journal out of `Documents` into the app's private `Application Support/ToneZero` folder. It does this once. The original-tone backup doesn't move: it's still in `Documents/ToneZeroBackups` and still visible in Files.
- **The cached silence keeps working** as long as it still matches this device, so quick mode carries on.
- **The wizard knows it's an upgrade.** When it finds 2.x data it says so on the welcome step, and an existing pairing file can be reused without pairing again. All that's left is the direct-channel test, the Wi-Fi/tunnel check and applying silence.
- **The chosen channel carries over between 3.x updates**, so you won't be asked to pick it again. Reinstalling clears it, and the first run tests again.
- **A system update or a language change still invalidates the quick-mode cache**, so you'll need one unlocked run.

### Upgrading from ToneFit

ToneFit (`com.tonefit.app`) is a different app from ToneZero (`com.tonezero.app`); its backup, pairing and status don't carry over:

1. In ToneFit, export a ZIP from **Settings › Pairing & Files › Backup Files**. It holds the originals and the pairing file.
2. Install ToneZero and import that pairing file in Pairing setup, or pair from scratch.
3. Change the system language once so iOS rebuilds the tones, then tap **Back Up Original Tones**.
4. Silence, check, make a test call, then delete ToneFit.

## First run: five minutes

A few things are worth knowing before you start:

- **Only the spoken start/end notice is silenced.** "This call will be recorded", or whatever your language uses, disappears for both sides. The three "du… du… du…" beeps, the short "dang" and the recurring tone during a long call come from the read-only system volume, so they stay. Keep recordings under about four minutes to avoid the recurring tone.
- **The other side no longer hears that the call is being recorded.** Some places require that notice by law, and removing it can be illegal. Use ToneZero only where it's allowed and you have the necessary consent.
- **Uninstalling or reinstalling wipes the backup and pairing.** Export a ZIP first if you want to keep them.

The flow:

1. **Open ToneZero** and follow the wizard: silence length → test the direct channel → *(only if the paired channel is needed or chosen)* Wi-Fi and tunnel check → pairing → apply silence → done. The direct channel skips the Wi-Fi, tunnel and pairing steps completely.
2. **Pair** only on the paired channel. It's the step most people get stuck on; see [below](#pairing-those-six-dots-want-your-unlock-passcode).
3. **Apply silence** on the wizard's silence step. It backs up the originals first, then generates and writes the silence at the chosen length. On the direct channel it also asks whether to lock the tone files after writing. A full run on the paired channel measured about 21 seconds because the read goes through the tunnel; on the direct channel the files are read and written in place. Keep ToneZero open until it finishes.
4. **Make a test call**: record about ten seconds and listen at the start. If "This call will be recorded" is gone, the notice is silenced; the "du… du… du…" beeps and the "dang" stay by design. There's no other way to confirm what you'll hear.
5. Back in the app, the status card should read **Silenced**. Tap **Check** if you want it confirmed.

### The wizard, illustrated

All screenshots here are from the English interface on an English-language phone (iOS 27.0.1). A paired-channel run has seven steps and a direct-channel run has five, so you'll see both below. The same walkthrough with Chinese screenshots is in [README_zh-CN.md](README_zh-CN.md).

**Step 1: Welcome.** Explains what the app does, gives the legal notice, shows how the originals can always come back (restore a backup, or change the system language), and lists the sounds that stay.

![Welcome step](docs/screenshots/en/wizard-welcome.webp)

**Step 2: Choose the silence length.** Original length (the default), Generated minimum (about 0.04 s) or Bundled minimum (0.01–0.02 s). It's the same setting as Settings › Silence customisation.

![Silence length step](docs/screenshots/en/wizard-length.webp)

**Step 3: Test the direct channel.** ToneZero reads the originals once here and never writes anything. On this phone the direct channel works and the paired channel's iOS window is still open, so both routes are offered. Pick **Direct channel** and the Wi-Fi and pairing steps drop out of the plan, leaving 5 steps.

![Direct channel works, both routes offered](docs/screenshots/en/wizard-detect-result.webp)

Pick **Paired channel** instead and the Wi-Fi/tunnel step comes back, along with the pairing step if there's no pairing file yet. That makes 7 steps.

![Paired channel selected](docs/screenshots/en/wizard-detect-paired.webp)

**Step 4 of 7 (paired channel only): Connect the device.** Both rows have to read Connected before Continue lights up: Wi-Fi, and the LocalDevVPN loopback tunnel. The direct channel never sees this step and needs neither.

![Connect the device](docs/screenshots/en/wizard-environment.webp)

**Step 5 of 7 (paired channel only): Pair this iPhone.** Once there's a pairing file, whether you imported it or made it on this iPhone, the step shows it and unlocks Continue. Next comes Pairing setup.

![Pairing file found](docs/screenshots/en/wizard-pairing-found.webp)

**Pairing setup.** Shows connection status (Wi-Fi, tunnel), the pairing file, the on-device pairing option on iOS 27+, and **Check connection**, which does a real read through the paired channel. If Wi-Fi or the tunnel is missing, Check connection tells you right away instead of waiting.

![Pairing setup sheet](docs/screenshots/en/pairing-setup.webp)

**Apply silence (paired channel, Step 6 of 7).** ToneZero backs up the originals, then builds and writes the silence at the chosen length to this device's spec. Continue stays disabled until the write succeeds.

![Apply silence, paired channel](docs/screenshots/en/wizard-silence-step.webp)

**Apply silence (direct channel, Step 4 of 5).** Only this route shows the lock card, with **Lock tone files** for after the write. It's off unless you turn it on.

![Apply silence, direct channel, with the lock card](docs/screenshots/en/wizard-silence-step-direct.webp)

**After the write.** The result line says the recording tones were silenced, the backup row confirms the originals are backed up, and the lock choice is still there. The hint at the bottom sends you to the test call on the last step.

![Silence applied, direct channel](docs/screenshots/en/wizard-silence-applied.webp)

**Done (direct channel, Step 5 of 5).** Make a short test call. **Check** is optional and never blocks Finish; in this shot it confirmed the tones are silent, with the loudest peak at −∞ dB.

![Done, checked](docs/screenshots/en/wizard-done-checked.webp)

`docs/screenshots/en/` also holds the system screens for on-device pairing (`developer-mode.webp`, `pair-confirm.webp`) and the remaining English captures (`wizard-detect.webp`, `wizard-pairing-step.webp`, `wizard-silence-wifi-prompt.webp`, `wizard-silence-applied-paired.webp`, `wizard-done.webp`, `backup.webp`, `home-unlocked.webp`). The matching Chinese set in `docs/screenshots/` goes further: it also has the six-dot passcode and pairing-code screens (`passcode-entry.webp`, `pairing-code.webp`), the restore dialog (`home-restore-confirm.webp`), the original-tone home screen (`home-original.webp`), the pairing notification prompt (`pairing-setup-notice.webp`) and the full Settings page (`settings-full.webp`).

### Pairing: those six dots want your unlock passcode

Only needed on the **paired channel**.

1. Tap **Start pairing** in Pairing setup. The button changes to "Waiting for pairing…".
2. Open **Settings › Privacy & Security › Developer Mode › Pair with ToneZero**.
3. It asks for your **unlock passcode** first. Those six dots are your lock-screen code, not a pairing code.
4. Once the device connects, **the 6-digit pairing code shows up in a ToneZero notification**, not in Settings. Type it into the pairing sheet.

> Don't sit on the Settings screen waiting for a code; it never shows up there. On iOS versions below 27 there's no such screen, so make a pairing file on a computer with iloader or idevice_pair and bring it in with **Import pairing file**.

Once paired, open **LocalDevVPN** (tap **Open LocalDevVPN**, then Connect), come back to ToneZero and tap **Check connection**. When it says "Connection works", the paired channel is ready. Keep the tunnel connected the whole time you're using the paired channel; without it, Home and the wizard won't start anything.

### Why a backup is worth having

Backup is optional for silence and restore, but **quick mode (locked-screen silence) needs one**. That path never reads back, so if a write ever went wrong, the backup is the only way to get the originals home. Quick mode also needs one earlier unlocked run, and that run creates the backup on the way.

Tap **Back Up Original Tones** once. After that the button reads **Restore original tone**.

## Everyday use

**Look.** The app stays dark whatever the system is set to: a deep navy background, thin-bordered panels, rounded type, an azure-to-cyan accent taken from the icon, indigo for the paired route and amber for warnings. System sheets, pickers and alerts go dark too. Home runs down the page in this order: the TONEZERO wordmark; the current-channel pill and the **Settings** chip on one row; the status console; the lock block; the locked-screen line; the two action buttons; the **Change log** row; and the **Good to know** card.

**Motion.** None of it is loud. A soft glow sits behind the wordmark, three thin cyan ripples cross the word about every five seconds, and a ring expands from the beacon dot at the start. Buttons stay still apart from a press scale, and the glow at the top of the background slowly brightens and dims. Two short scenes only play when something actually succeeds: writing silence sends two ripples out of the status dial and a small cluster of cyan-white fireflies rises; locking pulls amber fireflies into the lock glyph, while unlocking sends cyan ones outward. With **Reduce Motion** on, all of it stops and the scenes are skipped; the toast still confirms what happened. Settings › System compatibility has a **Motion effects** row ("Full motion" / "Reduced by system") so a still interface doesn't make you think the phone is too old.

| Where | What it tells you |
|---|---|
| **Status console** | A small status line on top (Confirmed, Original, Recheck due…), the large result, the detail with a time, and a small **Check** chip. The tick-ring dial repeats the state as a glyph. |
| **Lock block** | Under the console divider. On the direct channel it reads **Tone files locked** or **Tone files not locked**, with a **Lock now / Unlock** chip and the icon-tile scene; on the paired channel it says **Locking not available on the paired channel**. A warning line reminds you to unlock before uninstalling ToneZero, because a locked tone stays silent and iOS can't rebuild it. |
| **Locked-screen line** | One line: whether a locked-screen run will work right now, with the cache time and file count, or the reason it won't. |
| **Main button** | "Silence recording tone" at first, then "Reapply silence". While it works, a progress layer covers the buttons for at least half a second, so even a fast direct write doesn't just flash. |
| **Second button** | "Back Up Original Tones" when there's no backup, "Restore original tone" once there is. Restore asks first; with locking on, the dialog says the files will be unlocked and stay that way. |
| **Change log** | Time and result of every run, on its own page. |

A success or a check result shows as a short toast at the top and fades after a few seconds. Only failures stay, as a dismissible banner.

Home after a check on the direct channel: "Silenced · confirmed", the tones locked, the reminder to unlock before uninstalling, the locked-screen readiness line between the lock block and the buttons, and the main button now reading "Reapply silence".

![Home after a check](docs/screenshots/en/home-confirmed.webp)

Restoring asks first. If locking is on, the dialog adds that the files will be unlocked and stay unlocked afterwards.

### Reading the status line

| Shows | Means |
|---|---|
| Silenced · confirmed | Written, and a check measured silence |
| Silenced · not confirmed | Written, never checked afterwards |
| Silenced · not confirmed after restart | Same, but the phone has restarted since; that's the usual reason the notice comes back |
| Silence lost | A check found sound again; tap the main button |
| Original tones | Never silenced, or restored |

The status line is a **record**, not a live reading. ToneZero isn't a background service; it only looks when you open it or a Shortcut or Siri calls it.

### The locked-screen line (quick mode)

Quick mode writes the bytes that the last unlocked run generated for this device, in one pass and without reading anything. That's what lets a locked-screen automation finish in about four seconds. Home and Settings › Quick mode show the same line:

- **Green "Locked-screen silence ready · cached 20:03 · 3 files"**: a locked run will work and takes about four seconds. Both a validated cache and a usable original backup exist.
- **Amber "not ready · tap Silence once with the screen unlocked"**: no cache yet. The device has never had a full run, or the cache was deleted.
- **Amber "not ready · the system was updated" / "the system language changed" / "the app's silence generator changed"**: the cache predates tones that iOS has since rebuilt, or predates a newer generator. It's refused rather than risked; one unlocked **Silence** rebuilds it.
- **Amber "not ready · damaged: `<file>`" / "missing `<file>`" / "unreadable"**: the cached copy doesn't match its manifest or is incomplete. One unlocked **Silence** rebuilds it, or **Forget cached silence** in Settings › Quick mode wipes it.
- **Amber "not ready · no usable original backup"**: quick mode never reads back, so without a backup it refuses. One unlocked **Silence** takes care of both the backup and the cache.

Changing the silence length is the only case that fixes itself. Settings › Quick mode puts it this way: "The selected length takes effect the next time silence is applied; the copy used for the lock screen is rebuilt right away." The cache copy is rebuilt on the phone without reading the device or using the tunnel; the tones on the device switch length at the next **Silence**.

A restart doesn't invalidate the cache, since the tone format hasn't changed, so the next locked run after a reboot is still a single write. A system update or a language change does invalidate it.

### Check, restore, change log

- **Check** reads the files back, decodes them into a waveform and measures the peak. At or below −60 dBFS counts as silent. It doesn't compare bytes with what ToneZero wrote, so silence from another tool, or from before a reinstall, passes too. It reports the loudest peak, or every file that still has sound along with its level in dB. "Unable to check" just means nothing could be read this time; the silence may be fine.
- **Restore** puts the backed-up originals back and leaves the files unlocked. If there's no backup it tells you the originals are already in place; changing the system language once (Settings › General › Language & Region) also makes iOS rebuild them.
- **A background write can't confirm itself.** A locked-screen run, or a manual run that reused the cache, only writes and can't read back, so all it can report is "written". The status stays "not confirmed" until you tap **Check** or do a full unlocked Silence.
- **Change log** only lists what ToneZero saw. A missing entry means it wasn't looking then, not that nothing happened.

### Locking the tone files

Locking puts the immutable flag on the tone files, so iOS can't put the originals back, even after a restart. Home and Settings read the lock state back from the files every time instead of keeping a copy of their own.

- **Direct channel only.** The paired channel doesn't support it; Home will say "Locking not available on the paired channel".
- **Off unless you turn it on.** Use **Lock now** in Home's lock block (it asks first) or the switch in Settings › Locking; **Unlock** happens immediately. The switch follows what the device reports, and Settings lists the files that are locked.
- **Writes handle locking for you.** Every write unlocks first, writes, verifies the waveform, then locks again if it was locked before. Restore unlocks and leaves the files unlocked.
- **Unlock before uninstalling.** A locked tone stays silent, and iOS can't rebuild it. If you delete ToneZero while files are locked, they stay silent until you reinstall and unlock. Both the lock block and every lock confirmation say so.
- **Leftover locks are visible.** If files turn up locked after an update or reinstall, Home and Settings show them as locked with an **Unlock now** button.

### Settings

Settings is grouped by what kind of data it holds: channel, silence length, locking, originals, quick mode, logs, system compatibility, and about.

**Channel.** The **Current channel** row is itself a dropdown between **Direct channel** and **Paired channel**. Picking the other one asks for confirmation, then probes it read-only. If the probe fails, you stay on the current channel and the section says why (no pairing file, tunnel not connected, files locked, unexpected reply); a failed paired channel also offers shortcuts to **Pairing setup** and **Loopback settings**. **Detect channel automatically** reopens the wizard to test again. **Pairing setup**, **Loopback settings** and **Share pairing file** only appear while the paired channel is current or before you've chosen one; on the direct channel they're hidden behind a single explanatory line. Outside the paired window, the paired option is greyed out with the reason next to it. The remembered channel lives inside the app, so reinstalling clears it and the first run tests again.

**Silence customisation · experimental.** Three lengths as single-choice cards. The selected length is shared across the app: change it in the wizard and Settings updates immediately, and the quick-mode copy is rebuilt on the spot.

**Locking.** The same switch as Home, the current state, **Unlock now**, and the uninstall warning. Hidden on the paired channel.

**Original Tone Backup.** Opens the backup page with the three originals, their size, duration, peak and backup time (tap a row to preview), **Read system tones**, **Export backup as ZIP** (originals plus the pairing file), and **Browse backup folder**.

**Quick mode.** The locked-screen readiness line, **Browse silence cache folder**, and **Forget cached silence** (asks first; the next unlocked Silence rebuilds it).

**Runtime Log.** **View Log**, **Save log to disk** (off by default; while it's off the log stays in memory and vanishes when the app exits), **Export Log** and **Clear Log**. Exports are named `tonezero-log-<date>-<time>.txt` and have pairing codes redacted.

**System compatibility.** This device and its iOS build; the direct channel's last verdict on this phone (works, not available with the reason, or not tested), with the upstream tested range noted (hotd0g has been tested on iOS 15.0–27.3 RC; ToneZero doesn't gate by version); the paired channel's status on this iOS; and **Motion effects**.

**About & License.** Version, the GPL-3.0 notice, linked credits, the repository and the source URL with a copy button.

Settings top: the Current channel dropdown (set to Direct channel here), and the three silence lengths as single-choice cards below it.

![Settings: channel and silence length](docs/screenshots/en/settings-top.webp)

### Where the files live

| What | Where | Visible in Files? |
|---|---|---|
| Original-tone backup | `Documents/ToneZeroBackups` | Yes: **On My iPhone › ToneZero › ToneZeroBackups** |
| Pairing file, status journal | `Application Support/ToneZero` | No: private to the app, file-protected, excluded from device backups |
| Remembered channel | `Application Support/AccessRoute.json` | No: private to the app |
| Quick-mode cache | `Application Support/ToneZeroSilenceCache` | No: private to the app |

The backup is deliberately visible in Files. It only holds copies of the system tones, and that visibility also gives the direct channel a carrier when iCloud Drive is off. 2.x installs and early 3.0 betas kept pairing and status in Documents; the first launch moves them into the private folder once and leaves the backup where it is. Uninstalling deletes all of it, so export a ZIP first.

## Letting it silence by itself

A restart or a system update can bring the spoken notice back. Rather than tapping every time, let a Shortcut or Siri do it on a schedule or when you plug in.

### Why there is no one-tap import link

Apple removed "Allow Untrusted Shortcuts" back in iOS 15. A `.shortcut` file in a repo just throws an error, and `shortcuts://import-workflow?url=` fails the same way. The only one-tap route left is an iCloud share link, and someone has to create that with their own Apple ID. So what you get here is the **action order** instead. It's quicker to follow than to hunt down a link, and nobody has to hand over an Apple ID.

### The action order

On the direct channel a Shortcut is one action; there's no tunnel to raise:

```
Silence announcement   →  ToneZero
```

On the paired channel you have to raise the tunnel first and close it afterwards:

```
1  Enable LocalDevVPN   →  LocalDevVPN
2  Wait                 →  5 seconds
3  Silence announcement →  ToneZero
4  Show Notification    →  body uses the output of 3 (optional)
5  Wait                 →  3 seconds
6  Disable LocalDevVPN  →  LocalDevVPN
```

Steps 1, 2, 5 and 6 only exist for the paired channel's tunnel. Step 4 is how you see the result in a notification, and the first three decide whether a locked screen can run it at all. There's a screenshot of an actual setup from the 2.1.0 days in `docs/shortcuts/01-actions.jpg`.

- **Step 1 must use LocalDevVPN's own Enable action, not "Open App".** Enable raises the tunnel in the background. "Open App" tries to bring up an interface, and a locked phone refuses with `The request to open … failed`.
- **The 5 seconds in step 2 is cold-start headroom.** Two seconds isn't enough on most phones; step 3 gets refused before anything is written.
- **Leave "Show When Run" off on the silence action**, if your iOS version shows that switch. Turn it on and the action becomes a foreground action, which a locked screen can't run.
- **Step 4 is optional, but keep it.** It shows what step 3 returned. A leading `Success` means it was written; `Failed` is followed by the reason.

Step 5 gives the write three seconds to land before the tunnel closes.

### Step by step (paired channel)

1. Open **Shortcuts** and tap **+**.
2. Tap **Add Action**, search for **LocalDevVPN**, and pick **Enable LocalDevVPN**. If your version only has "Open App", LocalDevVPN is old; Enable shows up after an update. "Open App" won't run on a locked screen.
3. Tap **+**, search for **Wait**, and set it to **5 seconds**.
4. Tap **+**, search for **ToneZero**, and pick **Silence announcement**. Expand the action and check that **Show When Run** is off, if that switch exists on your iOS.
5. Tap **+**, search for **Show Notification**. Clear the body, long-press the field, choose **Insert Variable**, and pick the output of the previous step. You can skip this one.
6. Tap **+**, add **Wait** for **3 seconds**, then search for **LocalDevVPN** and pick **Disable LocalDevVPN**.
7. Name it in the top right, something like "Silence tones", and save.

On the direct channel, do just steps 1 and 4, plus step 5 if you want a notification.

### Attaching it to an automation

1. Shortcuts → **Automation** → **+**.
2. Choose **Time of Day** (06:30 every day, say) or **Charger**.
3. Choose **Run Immediately** and make sure **Ask Before Running** is off; if it's on, a locked screen just posts a prompt and waits for a tap.
4. Either paste the actions directly into the automation (recommended, since there's only one place to edit), or add **Run Shortcut** and point it at the saved Shortcut.
5. To use one flow for two triggers, tap **or** between them while editing and add the second; the actions are shared. Time handles the usual case, charger catches the rest.
6. Done.

### Confirming that it ran

- **Watch the notification.** Step 4 shows what step 3 returned. A leading `Success` means the write went through (about four seconds from cache; a full on-screen run takes longer). `Failed` comes with the reason right after it: no cache yet, tunnel not connected, no backup, or the system refused the write. On the paired channel the tunnel has to be up before the action runs, so the reliable way is a Shortcut that raises it itself.
- **Watch the log.** **Settings › Runtime Log › View Log**. Each run starts with `intent: silence`, and a cached write is logged as `applyCached` with its result.

### Things that trip people up

- **Five seconds still fails (paired channel).** Some phones start colder; try eight. Don't keep stacking waits, though; background execution has its own time limit.
- **A locked run fails with `The request to open … failed`.** The automation contains **Check** or **Restore**, or step 1 uses "Open App", or "Show When Run" is on. Keep only the action that runs in the background.
- **The first run after a restart is 1–5 minutes late.** That's iOS deferring a missed trigger until the device is next active. Set the time a few minutes earlier, or add a second time. The charger trigger isn't affected.
- **A locked run fails after a language change or iOS update.** The cache was invalidated. Unlock, open the app and silence once; it works again from there. Home's locked-screen line says which case you're in.
- **A locked run fails on the paired channel while on cellular.** The tunnel needs Wi-Fi. Add a Wi-Fi condition, or accept that the run will fail away from Wi-Fi.
- **The charger trigger keeps posting notifications.** It runs every time power connects. If that's too much, keep step 4 only in the time automation.

## Saying it to Siri

The three actions are also registered as Siri phrases, one phrase per action:

| Say (in the device's language) | Action | What happens |
|---|---|---|
| "Is ToneZero active?" · 「ToneZero 是否已静音」 | Check announcement | Reads the tones and reports whether they're silent. It has to read, so the app comes to the foreground. |
| "Silence with ToneZero" · 「ToneZero 立即静音」 | Silence announcement | Writes the cached copy in one pass, about four seconds. Runs in the background, so it works with the screen locked. |
| "Restore with ToneZero" · 「ToneZero 还原提示音」 | Restore announcement | Writes the backed-up originals back. It has to read, so the app comes to the foreground. |

What the silence phrase needs:

- **Quick mode ready.** If Home's locked-screen line is amber, the phrase refuses and tells you to open the app and silence once with the screen unlocked.
- **Direct channel: nothing else.** No tunnel, no Wi-Fi, which makes this the one to use from a locked screen.
- **Paired channel: the tunnel must already be connected.** A Siri phrase runs a single action and can't raise LocalDevVPN first. Keep the tunnel up beforehand, or, better, build the Shortcut from the previous section (Enable LocalDevVPN → wait → Silence announcement → …) and add that to Siri: open the Shortcut in Shortcuts, tap **⋯** → **Add to Siri**, and record a phrase. That works on a locked screen on the paired channel too. The built-in "Is ToneZero active?" and "Restore with ToneZero" phrases remain usable whenever the tunnel and pairing are up.

The same three actions sit in the Shortcuts library as **Silence announcement**, **Check announcement** and **Restore announcement**. iOS only shows the Siri phrases and Shortcuts actions for an app installed normally (SideStore, AltStore, Feather). A LiveContainer guest doesn't register them.

## Inside LiveContainer<a id="inside-livecontainer"></a>

A guest app inside LiveContainer never registers with iOS, so **Siri can't see the three phrases and Shortcuts can't see the three actions**. Being a guest brings two more catches:

- **The direct channel probably won't work in a container.** It checks that the signed app identifier equals the Bundle ID `com.tonezero.app`, and a guest runs under the host app's signing identity instead. Expect a signature mismatch. If you have to stay in LiveContainer, use the paired channel, which means pairing, Wi-Fi and the LocalDevVPN tunnel inside the container too.
- **No background automation.** Nothing in a container can be started by a locked-screen automation.

For the full 3.0 feature set (direct channel, quick-mode Shortcuts, Siri phrases), install through SideStore, AltStore or Feather. Inside a container you can only call the app with a link. `tonezero://` works the same as the intents:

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

Use the copy button on each block, or drop the link into a Shortcut's **Open URL** action. These links come with three catches:

- **They always open the app.** A link can't run in the background, so it only works unlocked and the screen jumps.
- **On a locked screen nothing happens.** Measured on a device: the app doesn't launch and nothing lands in the log. That's the system, not a setting.
- **You get no result back.** A container has no return value; you have to look in the app to see how it went.

## When something goes wrong

| Symptom | What to do |
|---|---|
| Home says **Wi-Fi Required** | Paired channel only: connect to Wi-Fi. The tunnel does not work over cellular. |
| Home says **Loopback Tunnel Required**, and Check / Restore / Silence are disabled | Paired channel only: open LocalDevVPN, tap Connect, return to ToneZero. Wi-Fi alone is not enough. |
| Home says the **loopback tunnel is not responding** | Disconnect and reconnect LocalDevVPN, or restart the phone. On an unusual subnet, change the device IP in **Settings › Loopback settings**. |
| The wizard will not continue past **Connect the device** | Both rows must read Connected: Wi-Fi and the loopback tunnel. Turn on the tunnel; if it is already on, reconnect it. The direct channel never shows this step. |
| Pairing setup's **Check connection** says Wi-Fi or the tunnel is missing | The check is working: connect Wi-Fi or LocalDevVPN first, then run Check connection again. |
| The pairing screen sits on six dots or "Waiting for pairing…" with no code | It wants your **unlock passcode**. The pairing code appears in a ToneZero notification afterwards. If it still fails, import a pairing file made on a computer. |
| Home says **The paired channel is not available** | From 27.2 beta 3 Apple has closed AirTraffic, which affects only the paired channel; the tones are left alone. Tap **Re-detect channel** to use the direct channel (no version gate; the probe decides). To restore the originals, change the system language once, or let a passing direct channel restore them. |
| The direct channel fails with a **signature mismatch** | The signed app's application identifier is not `com.tonezero.app`, which is usual with tools that rewrite the Bundle ID. Set the tool to match the provisioning identifier (Signulous: **Match provisioning identifier**), re-sign and reinstall. A wildcard or mismatched identifier is refused before any file is touched. |
| The direct channel says **no carrier** | hotd0g has no FileProvider bookmark to borrow. Turn on iCloud Drive, or make sure **On My iPhone › ToneZero › ToneZeroBackups** is visible in Files (opening the app once creates it), then test again. |
| The direct channel says the **Library refused** or the **service is unavailable / stuck** | The signature matched but `siriactionsd` refused the read or did not respond. Reboot, reopen the app and test again; if it still refuses and this iOS is inside the paired window (18.1 – 27.2 beta 2), switch to the paired channel. |
| The direct channel says a **required original is missing** or **could not be read** | A required tone is absent or unreadable. Change the system language once so iOS rebuilds the tones, then test again. |
| The direct channel test fails, and the wizard goes on to Wi-Fi and pairing | Expected: the direct test did not pass, so the paired channel is the remaining route. If this iOS is outside the paired window too, the wizard ends by saying no channel is available; test again later from Settings. |
| Silence fails, saying a tone could not be read | Silence has to match the original's exact spec, so it won't write blind. Change the system language once and retry. |
| Silence reports success, but not confirmed | A locked-screen run and a cached run only write; they cannot read back. Tap **Check** with the screen unlocked to confirm. |
| The locked-screen line is amber: **not ready · tap Silence once** | No cache yet. Unlock, open ToneZero and run **Silence** once; it also takes the backup. |
| The locked-screen line says **system updated**, **language changed** or **generator changed** | The cache predates the change and is refused. One unlocked **Silence** rebuilds it. |
| The locked-screen line says **damaged / missing / unreadable** | A cached file is broken or gone. One unlocked **Silence** rebuilds it, or clear it with **Forget cached silence** in Settings › Quick mode. |
| The locked-screen line says **no usable original backup** | Quick mode refuses without a backup. One unlocked **Silence** creates both backup and cache. |
| A locked-screen Shortcut failed with "cache unavailable" after a length change | The locked-screen copy is rebuilt on the phone when the length changes, so a length change alone no longer invalidates it. If the line still says not ready, run **Silence** once with the screen unlocked. |
| A locked-screen Silence fails on the paired channel | Wi-Fi and the tunnel must be connected. Build the Shortcut with Enable LocalDevVPN → wait → Silence (see [The action order](#the-action-order)). |
| An automation ran minutes late | The first one after a restart does; iOS defers the trigger until the device is active. Set it a few minutes early, or add a second time. |
| A locked automation fails with `The request to open … failed` | That is **Check** or **Restore**, or step 1 uses "Open App" instead of Enable, or "Show When Run" is on. Keep only the action that runs in the background. |
| The spoken notice came back after a restart | Expected: iOS reinstalls the default tones at boot. Silence once more from the app, a Shortcut or "Silence with ToneZero". With the cache valid it is a single write. |
| The channel was forgotten after reinstalling | The remembered channel lives inside the app. The first run tests again; a pairing file has to be imported again too. |
| Where is the backup? Files cannot find it | **On My iPhone › ToneZero › ToneZeroBackups**. Exporting a ZIP from **Original Tone Backup** is still the safest copy. |
| What to do before uninstalling | Unlock the tone files if they are locked (Home or Settings), then export the ZIP from **Original Tone Backup**; it holds the originals and the pairing file. Uninstalling deletes all of it. |
| The periodic tone still plays during a long recording | It sits on the read-only system volume. Keep recordings under about four minutes. |

## Common questions

**Which channel will my phone use?** Whichever one the wizard's test confirms. It always tries the direct channel first, and if that can read the tones it gets remembered, so you're never asked for pairing, Wi-Fi or a tunnel. You only end up on the paired channel when the direct test fails and this iOS still allows it, or when you pick it yourself. You can test the other one later from Settings › Channel.

**Do I need Wi-Fi or LocalDevVPN?** Not on the direct channel; it doesn't touch the network. On the paired channel, yes, every time: Wi-Fi, the tunnel connected, and the pairing file.

**Does it affect recording?** No. Each silent file matches the original's container, codec (same format where possible), sample rate and channels, and call recording doesn't depend on what's inside those files. By default every tone stays as long as its own original; the two shorter experimental lengths start the recording sooner.

**Can the other party tell?** They no longer hear the spoken "this call is being recorded" notice, so nothing tells them by voice. The countdown beeps, the "dang" and the periodic tone in a long call are unaffected and still audible, so the recording isn't completely silent. Removing the notice is both the feature and the legal risk; see [the first three points](#first-run-five-minutes).

**How do I get the originals back?** With a backup, tap **Restore original tone**. Without one, change the **system language** once (Settings › General › Language & Region) and iOS rebuilds them. If the files are locked, unlock first; restoring does it for you.

**Why do they come back after a restart?** iOS reinstalls the default tones at boot. Silence once more; the cache is still valid, so it's a single write of about four seconds.

**Does updating the app lose anything?** No. Backup, pairing, cache and the remembered channel survive 3.x updates. Upgrades from 2.x are migrated once on first launch, as described in [Upgrading from 2.x](#upgrading-from-2x). Updating iOS or changing the language invalidates the cache and needs one unlocked run.

**Does it work with a free Apple ID or a shared certificate?** Yes, as long as the signed app keeps the identifier `com.tonezero.app`. A free Apple ID, paid developer and Ad-Hoc profiles all work for the direct channel; the check is on the signed identity, not the type of certificate. A tool that writes a different identifier (`app.xxx.yyy`) has to be set to match the provisioning identifier, and then it installs as a new app, so export the backup and pairing file first.

**Is anything private in the log?** The log records device operations, timings and error codes. Pairing codes are redacted on export. By default the log stays in memory and disappears when the app exits, unless "Save log to disk" is on. Nothing is sent anywhere.

**Does locking survive a reinstall?** Yes, that's the point of it. The immutable flag lives on the files, not in the app, so a locked tone stays silent through reinstalls and iOS can't rebuild it. Reinstall ToneZero, unlock from Home or Settings, then restore or re-silence. That's also why locking is off by default and every confirmation reminds you to unlock before uninstalling.

**New phone?** Test the channel and pair again on the new phone; the silence is generated for that device. If you want a copy from the old one, export a ZIP first.

## Limits

- **Only the spoken start/end notice is silenced.** The "du… du… du…" countdown beeps and the "dang" at the start, and the periodic tone during a long recording, come from the read-only system volume. Keep each recording under about four minutes to avoid the recurring tone. [Why](TECHNICAL_DESIGN.md#system-volume-vs-user-domain).
- **A restart or a system language change brings the originals back.** After a restart, silence once, in the app, from a Shortcut or with "Silence with ToneZero". A restart doesn't invalidate the cache, so that run is a single write. A language change or an iOS update does invalidate it, and a locked run is refused until one unlocked run rebuilds the cache.
- **A background run can't prove its own result.** It reports "written", not "confirmed", until a check or an unlocked full run confirms it.
- **A later iOS may close the paired channel.** From 27.2 beta 3 Apple closed AirTraffic; a remembered paired route refuses operations and asks you to re-test. The direct channel doesn't go through AirTraffic, isn't gated by version, and is decided only by the test on the phone. If neither channel works, changing the system language once still makes iOS rebuild the originals.
- **Locking is a one-way door without the app.** A locked tone stays silent through uninstalls and restarts, and iOS can't rebuild it. Unlock before removing ToneZero. Only the direct channel supports locking.
- **LiveContainer is a reduced environment.** No Siri phrases, no Shortcuts actions, no background automation, and the direct channel isn't expected to pass its signature check there.
- **Legal notice.** Once the tones are silenced the other party no longer hears the spoken recording notice. Use this only where the law allows it and the necessary consent exists. The same notice is fixed on Home and on the wizard's welcome step.

## Want the reasoning?

Why quick mode never reads, why a system update forces a rebuild, how each channel reaches the tones, and why the countdown beeps can't be removed: that's all in the [Technical Design](TECHNICAL_DESIGN.md). You don't need it for everyday use.

## License and attribution

ToneZero is released under GPL-3.0; see [LICENSE](LICENSE). It started life as a rework of [AirBeep](https://github.com/LinkPass888/AirBeep) (GPL-3.0) and keeps AirBeep's pairing, loopback-tunnel and container-access pipeline, swapping the fixed bundled silence for silence built from this device's own tones. ToneZero is its own project, not a release of AirBeep, and ships under GPL-3.0 with the original `LICENSE`. It includes the [hotd0g](https://github.com/lostfnm/hotd0g) disclosure-tone access shim via [Facet](https://github.com/huami1314/Facet) (both GPL-3.0; the shim's full source and licence notices come with the app). The `AirliftFFI` native core is built from [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) (MIT, notice in [Vendor/AirCard/LICENSE](Vendor/AirCard/LICENSE)). ToneZero doesn't fork it: every change is an additive patch in [scripts/airlift-read-file.patch](scripts/airlift-read-file.patch), rebuilt from a pinned commit in CI. Dynamic generation of a same-spec silent file on the device is based on [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence). AppIntents, the `tonezero://` URL scheme and the pairing-code notification are adapted from [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS) (MIT; full notice in [Vendor/AirliftSilence-iOS/LICENSE](Vendor/AirliftSilence-iOS/LICENSE)). Full thanks to the AirBeep, hotd0g, Facet, AirCard, AirliftSilence and ios-calltone-silence contributors are in the [Technical Design](TECHNICAL_DESIGN.md#license-and-attribution) and in **Settings › About & License** inside the app.
