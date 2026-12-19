# ToneZero

> English · [简体中文](README_zh-CN.md)

ToneZero mutes the spoken notice that plays at the start and end of iPhone/iPad call recordings: "This call will be recorded". Once muted, that notice is gone from the recording and neither side of the call hears it. Tap once in the app, or let a Shortcut or Siri do it on a schedule, while charging, or from a locked screen.

> **Status:** 3.0. The unsigned IPA is on [Releases](https://github.com/GeekinGH/ToneZero/releases); add the [source](#install) to SideStore, AltStore or Feather to get updates. Pairing, silencing and a real call recording have all been confirmed together on a real device.

## Contents

- [What it can and can't do](#what-it-can-and-cant-do)
- [Install](#install)
- [First run: the two channels, separately](#first-run-the-two-channels-separately)
- [Everyday use](#everyday-use)
- [Shortcuts](#shortcuts)
- [Siri](#siri)
- [Common questions (A&Q)](#common-questions-aq)
- [License and attribution](#license-and-attribution)

## What it can and can't do

Start with the boundary, so you don't install it and wonder why there's still sound.

**What it mutes:** the spoken start/end notice. Once the copy in the files is gone, neither side of the call hears it.

**What it can't mute**, because these don't come from those files. iOS plays them straight from its read-only system volume:

- the three "du… du… du…" countdown beeps at the start;
- the short "dang" that opens the recording;
- the periodic tone during a long call (keep a single recording under about four minutes to avoid it).

The tones are three files: one AAC `.m4a`, two `.caf` (Opus or PCM depending on device and language). A replacement has to match the original's container, codec, sample rate and channels, or iOS can stop producing the recording at all. Three lengths are available, chosen in the same place in the wizard's step 2 and in Settings:

- **Original length** (default): rebuilt at exactly each tone's own duration, packet-aligned with the encoder priming compensated. Three originals of different lengths stay different lengths.
- **Generated minimum** (about 0.04 s): two packets, the generator's floor.
- **Bundled minimum** (0.01–0.02 s): writes the three fixed silent files shipped in the app (m4a 0.01 s, each caf 0.02 s). Shortest of the three, but fixed bytes won't follow an iOS format change.

The last two are marked experimental, because so far only Original length has been confirmed on other devices. iOS starts recording only after the notice finishes, so the two shorter choices let recording begin sooner. **Check** reads the files back, decodes them into a waveform and measures the peak, so silence written by another tool passes too.

ToneZero isn't a background service: the status line is a snapshot taken when you open it, or when a Shortcut or Siri calls it. A system update or a language change puts the spoken notice back; run it once more and it's quiet again.

> Legal note: once the tones are silenced, the other party no longer hears "this call is being recorded". Some places require that notice by law, and removing it can be illegal. Use ToneZero only where it's allowed and you have the necessary consent. The same note is fixed on Home and on the wizard's welcome step.

## Install

### Add the source (recommended)

Add this URL to the source list in SideStore, AltStore, Feather or LiveContainer:

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

ToneZero then shows up in your signing tool, and new releases appear there. CI updates the source file after every release. There's a standalone introduction to the source in [docs/source-intro.md](docs/source-intro.md).

### Download the IPA

Download the latest `ToneZero-v*-unsigned.ipa` from [Releases](https://github.com/GeekinGH/ToneZero/releases) and sideload it with your own certificate.

The IPA is **unsigned and not on the App Store**; your signing tool re-signs it. First launch opens the wizard: five steps on the direct channel, seven on the paired channel. Every step can be skipped and picked up later from Home. The direct-channel test is read-only: it reads the tones and writes nothing.

> Inside LiveContainer there are extra limits; see [Common questions](#common-questions-aq).

### Signing and the Bundle ID

How you install decides whether you need to touch signing settings at all.

**Installing from the source (SideStore / AltStore / Feather).** These tools sign the IPA with the Bundle ID already inside it, so there is nothing to set: the installed identifier is `com.tonezero.app` automatically. A free Apple ID works too; SideStore and AltStore refresh the seven-day signature for you.

**Signing a downloaded IPA with another tool or certificate.** Most sideloading tools let you set the App ID / Bundle ID / provisioning identifier when you sign. Set it to `com.tonezero.app`. The check accepts that exact ID or a team-prefixed form such as `TEAMID.com.tonezero.app`, and refuses wildcards (`*` or `.*`) and any other ID. The certificate type does not matter: free Apple ID, paid developer and Ad-Hoc all pass, and no Siri entitlement is needed. Some tools rewrite the ID by default, Signulous being the common case: it writes `app.xxx.yyy`. Turn on **Match provisioning identifier** there so the ID stays `com.tonezero.app`.

**How to tell it worked.** The wizard's step-3 direct-channel test reads only and goes by what the device actually does: it connects and reads a tone before it draws any conclusion. A working channel passes even when the signing identifier disagrees (that is the case inside LiveContainer). A signature mismatch is reported only when the XPC connection itself fails while the identifier also disagrees; a failed file read keeps its own reason. Afterwards, Settings › System compatibility shows the Direct channel row with the failure reason, and Settings › Runtime Log › View Log records a signing summary (`appid=`, `bundle=`, `identifiesAs=`, `bundleMatch=`).

A different ID installs a second app: routing, pairing and backups stay in the old app's container, so export a ZIP first. Nothing leaves the app's container unless you export it: no App Group, no iCloud container, no keychain sharing with other apps.

### Upgrading from 2.x

Install 3.0 over 2.x under the same Bundle ID. It's an update, not a second app.

- **Your backup, pairing file and status stay.** On first launch, 3.0 moves the pairing file and status journal out of `Documents` into private `Application Support/ToneZero`. The original-tone backup doesn't move: it's still in `Documents/ToneZeroBackups`, visible in Files.
- **The cached silence keeps working** as long as it still matches this device, so quick mode carries on.
- **The wizard knows it's an upgrade.** When it finds 2.x data it says so on the welcome step, and an existing pairing file can be reused. All that's left is the direct-channel test, the Wi-Fi/tunnel check and applying silence.
- **The chosen channel carries over between 3.x updates**; reinstalling clears it and the first run tests again.

## First run: the two channels, separately

Two channels can reach the tones, but their requirements are completely different. **The wizard first runs a read-only test of the direct channel; if it passes, that route is remembered and never tested again.** Step count follows the route: five on the direct channel, seven on the paired channel. They're covered separately below.

| | Direct channel | Paired channel |
|---|---|---|
| How it reads/writes | Directly, via `siriactionsd` | Over the LocalDevVPN loopback tunnel, via Airlift |
| Requirements | No pairing, tunnel or Wi-Fi; **no iOS version gate**; the on-device test decides | Wi-Fi, a pairing file and the tunnel connected; only iOS/iPadOS 18.1 – 27.2 beta 2 |
| Wizard steps | 5 | 7 |
| File locking | Supported (off by default) | Not supported |
| Shortcut | One action | Six actions, starting with the tunnel |

All screenshots below are from an English device and English interface (iOS 27.0.1). The same screens in Chinese are in [README_zh-CN.md](README_zh-CN.md) (files in `docs/screenshots/`); the English set is in `docs/screenshots/en/`.

### Channel A: direct (5 steps)

1. **Welcome.** What the app does, the legal note, how the originals come back (restore a backup or change the system language), and which sounds stay.

   ![Welcome step](docs/screenshots/en/wizard-welcome.webp)

2. **Choose the silence length.** Original length (default), Generated minimum (about 0.04 s), Bundled minimum (0.01–0.02 s). Explained above.

   ![Silence length step](docs/screenshots/en/wizard-length.webp)

3. **Test the direct channel.** Read-only: it reads the originals and writes nothing. Here the direct channel works and the paired channel's iOS window is still open, so both are offered. Pick **Direct channel** and the Wi-Fi, tunnel and pairing steps drop out, for five steps total.

   ![Direct channel works, both routes offered](docs/screenshots/en/wizard-detect-result.webp)

4. **Apply silence (step 4 of 5).** It backs up the originals first, then builds and writes the silence at the chosen length on the phone. **Only the direct channel has the lock card here**: whether to lock the tone files after the write, off by default.

   ![Apply silence, direct channel, with the lock card](docs/screenshots/en/wizard-silence-step-direct.webp)

   The result line says the tones were silenced, the backup row confirms the originals are backed up, and the bottom hint points to the test call on the last step.

   ![Silence applied](docs/screenshots/en/wizard-silence-applied.webp)

5. **Done (step 5 of 5).** Make a test call of about ten seconds and listen at the start. If "This call will be recorded" is gone, it worked; the "du… du… du…" and the "dang" stay by design. **Check** is optional and never blocks Finish.

   ![Done, checked](docs/screenshots/en/wizard-done-checked.webp)

Back on Home, the status card reads "Silenced" and the main button now says "Reapply silence":

![Home after a check](docs/screenshots/en/home-confirmed.webp)

### Channel B: paired (7 steps)

Steps 1 and 2 are the same as the direct channel (welcome, silence length). After the step-3 test, choosing **Paired channel** brings back the Wi-Fi/tunnel and pairing steps, for seven in total.

1. **Choose the paired channel at the test step:**

   ![Paired channel selected](docs/screenshots/en/wizard-detect-paired.webp)

2. **Connect the device (step 4 of 7, paired only):** both rows must read Connected before Continue lights up: Wi-Fi and the LocalDevVPN loopback tunnel. Open **LocalDevVPN**, tap Connect, then come back; "Connection works" from Pairing setup's **Check connection** means the route is ready. Whatever is missing is named under the status card. **Keep the tunnel connected from this step until you stop using the paired channel.** If it drops, Home and the wizard name what's missing and disable Check, Restore and Silence instead of making you wait for a timeout. The direct channel never shows this step and needs neither.

   ![Connect the device](docs/screenshots/en/wizard-environment.webp)

3. **Pair this iPhone (step 5 of 7):** with a pairing file (imported or made on this iPhone), it's shown and Continue unlocks, then Pairing setup opens.

   ![Pairing file found](docs/screenshots/en/wizard-pairing-found.webp)

   Pairing setup shows connection status (Wi-Fi, tunnel), the pairing file, the on-device pairing option on iOS 27+, and **Check connection**, which does a real read through the paired channel. If Wi-Fi or the tunnel is missing, it says so immediately instead of waiting for a timeout.

   ![Pairing setup sheet](docs/screenshots/en/pairing-setup.webp)

   For on-device pairing, **the six dots want your unlock passcode**, not a pairing code: tap Start pairing in Pairing setup (the button becomes "Waiting for pairing…"), then go to Settings › Privacy & Security › Developer Mode › Pair with ToneZero and enter your lock-screen code. Once it connects, **the 6-digit pairing code appears in a ToneZero notification**, not in Settings. Don't wait on that screen. Below iOS 27 there's no such screen: make a pairing file on a computer with [iloader](https://github.com/nab138/iloader) or [idevice_pair](https://github.com/jkcoxson/idevice_pair) and import it.

   ![Developer Mode pairing entry](docs/screenshots/en/developer-mode.webp)

   ![Confirm pairing](docs/screenshots/en/pair-confirm.webp)

4. **Apply silence (step 6 of 7):** backs up the originals first, then writes the silence at the chosen length to this device's spec. The paired channel's read goes through the tunnel, so a full run measured about 21 seconds on device. Keep ToneZero open.

   ![Apply silence, paired channel](docs/screenshots/en/wizard-silence-step.webp)

5. **Done (step 7 of 7):** make a test call to confirm. The paired channel offers no locking.

   ![Paired channel done](docs/screenshots/en/wizard-done.webp)

## Everyday use

**Look.** The app stays dark whatever the system setting: deep navy background, thin-bordered panels, rounded type, an azure-to-cyan accent from the icon, indigo for the paired route and amber for warnings. Home runs down the page: wordmark, current-channel pill and **Settings** chip, status console, lock block, locked-screen line, two action buttons, **Change log** row, **Good to know** card.

**Motion.** None of it is loud. A soft glow sits behind the wordmark, three thin cyan ripples cross the word about every five seconds, and a ring expands from the beacon dot. Buttons stay still apart from a press scale. Two short scenes play only when something actually succeeds: writing silence sends two ripples out of the status dial and a small cluster of cyan-white fireflies rises; locking pulls amber fireflies into the lock glyph, unlocking sends cyan ones outward. With Reduce Motion on, all of it stops and the scenes are skipped, but a toast still confirms the result. Settings › System compatibility has a **Motion effects** row so a still interface doesn't make you think the phone is too old.

**Status line** has five states:

| Shows | Means |
|---|---|
| Silenced · confirmed | Written, and a check measured silence |
| Silenced · not confirmed | Written, never checked afterwards |
| Silenced · not confirmed after restart | Same, but the phone has restarted since; the usual reason the notice comes back |
| Silence lost | A check found sound again; tap the main button |
| Original tones | Never silenced, or restored |

The status line is a **record**, not a live reading.

**Locked-screen line (quick mode):** the Shortcut action and the Siri silence phrase write the bytes cached by the last unlocked run in one pass, reading nothing, so a locked run finishes in about four seconds. Home and Settings › Quick mode show the same line: green means it will work now (with the cache time and file count), amber gives the reason (no cache, system updated, language changed, generator changed, cache damaged or missing, no usable backup). Most of these need just one unlocked **Silence** to rebuild; a change of silence length is the only case that fixes itself, rebuilding the cache on the phone without reading the device or using the tunnel. A restart doesn't invalidate the cache; a system update or language change does.

**Check / restore / change log:** Check reads the files back, decodes them into a waveform and measures the peak. At or below −60 dBFS counts as silent, so it isn't a byte comparison and silence from another tool passes too. It reports the loudest peak, or every file that still has sound with its level. "Unable to check" just means nothing could be read this time. Restore writes the backed-up originals back and leaves the files unlocked; with no backup it says the originals are already in place, and changing the system language once also makes iOS rebuild them. A locked-screen run or a cached run only writes, so it reports "written" until you tap **Check** or do a full unlocked Silence. The change log only lists what ToneZero saw.

**Locking** (direct channel only, off by default) puts the immutable flag on the tone files, so iOS can't restore the originals, even after a restart. Home and Settings read the lock state back from the files every time. A write unlocks first, writes, verifies the waveform, then locks again if it was locked before; restore unlocks and stays unlocked. **Unlock before uninstalling:** a locked tone stays silent and iOS can't rebuild it. Reinstall and unlock to recover.

**Settings** is grouped by data: channel, silence length, locking, originals, quick mode, logs, system compatibility, about. The **Current channel** row is itself a dropdown between the two channels (switching confirms first, then runs a read-only probe; on failure it stays put and says why). The three silence-length cards are shared with the wizard. You can export a backup ZIP, view the runtime log and check system compatibility here.

![Settings: channel and silence length](docs/screenshots/en/settings-top.webp)

**Where the files live:**

| What | Where | Visible in Files? |
|---|---|---|
| Original-tone backup | `Documents/ToneZeroBackups` | Yes: On My iPhone › ToneZero › ToneZeroBackups |
| Pairing file, status journal | `Application Support/ToneZero` | No, private to the app |
| Remembered channel | `Application Support/AccessRoute.json` | No, private to the app |
| Quick-mode cache | `Application Support/ToneZeroSilenceCache` | No, private to the app |

The backup is deliberately visible in Files: it only holds copies of the system tones, and that visibility also gives the direct channel a carrier when iCloud Drive is off. Uninstalling deletes all of it, so export a ZIP first.

## Shortcuts

A restart or a system update can bring the spoken notice back. Rather than tapping every time, let a Shortcut or Siri do it on a schedule or when you plug in.

First, there's no one-tap import link. Apple removed "Allow Untrusted Shortcuts" in iOS 15: a `.shortcut` file in a repo just errors, and `shortcuts://import-workflow?url=` fails too. The only one-tap route left is an iCloud share link, which someone has to create with their own Apple ID. So here's the **action order** instead: quicker to follow than hunting for a link, and nobody has to hand over an Apple ID.

**Direct channel** needs one action; there's no tunnel to raise:

```
Silence announcement  →  ToneZero
```

**Paired channel** raises the tunnel first and closes it afterwards. Six actions:

```
1  Enable LocalDevVPN  →  LocalDevVPN
2  Wait                 →  5 seconds
3  Silence announcement →  ToneZero
4  Show Notification    →  body uses the output of 3 (optional)
5  Wait                 →  3 seconds
6  Disable LocalDevVPN  →  LocalDevVPN
```

A few points:

- Step 1 must use LocalDevVPN's own **Enable** action, not "Open App". Enable raises the tunnel in the background; "Open App" tries to bring up an interface and a locked phone refuses with `The request to open … failed`.
- The 5 seconds in step 2 is cold-start headroom; two seconds isn't enough on most phones.
- Leave **Show When Run** off on the silence action (if your iOS shows that switch). On, it becomes a foreground action a locked screen can't run.
- Step 4 is optional but worth keeping: a leading `Success` means it was written, `Failed` is followed by the reason.

**Build it (paired channel):** in Shortcuts tap + → Add Action, search LocalDevVPN and pick Enable → add Wait, 5 seconds → search ToneZero and pick Silence announcement (expand and confirm Show When Run is off) → add Show Notification, clear the body, long-press and choose Insert Variable → the previous step's output → add Wait, 3 seconds → add Disable LocalDevVPN → name it and save. **On the direct channel do only the third action**, plus Show Notification if you want a result.

**Attach it to an automation:** Shortcuts › Automation › + → Time of Day (say 06:30 daily) or Charger → choose Run Immediately and make sure Ask Before Running is off (on, a locked screen just posts a prompt) → either paste the actions into the automation (recommended, one place to edit) or add Run Shortcut pointing at the saved Shortcut → to use one flow for two triggers, tap **or** between them while editing and add the second → done.

**Confirm it ran:** watch step 4's notification (`Success` means written (about four seconds from cache, longer for a full on-screen run); `Failed` gives the reason: no cache yet, tunnel not connected, no backup, or the system refused the write), or check Settings › Runtime Log › View Log. Each run starts with `intent: silence`, and a cached write is logged as `applyCached` with its result.

**Things that trip people up:**

- Five seconds still fails (paired): some phones start slower; try eight. Don't keep stacking waits; background execution has its own time limit.
- A locked run reports `The request to open … failed`: the automation contains **Check** or **Restore**, or step 1 uses "Open App", or Show When Run is on. Keep only the background-capable silence action.
- The first run after a restart is 1–5 minutes late: iOS defers a missed trigger until the device is next active. Set the time a few minutes earlier, or add a second. The charger trigger isn't affected.
- A locked run fails after a language change or iOS update: the cache was invalidated. Unlock, open the app and silence once.
- A paired-channel locked run fails on cellular: the tunnel needs Wi-Fi. Add a Wi-Fi condition, or accept the failure away from Wi-Fi.
- The charger trigger keeps posting notifications: it runs on every power connect. Keep step 4 only in the time automation.

## Siri

The three actions are registered as Siri phrases, one phrase per action:

| Say (in the device's language) | Action | What happens |
|---|---|---|
| "Is ToneZero active?" · 「ToneZero 是否已静音」 | Check announcement | Reads the tones and reports whether they're silent. It has to read, so the app comes forward. |
| "Silence with ToneZero" · 「ToneZero 立即静音」 | Silence announcement | Writes the cached bytes in one pass, about four seconds. Runs in the background, so it works locked. |
| "Restore with ToneZero" · 「ToneZero 还原提示音」 | Restore announcement | Writes the backed-up originals back. It has to read, so the app comes forward. |

What the silence phrase needs:

- **Quick mode ready.** If Home's locked-screen line is amber, the phrase refuses and tells you to open the app and silence once unlocked.
- **Direct channel: nothing else.** No tunnel, no Wi-Fi. This is the phrase to use from a locked screen.
- **Paired channel: the tunnel must already be connected.** A phrase runs one action and can't raise LocalDevVPN first. Connect it beforehand, or, better, add the Shortcut from the previous section (Enable LocalDevVPN → wait → Silence announcement → …) to Siri: open it in Shortcuts, tap ⋯ → Add to Siri and record a phrase. That works locked on the paired channel too. The built-in "Is ToneZero active?" and "Restore with ToneZero" phrases stay usable whenever the tunnel and pairing are up.

The same three actions sit in the Shortcuts library as **Silence announcement**, **Check announcement** and **Restore announcement**. iOS only shows the phrases and actions for an app installed normally (SideStore, AltStore, Feather); a LiveContainer guest doesn't register them.

**Settings › Shortcuts & Siri** lists the full phrases for the device language (including the app name), the Shortcuts action names, and copyable LiveContainer URLs for all three actions. Inside LiveContainer only URL forwarding works: the link opens the app, returns no result and cannot run from the lock screen.

## Common questions (A&Q)

**What are the system requirements?** An iPhone or iPad on iOS/iPadOS **18.1 or newer**. Native call recording arrives in 18.1; before that there are no recording tones to silence.

**Any version limit for the paired channel?** Only 27.2 beta 1 (`24B5084k`) and beta 2 (`24B5089g`) are allowed, by build number. From 27.2 beta 3 (`24B5099f`, including 27.2 `24B119`, 27.2.1 `24B156` and later) Apple closed AirTraffic, so the paired channel is out. **The direct channel has no version gate at all**; the on-device test decides from 18.1 up.

**What else does the paired channel need?** Wi-Fi, the LocalDevVPN loopback tunnel and a pairing file. No cellular, and every read/write goes through the tunnel, so connect it first. On iOS 27+ you can pair on the phone itself (Settings › Privacy & Security › Developer Mode › Pair with ToneZero); older systems need a pairing file made on a computer with iloader or idevice_pair and then imported. The direct channel needs none of this.

**Why does the direct channel say "no carrier"?** hotd0g borrows a FileProvider bookmark for its access blob. ToneZero checks its own Documents (the backup folder makes it visible in Files), then iCloud Drive, then any other FileProvider storage it can see. If it reports no carrier, turn on iCloud Drive, or make sure On My iPhone › ToneZero › ToneZeroBackups shows up in Files, then test again.

**What certificate, and can I use a free Apple ID?** Yes, in any signing tool. See [Signing and the Bundle ID](#signing-and-the-bundle-id): from the source there's nothing to set; when you sign the IPA yourself, the ID must stay `com.tonezero.app`, and the check is on that identifier, not the certificate type. A free Apple ID signature lasts seven days; SideStore/AltStore refresh it.

**Which channel will my phone use?** Whatever the wizard's test confirms. It always tries the direct channel first, remembers it if the tones can be read, and never asks you for pairing, Wi-Fi or a tunnel. Only if the direct test fails and this iOS still allows it, or if you pick it, do you end up on the paired channel. You can test the other one later in Settings.

**Do I need Wi-Fi or LocalDevVPN?** Not on the direct channel; it doesn't touch the network. On the paired channel, yes, every time: Wi-Fi, the tunnel connected, and the pairing file.

**Does it affect recording?** No. The silent file matches the original's container, codec (same format where possible), sample rate and channels, and recording doesn't depend on what's inside those files. By default every tone keeps its own length; the two shorter experimental lengths start the recording sooner.

**Can the other party tell?** The spoken "this call is being recorded" notice is gone, so there's no voice warning. The countdown beeps, the "dang" and the periodic tone in a long call are unaffected and still audible, so the recording isn't completely silent. Removing the notice is both the feature and the legal risk; see the boundary at the top.

**How do I get the originals back?** With a backup, tap **Restore original tone**. Without one, change the **system language** once (Settings › General › Language & Region) and iOS rebuilds them. If the files are locked, unlock first; restoring does it for you.

**Why do they come back after a restart?** iOS reinstalls the default tones at boot. Silence once more; the cache is still valid, so it's a single write of about four seconds.

**Does updating the app lose anything?** No. Backup, pairing, cache and the remembered channel survive 3.x updates. The 2.x upgrade is migrated once on first launch. Updating iOS or changing the language invalidates the cache and needs one unlocked run.

**Is anything private in the log?** The log records device operations, timings and error codes, and pairing codes are redacted on export. By default it stays in memory and disappears when the app exits unless "Save log to disk" is on. Nothing is sent anywhere, no account, no analytics.

**Does locking survive a reinstall?** Yes, that's the point. The immutable flag lives on the files, not in the app, so a locked tone stays silent through reinstalls and restarts and iOS can't rebuild it. Reinstall ToneZero, unlock from Home or Settings, then restore or re-silence. That's also why locking is off by default and every confirmation reminds you to unlock before uninstalling.

**New phone?** Test the channel and pair again on the new phone; the silence is generated for that device. To keep a copy from the old one, export a ZIP first.

**Does it work inside LiveContainer?** It's a reduced environment: no Siri phrases, no Shortcuts actions, no background automation. The direct channel is decided by a real on-device probe, not by the signing identifier: a guest reports the host's identifier and a bundle-id mismatch, but if the host's own signature is valid the connect and read succeed and the channel works (verified on device). So try the direct channel first; it is not ruled out by the mismatch warning. The paired channel is an alternative when it genuinely fails, with pairing, Wi-Fi and the tunnel inside the container too. For the full 3.0 feature set, install through SideStore, AltStore or Feather.

**Something else not covered?** See the table below.

| Symptom | What to do |
|---|---|
| Home says **Wi-Fi Required** | Paired channel only: connect to Wi-Fi. The tunnel doesn't work over cellular. |
| Home says **Loopback Tunnel Required** and Check/Restore/Silence are disabled | Paired channel only: open LocalDevVPN, tap Connect, come back. Wi-Fi alone isn't enough. |
| Home says the **loopback tunnel isn't responding** | Disconnect and reconnect LocalDevVPN, or restart the phone. On an unusual subnet, change the device IP in Settings › Loopback settings. |
| The wizard won't continue past **Connect the device** | Both rows must read Connected: Wi-Fi and the tunnel. Turn the tunnel on; if already on, reconnect it. The direct channel has no such step. |
| Pairing setup's **Check connection** says Wi-Fi or the tunnel is missing | The check is working: connect Wi-Fi or LocalDevVPN first, then run it again. |
| The pairing screen sits on six dots or "Waiting for pairing…" | It wants your **unlock passcode**. The pairing code appears in a ToneZero notification afterwards; if it still fails, import a computer-made pairing file. |
| Home says the **paired channel is not available** | From 27.2 beta 3 Apple closed AirTraffic, affecting only the paired channel; the tones are untouched. Tap **Re-detect channel** to use the direct channel (no version gate). To restore the originals, change the system language once or let a passing direct channel do it. |
| The direct channel fails with a **signature mismatch** | The XPC connection failed and the signed identifier isn't `com.tonezero.app`, usual with tools that rewrite the Bundle ID. Set the tool to match the provisioning identifier (Signulous: Match provisioning identifier), re-sign and reinstall. A channel that connects and reads fine is not blocked by a mismatch alone, so this is not expected inside LiveContainer. |
| The direct channel says **no carrier** | Turn on iCloud Drive, or make sure On My iPhone › ToneZero › ToneZeroBackups is visible in Files (opening the app once creates it), then test again. |
| The direct channel says **Library refused** or the **service is unavailable/stuck** | `siriactionsd` refused the read or didn't respond. Reboot, reopen the app and test again; if this iOS is in the paired window (18.1 – 27.2 beta 2), you can switch to the paired channel. |
| The direct channel says a **required original is missing** or **couldn't be read** | Change the system language once so iOS rebuilds the tones, then test again. |
| Silence fails, saying a tone couldn't be read | Silence has to match the original's exact spec, so it won't write blind. Change the system language once and retry. |
| Silence reports success but not confirmed | A locked-screen run and a cached run only write. Tap **Check** unlocked to confirm. |
| The locked-screen line is amber: **not ready · tap Silence once** | No cache yet. Unlock, open ToneZero and run **Silence** once; it also takes the backup. |
| The locked-screen line says **system updated**, **language changed** or **generator changed** | The cache predates the change and is refused. One unlocked **Silence** rebuilds it. |
| The locked-screen line says **damaged / missing / unreadable** | A cached file is broken or gone. One unlocked **Silence** rebuilds it, or clear it in Settings › Quick mode. |
| The locked-screen line says **no usable original backup** | Quick mode refuses without a backup. One unlocked **Silence** creates both backup and cache. |
| A locked Shortcut reports "cache unavailable" after a length change | The locked-screen copy is rebuilt on the phone when the length changes, so a length change alone no longer invalidates it. If the line still says not ready, run **Silence** once unlocked. |
| A paired-channel locked silence fails | Wi-Fi and the tunnel must be connected. Build the Shortcut with Enable LocalDevVPN → wait → Silence (see [Shortcuts](#shortcuts)). |
| An automation ran minutes late | The first one after a restart does; iOS defers the trigger until the device is active. Set it a few minutes early, or add a second time. |
| Uninstalling: what should I do first? | Unlock the tone files if locked (Home or Settings), then export a ZIP from **Original Tone Backup**; it holds the originals and the pairing file. Uninstalling deletes all of it. |

## License and attribution

ToneZero is released under GPL-3.0; see [LICENSE](LICENSE). It started life as a rework of [AirBeep](https://github.com/LinkPass888/AirBeep) (GPL-3.0) and keeps AirBeep's pairing, loopback-tunnel and container-access pipeline, while replacing the fixed bundled silence with silence generated from this device's own tones. ToneZero is its own project, not a release of AirBeep, and ships under GPL-3.0 with the original `LICENSE`. It includes the [hotd0g](https://github.com/lostfnm/hotd0g) disclosure-tone access shim via [Facet](https://github.com/huami1314/Facet) (both GPL-3.0; the shim's full source and licence notices come with the app). The `AirliftFFI` native core is built from [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) (MIT, notice in [Vendor/AirCard/LICENSE](Vendor/AirCard/LICENSE)); ToneZero doesn't fork it; every change is an additive patch in [scripts/airlift-read-file.patch](scripts/airlift-read-file.patch), rebuilt from a pinned commit in CI. Dynamic generation of a same-spec silent file on the device is based on [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence). AppIntents, the `tonezero://` URL scheme and the pairing-code notification are adapted from [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS) (MIT; full notice in [Vendor/AirliftSilence-iOS/LICENSE](Vendor/AirliftSilence-iOS/LICENSE)). Full thanks to all those contributors are in the [Technical Design](TECHNICAL_DESIGN.md#license-and-attribution) and in **Settings › About & License** inside the app.

For the reasoning (why quick mode never reads, why a system update forces a rebuild, how each channel reaches the tones, why the countdown beeps can't be removed), see the [Technical Design](TECHNICAL_DESIGN.md). You don't need it for everyday use.
