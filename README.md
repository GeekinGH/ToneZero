# ToneZero (formerly ToneFit)

> English | [简体中文](README_zh-CN.md)

ToneZero silences the spoken disclosure played at the start and end of iPhone/iPad call recordings — "This call will be recorded" on English devices, "此通话将被录音" on Chinese ones, heard by both sides of the call — tap once, or let a Shortcut do it on a schedule, when charging, when locked, or by voice. Unlike tools that ship one fixed silence file, ToneZero generates silence from the device's own original tone, matching container, sample rate and channels; by default each tone is regenerated at exactly its own original length, and Settings offers two experimental shorter choices for an earlier recording start. iOS can restore the disclosure after a system or language change; a Shortcut puts the silence back automatically. The timer-like "du du du" and the short "dang" at the start, and the recurring timer tone in long calls, live outside the files ToneZero can change and remain audible.

> **Status** — pairing, silence and working call recording have all held at once on a device. Download the unsigned IPA from [Releases](https://github.com/GeekinGH/ToneZero/releases), or add the [source](#install) to your signing tool for updates.

## Contents

- [Features](#features) · [Requirements](#requirements) · [Install](#install)
- [First run: five minutes](#first-run-five-minutes) · [Everyday use](#everyday-use)
- [Letting it silence by itself](#letting-it-silence-by-itself) · [Saying it to Siri](#saying-it-to-siri) · [Inside LiveContainer](#inside-livecontainer)
- [When something goes wrong](#when-something-goes-wrong) · [Common questions](#common-questions) · [Limits](#limits)
- [Want the reasoning?](#want-the-reasoning) · [License and attribution](#license-and-attribution)

## Features

- **Dynamic, same-spec silence**: reads the device's originals and prefers a silent file in the same format; when that is impossible, one that matches container, sample rate and channels. By default each tone is regenerated at exactly its own original length — aligned to the codec's packet grid, with the encoder's priming packet compensated — so nothing is stretched or shortened even though the three tones differ. **Settings › Silence customisation** adds two shorter experimental choices for an earlier recording start: the generator's floor (about 0.04 s) and the fixed bundled files (m4a 0.01 s, each caf 0.02 s), which bypass the generator to go below 0.04 s but do not follow a format change.
- **The originals always have a way back**: the silent file is generated to the original's spec, so call recording keeps working. A backup is optional: with one, restore is a tap; without one, a single system language change makes iOS rebuild the originals.
- **Checked by waveform**: check decodes the files and measures the peak, so silence written by another tool — or before a reinstall — is recognised too.
- **Optional backup and restore**: originals can be copied into the app's Documents folder and written back in one tap. Nothing is blocked when no copy exists.
- **Siri and Shortcuts**: assemble the *Silence announcement* action into a Shortcut and add it to Siri, then ask for it by name. **Silence runs in the background**, so a locked screen, a charger or a schedule can apply it in about four seconds; check and restore read the files, so they still need the foreground. See [letting it silence by itself](#letting-it-silence-by-itself).
- **One line tells you if it is ready**: the home screen says whether a locked run can work right now — when the cache was built, how many files, or why it cannot.
- **The log lives on the phone**: view, copy, share or clear it in the app; it is memory-only by default, and an export is named `tonezero-log-<date>-<time>.txt`.
- **Legal and licence notices inside the app**: the disclaimer, GPLv3 attribution, repository and source URL travel with the app, so a forwarded IPA keeps them.

## Requirements

- **An iPhone or iPad** running **iOS/iPadOS 18.1 – 27.2 beta 2**. 27.2 beta 1 (`24B5084k`) and beta 2 (`24B5089g`) are allowed by build number; from beta 3 (`24B5099f`) onward — including the release `24B119` and 27.2.1 `24B156` — Apple closed the AirTraffic file channel this app depends on: writes outside Media are silently skipped and symlinks can no longer be staged, so ToneZero refuses every device operation there. Older versions in range that were not tested still show only a soft warning and can be allowed for one session.
- **Wi-Fi for every operation** — cellular does not work; all reads and writes go through LocalDevVPN's loopback tunnel.
- **A loopback tunnel**: provided by LocalDevVPN and kept connected. ToneZero does not open it for you.
- **A pairing**: on iOS 27+ pair on the device (Settings › Developer Mode); otherwise generate a pairing file with [iloader](https://github.com/nab138/iloader) or [idevice_pair](https://github.com/jkcoxson/idevice_pair) and import it.
- **A sideloading tool**: SideStore, AltStore, Feather or LiveContainer, signing the unsigned IPA with your own certificate.

## Install

### Option A: add the source (recommended)

Add this URL to the source list in SideStore, AltStore, Feather or LiveContainer:

```
https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
```

ToneZero then appears in your signing tool and shows new releases there. The source file is rewritten by CI after every release.

### Option B: download the IPA

Download the latest `ToneZero-v*-unsigned.ipa` from [Releases](https://github.com/GeekinGH/ToneZero/releases) and sideload it with your own certificate.

The IPA is **unsigned and not on the App Store**; your signing tool re-signs it. The first launch starts a five-step wizard.

> For the extra limits inside a container, see [Inside LiveContainer](#inside-livecontainer).

### Migrating from ToneFit

ToneZero uses a new bundle id (`com.tonezero.app`), so it is a different app from ToneFit (`com.tonefit.app`) and nothing carries over:

1. In the old ToneFit, export a ZIP from **Settings › Pairing & Files › Backup Files** — originals and pairing file.
2. Install ToneZero and import that pairing file in the wizard (or pair again).
3. Change the system language once so iOS rebuilds the tones, then tap **Back Up Original Tones**.
4. Silence → check → make a test call, then delete the old ToneFit.

## First run: five minutes

Three things to know before you start:

- **Only the spoken start/end disclosure is silenced.** "This call will be recorded" (or its local-language equivalent) disappears for both sides. The timer-like "du du du" and the short "dang" at the start, and the recurring timer tone in a long call, sit outside the files ToneZero can change and remain audible. Keep each recording under four minutes to avoid the recurring tone.
- **The other party no longer hears the "this call is being recorded" disclosure.** In some places the law requires that notice; removing it may be illegal. Use this only where it is allowed.
- **Uninstalling or reinstalling ToneZero deletes the backup and the pairing.** Export a ZIP first if you want a copy.

The flow:

1. **Connect to Wi-Fi** and open LocalDevVPN, then tap Connect.
2. **Open ToneZero** and follow the wizard: environment → pairing → silence. Every step can be skipped and resumed from the home screen.
3. **Pair** — the step people get stuck on; see below.
4. **Silence**: tap the main button and let it finish. About 21 seconds the first time; do not leave the app.
5. **Make a test call**: record ten seconds and listen for the spoken "This call will be recorded" at the start. If it is gone, the disclosure is silenced; the "du du du" timer and the "dang" stay by design. This is the only way to confirm what you hear.
6. Back in the app, the status line should read **Silenced**. Tap **Check** if you want to be sure.

### Pairing: those six dots want your unlock passcode

1. In ToneZero tap **Start pairing**; the button changes to "Waiting for pairing…".
2. Open **Settings › Privacy & Security › Developer Mode › Pair with ToneZero**.
3. That screen asks for your **unlock passcode** first — the six dots are the lock screen code, not a pairing code.
4. Only then does the device connect, and **the pairing code appears inside ToneZero** (not in Settings). Type it back into Settings.

> Do not wait for a pairing code on that screen; it never appears there. Below iOS 27 there is no such screen — generate a pairing file on a computer and import it in ToneZero.

### Why a backup is worth having

The backup is optional, but **locked-screen silence requires one**: that path never reads back, so if a write goes wrong the backup is the only way home. Without one it refuses and asks you to silence once in the app.

Tap **Back Up Original Tones** once; the button then becomes **Restore original tone**.

<details>
<summary><b>Screenshot walkthrough of the five-step wizard (15 images, Chinese UI)</b></summary>

Captured on an iPhone (iOS 27.0.1 / ToneZero v2.0.8). Pairing codes and the local IP are redacted. Interface details may shift between versions; the written steps are authoritative.

**Step 1: Welcome.** What the app does, the legal notice, and the "backup is optional, a language change also restores" principle.

![Welcome](docs/screenshots/01-welcome.webp)

**Step 2: Connect the device.** The **Wi-Fi** and **loopback tunnel** rows update themselves; wait for two green ticks, then tap Continue. If the tunnel is down, connect LocalDevVPN first.

![Connect the device](docs/screenshots/02-environment.webp)

**Step 3: Pair this iPhone.** Tap "Open Airlift Settings" to reach the system screen.

![Pairing entry](docs/screenshots/03-pairing-intro.webp)

Tap "Start pairing"; the system asks for the unlock passcode first.

![Start pairing](docs/screenshots/04-start-pairing.webp)

In **Settings › Privacy & Security › Developer Mode**, find "Pair with ToneZero".

![Developer Mode device list](docs/screenshots/05-developer-mode.webp)

Tap it, confirm the dialogue, tap Pair.

![Pair confirmation](docs/screenshots/06-pair-confirm.webp)

Enter the 6-digit unlock passcode.

![Passcode entry](docs/screenshots/07-passcode-entry.webp)

Once accepted, ToneZero shows a **6-digit pairing code** (redacted here) for LocalDevVPN.

![Pairing code](docs/screenshots/08-pairing-code.webp)

Tap "Open LocalDevVPN" and tap Connect there. The two redacted rows are just the local IP used for diagnostics.

![Connect LocalDevVPN](docs/screenshots/09-connect-vpn.webp)

Back in ToneZero, "Airlift ready" means pairing and tunnel are both up.

![Airlift ready](docs/screenshots/10-airlift-ready.webp)

**Step 4: Write the silence.** ToneZero reads the originals, detects their format, generates matching silence, verifies it is actually silent, then writes. The steps show "reading the original tones", "writing silence to the device", "verifying the result". The silence matches the originals by default. **Settings › Silence customisation** offers three choices rather than a slider: **Original length** (each tone regenerated at exactly its own original length, whatever this device ships with — the stock behaviour), **Generated minimum** (0.02 s of input becomes about 0.04 s, two encoder packets — the generator's floor) and **Bundled minimum** (the three fixed files shipped in the app: m4a 0.01 s, each caf 0.02 s, below the generator's floor). iOS starts recording only after the announcement finishes, so the two shorter choices start the recording sooner. Only original length has been confirmed on other devices, so the other two are marked experimental; if a recording fails, choose original length again.

![Writing silence](docs/screenshots/11-silence-step.webp)

Every required original must be readable: the silent file is generated to its codec, sample rate, channels and duration, and a wrong format can break call recording. If a required file cannot be read, nothing is written — change the system language once and retry. The backup is taken along the way and does not decide whether to write.

When it finishes, the screen reads "Recording tone silenced".

![Silence done](docs/screenshots/12-silence-done.webp)

**Step 5: Done.** Make a short call to confirm the spoken recording disclosure is gone and recording still works.

![Finish](docs/screenshots/13-finish.webp)

"Verify tone status" is optional; it reads the three files, decodes them and measures the peak:

> The recording tone on this device is genuinely silent: 3 files checked, loudest peak −∞ dB.

You can also tap Done without it — a failed verification does not block the wizard.

</details>

## Everyday use

The home screen runs top to bottom: title, a three-step indicator (backup → silence → check), any card that needs you, the status card, two buttons, and the change log.

| Where | What it tells you |
|---|---|
| **Status line** | The last recorded result, with a small **Check** on the right. |
| **Main button** | "Silence recording tone", then "Reapply silence" once it has been applied. |
| **Second button** | "Back Up Original Tones" with no backup, "Restore original tone" once there is one. |
| **Locked-screen line** | The bottom line of the status card: whether a locked-screen run can work right now. |
| **Change log** | Time and result of each run. |

### Reading the status line

| Shows | Means |
|---|---|
| Silenced | Written, and a check confirmed it |
| Silenced · unconfirmed | Written, never checked afterwards |
| Silenced · unconfirmed after restart | Same, and the phone restarted since — the usual reason the spoken disclosure comes back |
| Silence lost | A check found sound again; tap the main button |
| Original tones | Never silenced, or restored |

The status line is a **record**, not a live reading. ToneZero is not a background service; it only looks when you open it or a Shortcut calls it.

### What the locked-screen line means

- **Green "Locked-screen silence ready · cached 09:14 · 3 files"**: a locked run will work, about 4 s.
- **Grey "Not ready · silence once with the screen unlocked"**: this device has never produced a cache.
- **Grey "Not ready · system updated" / "system language changed"**: the cache predates the rebuilt tones. Redo it once, unlocked.

### Check, restore, change log

- **Check** reads the files back and measures them. It does not compare bytes against what ToneZero itself wrote, so silence from another tool counts too. It reports how many files and the loudest peak.
- **Restore** writes the backed-up originals back. With no backup it says the originals are already in place — a system language change (Settings › General › Language & Region) also makes iOS rebuild them.
- **Change log** is just a list. A missing entry means it was not observed, not that it did not happen.

### Settings

Settings is ordered by kind of data: the connection that makes writes possible, the originals ToneZero copied, the guided setup, the one experimental control, then diagnostics and the licence.

- **Airlift** — pair again, import a different pairing record, share the current one, or set the loopback address. The pairing file is shared from that screen: it is the one record whose loss means pairing again.
- **Original Tone Backup** — the three originals with size, duration, peak (a healthy one has sound, e.g. −3.5 dB) and backup time; tap a row to preview. "Read system tones" reads what is installed now (needs Wi-Fi, LocalDevVPN and a pairing file); "Export backup as ZIP" packs the originals plus the pairing file. "Browse backup folder" opens the same folder inside the app.
- **Silence customisation · experimental** — three choices, no slider. **Original length** is the default and the untouched behaviour: each tone is regenerated at exactly its own original length, so nothing is shortened and nothing is stretched, even though the three originals differ. **Generated minimum** writes about 0.04 s (two encoder packets) and **Bundled minimum** writes the fixed 0.01 / 0.02 s files. A slider existed in beta builds only, to find out how short a given phone would accept; as a shipping control it was ambiguous, because one number covered three tones of different lengths and said nothing about what it did to each of them. Only original length has been confirmed on other devices; the page marks the other two experimental.
- **Quick mode** — the bytes a locked-screen Shortcut writes, their state, the folder, and a clear that asks first. Choosing a different length or mode rebuilds them on the device straight away — no read, no tunnel — so quick mode and every Shortcut keep working. If a rebuild fails, the next unlocked run redoes it from the originals.

Generated files are compacted before they are written. AVFoundation reserves a `free` block for a file that might grow, which made a 0.02 s silence look like 33 KB when only 49 bytes were audio; dropping the padding (a CAF chunk, or an m4a box with its chunk offsets corrected) brings a tone down to a few hundred bytes. The compacted bytes are decoded again before they are kept, and the padded ones are used if anything does not verify.

![Backup and pairing](docs/screenshots/15-backup-files.webp)

> The folder's real path is printed on the page itself — `/var/mobile/Containers/Data/Application/<UUID>/Documents/ToneZeroBackups` — with a "Copy path" button. The same path is correct for a system install and for a LiveContainer guest, so there is no need to guess which layer the Files app shows. Uninstalling or reinstalling deletes the backup with the app, so export a ZIP to keep a copy elsewhere.

## Letting it silence by itself

A restart or a system update can bring the spoken disclosure back. Rather than tapping every time, let a Shortcut do it on a schedule.

### Why there is no one-tap import link

Apple removed "Allow Untrusted Shortcuts" in iOS 15: a `.shortcut` file in a repository only reports an error, and `shortcuts://import-workflow?url=` fails the same way. The only one-tap route left is an iCloud share link, which a person has to create with their own Apple ID. So what follows is the **action order**: six steps, faster to follow than to hunt for a link, and no one's Apple ID involved.

### The order

```
1  Enable LocalDevVPN   →  LocalDevVPN
2  Wait                 →  5 seconds
3  Silence announcement →  ToneZero
4  Show Notification    →  body uses the output of 3 (optional)
5  Wait                 →  3 seconds
6  Disable LocalDevVPN  →  LocalDevVPN
```

![A device setup: one set of actions shared by a time trigger and a charger trigger](docs/shortcuts/01-actions.jpg)

*A device setup: the time trigger and the charger trigger share one set of actions. Captured on 2.1.0.*

The first three rules decide whether a locked screen works; the fourth decides whether you can see the result:

- **Step 1 uses LocalDevVPN's own Enable action, not "Open App".** Enable raises the channel in the background; "Open App" brings an interface forward, which a locked device refuses with `The request to open … failed`.
- **The 5 seconds in step 2 is cold-start headroom.** Two seconds is not enough on most devices, and step 3 is then refused before anything is written.
- **Step 3 must have "Show When Run" off.** With it on the action becomes a foreground action, and a locked screen cannot run it.
- **Step 4 is optional but worth keeping.** It shows the value step 3 returned: `Success` means it was written, `Failed` is followed by the reason.

Step 5 holds for three seconds so the write lands before the channel closes.

### Step by step

1. Open **Shortcuts** and tap **+**.
2. Tap **Add Action**, search **LocalDevVPN**, and choose **Enable LocalDevVPN**.
   (If your version only offers "Open App", LocalDevVPN is older; Enable appears after an update. A locked run with "Open App" fails.)
3. Tap **+** again, search **Wait**, set it to **5 seconds**.
4. Tap **+** again, search **ToneZero**, and pick **Silence announcement**. Expand the action and make sure **Show When Run** is off.
5. Tap **+** again, search **Show Notification**. Clear the body, long-press the field → **Insert Variable** → the output of the previous step. This step can be skipped.
6. Tap **+** again, add **Wait** for **3 seconds**, then search **LocalDevVPN** and choose **Disable LocalDevVPN**.
7. Name it in the top right — say "Silence tones" — and save.

### Attaching it to an automation

1. Shortcuts → **Automation** → **+**.
2. Choose **Time of Day** (6:30 daily, for example) or **Charger**.
3. Choose **Run Immediately** and make sure **Ask Before Running** is off — with it on, a locked screen just posts a prompt and waits for a tap.
4. The actions can go in either way: paste the six actions straight into the automation (recommended — one place to change), or add **Run Shortcut** and point it at the one you saved.
5. To share one flow between two conditions, tap **or** between the triggers while editing and add the second one; the actions are shared. A time trigger covers the regular case, a charger trigger catches the rest.
6. Done.

### Confirming that it ran

- **Watch the notification**: step 4 shows what step 3 returned. A leading `Success` means the cache path ran, about four seconds; a leading `Failed` is followed by the reason (no cache yet, channel not up, the system refused the write). Without step 4, only the log knows.
- **Watch the log**: ToneZero › Settings › Runtime Log › View Log. Every run starts with `intent: silence`, followed by `silence-fast › cache … + write …`.

### Things that trip people up

- **Five seconds still fails**: some devices start colder; raise it to eight. Do not keep stacking waits — background execution has a time limit of its own.
- **A locked run fails with `The request to open … failed`**: the automation holds **check** or **restore**, or step 1 uses "Open App", or **Show When Run** is on. Keep only the action that runs in the background.
- **The first run after a restart is 1–5 minutes late**: iOS defers a missed trigger until the device is next active. Set the time earlier, or add a second time. The charger trigger is unaffected.
- **A locked run fails after a language change or iOS update**: the cache was invalidated. Unlock, open the app, silence once; then it works again.
- **The charger trigger keeps posting notifications**: it runs every time power connects. If that is too much, keep step 4 only in the time automation.

## Saying it to Siri

ToneZero **registers no Siri phrases of its own**. A phrase can only run one intent, with nowhere to raise LocalDevVPN first, so silence fails whenever the tunnel is down. A Shortcut can do both — so let Siri run your Shortcut.

1. Build the Shortcut from the previous section (Enable LocalDevVPN → wait 5 s → Silence announcement → show notification → wait 3 s → Disable).
2. Open it in Shortcuts, tap **⋯** → **Add to Siri**, and record a phrase you will actually say, e.g. "silence tones".
3. Say it. It works on a locked screen too, because the silence action is a background action.

Why not the app's own phrases:

| | App phrase (removed) | Your Shortcut |
|---|---|---|
| Can it raise the tunnel first | No — a phrase runs a single intent | Yes — Enable LocalDevVPN sits in front |
| Locked screen | Runs, but fails with no tunnel | Runs; tunnel and silence travel together |
| Check / restore | Need the foreground; refused when locked | Fail the same way, but say why |

All three actions are still in the Shortcuts library (**Silence / Check / Restore announcement**) — they simply no longer claim a Siri phrase. Phrases registered by an older version stop responding after the update; record yours again with **Add to Siri**.

## Inside LiveContainer<a id="inside-livecontainer"></a>

A guest inside a container is not registered with iOS, so Shortcuts and Siri **cannot see** the three actions. Use a link to call it instead:

**Silence** (silence the spoken disclosure):

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9zaWxlbmNl
```

**Check** (verify tone status):

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9jaGVjaw%3D%3D
```

**Restore** (restore the original disclosure):

```
livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=dG9uZXplcm86Ly9yZXN0b3Jl
```

Hover any block and use its copy button, or put one in a Shortcut's **Open URL** action to attach it to charging or a schedule; add that Shortcut to Siri and you can trigger it by voice.

Three limits, up front:

- **It always opens the app.** A link cannot run in the background, so it only works unlocked and the screen switches.
- **On a locked screen nothing happens at all.** Measured on a device: the app does not start and the log records nothing. That is the system, not a setting.
- **No result comes back.** There is no return value inside a container; the outcome stays in the app.

## When something goes wrong

| Symptom | What to do |
|---|---|
| The pairing screen sits on six dots or "Waiting for pairing…" with no code | It wants your **unlock passcode**. The code appears in ToneZero afterwards. If it still fails, import a pairing file made on a computer. |
| The home screen asks for Wi-Fi | Connect to Wi-Fi. Every operation needs it; the card clears itself. |
| The home screen asks for the loopback tunnel | Open LocalDevVPN, tap Connect, come back. Wi-Fi alone is not enough. |
| The tunnel does not respond | Disconnect and reconnect LocalDevVPN, or restart the phone. On an unusual subnet, change the device IP in **Settings › Loopback Settings**. |
| The app says this iOS release cannot be used | From 27.2 beta 3 Apple closed the channel; ToneZero refuses every operation and leaves the files alone. To get the originals back, change the system language once. |
| Silence fails, saying a tone could not be read | Silence must match the original's exact spec, so it will not write blind. Change the system language once and retry. |
| Silence reports success without verifying | A locked run and a cached manual run only write; they can only report "written". Tap **Check** with the screen unlocked to confirm. |
| The locked run says the cache is unusable | Open Settings once — the copy is re-lengthened there — or unlock the app and silence once to rebuild it from the originals. The home line says whether it was never built or was invalidated by an update. |
| An automation ran minutes late | The first one after a restart does that; iOS defers the trigger until the device is active. Set it a few minutes early, or add a second time. |
| A locked automation fails with `The request to open … failed` | That is **check** or **restore**, or step 1 uses "Open App" instead of Enable, or **Show When Run** is on. Keep only the action that runs in the background. |
| The spoken disclosure came back after a restart | Expected. Silence once; the cache still works, about 4 s. |
| Where is the backup? Files cannot find it | In the Files app under **On My iPhone › ToneZero › ToneZeroBackups**; inside LiveContainer it is **LiveContainer › Data › Application › <container UUID> › ToneZeroBackups**. Exporting a ZIP is still the safest copy. |
| What to do before uninstalling | Export the ZIP from **Original Tone Backup** — it holds the originals and the pairing file. Uninstalling deletes both. |
| No backup folder inside the container either | Open **Original Tone Backup**: the real path is printed there with a "Copy path" button. In the Files app it is **LiveContainer › Data › Application › <container UUID> › ToneZeroBackups**; the UUID differs per device. |
| The periodic tone still plays during a long recording | It sits on a read-only volume. Keep recordings under four minutes. |

## Common questions

**Does it affect recording?** No. The silent file is generated with the original's codec, sample rate and channels; recording does not depend on what those two files contain. By default each tone is exactly as long as its own original (priming-compensated); the two shorter experimental choices start the recording earlier.

**Can the other party tell?** They no longer hear the spoken "this call is being recorded" disclosure, so they are not told by voice that the call is being recorded. The timer-like "du du du" and the short "dang" at the start (and the recurring timer tone in long calls) are unaffected and may still be audible, so the recording is not completely silent. Removing the spoken notice is both the feature and the legal risk — see [the first three points](#first-run-five-minutes).

**How do I get the originals back?** With a backup, tap **Restore original tone**. Without one, change the **system language** once (Settings › General › Language & Region) and iOS rebuilds them.

**Why do they come back after a restart?** iOS re-installs the default tones at boot. Silence once more — this time about four seconds.

**Does updating the app lose anything?** No: backup, pairing and cache stay. Updating iOS or changing the language does invalidate the cache, so one unlocked run is needed.

**Is anything private in the log?** It records device operations and timings, and pairing codes are redacted on export. It is memory-only by default and disappears when the app exits.

**New phone?** Pair again there; the tones are generated for that device. Export a ZIP from the old one first if you want a copy.

## Limits

- **Only the spoken start/end disclosure is silenced.** The timer-like "du du du" and the short "dang" at the start, and the periodic tone during a long recording, sit on a read-only system volume; keep each recording under four minutes to avoid the recurring tone. [Why](TECHNICAL_DESIGN.md#system-volume-and-user-domain).
- **A restart or a system language change brings the originals back.** After a restart, silence once — in the app, or from a Shortcut on a locked screen. A restart does not invalidate the cache, so that run is a single write (about 4 s); **a language change or an iOS update does invalidate it**, and a locked run is then refused until one unlocked run rebuilds the cache. The first automation after a restart can also run a few minutes late, because iOS defers a missed trigger until the device is next active. ToneZero notices the restart and says so on the home screen.
- **A later iOS may close the file channel.** From iOS 27.2 beta 3 it is closed and ToneZero hard-refuses every device operation; older versions in range that were not tested show only a soft warning and can be allowed for one session.
- **Legal notice.** Once the tones are silenced, the other party no longer hears the spoken recording disclosure. Use this only where the law allows it and the necessary consent exists. The same notice is fixed on the home screen.

## Want the reasoning?

Why the fast path never reads, why a system update forces a rebuild, why reading has to happen in the foreground — that is all in the [Technical Design](TECHNICAL_DESIGN.md). Everyday use does not need it.

## License and attribution

ToneZero is an independent project released under GPL-3.0; see [LICENSE](LICENSE). It incorporates the [hotd0g](https://github.com/lostfnm/hotd0g) disclosure-tone access shim by way of [Facet](https://github.com/huami1314/Facet) (both GPL-3.0; the shim's full source and licence notices ship with the app). The `AirliftFFI` native core is built from [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) (MIT, notice in [Vendor/AirCard/LICENSE](Vendor/AirCard/LICENSE)); ToneZero does not fork it — every change is an additive patch in [scripts/airlift-read-file.patch](scripts/airlift-read-file.patch), rebuilt from a pinned commit in CI. Dynamic generation of a same-spec silent file on the device is based on [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence). AppIntents, the `tonezero://` URL scheme and the pairing-code notification are adapted from [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS) (MIT; full notice in [Vendor/AirliftSilence-iOS/LICENSE](Vendor/AirliftSilence-iOS/LICENSE)). Full thanks to the hotd0g, Facet, AirCard, AirliftSilence and ios-calltone-silence contributors are in the [Technical Design](TECHNICAL_DESIGN.md#license-and-attribution) and in **Settings › About & Licences** inside the app.
