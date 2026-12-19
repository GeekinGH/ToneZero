# ToneZero Technical Design

> [README](README.md) | [简体中文](TECHNICAL_DESIGN_zh-CN.md)

Audience: developers and maintainers. This document explains how ToneZero generates silence, reaches system files, keeps originals recoverable and verifies results. For the user-facing steps, see the [README](README.md).

## 1. Background and goals

ToneZero began with a recording that never arrived. AirBeep reported success; on a test call the start tone was gone, but when the tone finished **the recording stopped too and no file was produced**. The silence had been written, but its codec or duration did not match the phone's original tone, so the disclosure-tone sequence the system expects was broken.

A second problem was quieter. AirBeep decided “is it silent?” by comparing a file with its own bundled silence. Silence written by another tool, or written before a cache was cleared, never matched — so an already-silent device reported “the originals are still in place”. The same comparison decided what to back up, so a silent file could be stored as the “original” and a restore would put silence back.

Design goals:

- Never write a “one size fits all” silence file on the normal path.
- Never treat an already-silent file as an original.
- Stop when a required original cannot be read: silence must be generated with the original's spec, and a language change brings the originals back.
- Verify by decoding the waveform, not by byte-comparing against a file the app wrote itself.
- Keep the GPLv3 attribution and legal notice inside the app, not only in the repository.

## 2. Architecture overview

ToneZero keeps AirBeep's on-device pairing / tunnel / container-access pipeline (AirTraffic + Airlift) and replaces the tone core. The main pieces are:

- **Onboarding / home UI** — guided first-run wizard (silence length → direct-channel probe → optional Wi-Fi/tunnel check → optional pairing → apply silence → check), status line with the device's real lock state, primary and secondary actions, transient success toast, persistent failure guidance, change log, and a one-line "can a locked-screen run work" indicator. Settings picks the channel from the current-channel row and hides capability-specific rows.
- **Readiness layer** — Wi-Fi and loopback tunnel checks for the paired channel, the direct-channel probe, stage/progress reporting.
- **Tone service** — backup, silence, restore and check through the remembered channel (direct or paired); two silence paths, chosen by where the app is.
- **Silence cache** — the exact bytes a previous run wrote, kept in `Application Support/ToneZeroSilenceCache`, so a background run can write without reading.
- **Audio engine** — spec detection, silence generation, waveform decode and peak measurement.
- **Backup store** — `Documents/ToneZeroBackups`, visible in Files; pairing records and the status journal live in private `Application Support/ToneZero`.
- **Runtime log** — memory ring buffer, optional disk mirror, in-app viewer and export, PIN redaction.

```mermaid
flowchart TB
    A["① Pair · connect LocalDevVPN<br/>verify by reading a container"] --> B["② Read original tones<br/>save a backup when possible"]
    B --> C["③ Require every required original<br/>a language change rebuilds them"]
    C --> D["④ Generate silence<br/>same format first · same spec fallback"]
    D --> E["⑤ Write the silent tone"]
    E --> F["⑥ Check: read back<br/>and decode waveform"]
    F --> G{"⑦ Peak ≤ −60 dBFS?"}
    G -- yes --> H["Silenced<br/>loudest point is named"]
    G -- no --> I["Still audible<br/>file and dB are named"]
    B -. restore if saved .-> J["Write originals back"]
```

### 2.1 Automation entry points

Shortcuts and `tonezero://` end up in the same place: three separate parameterless intents (check, silence, restore) enter `IntentRunner.run` in `ToneZeroIntents.swift`; the URL scheme calls the model from `HomeView.handleIncomingURL`. Both go through `ToneScreenModel.shared` — the same model, busy guard and operation façade as the on-screen buttons — so an automation and a screen tap can never touch the same files at once, and the preflight (route readiness, paired-channel transport, pairing, system version) exists only once.

`runIntentAction` reads `UIApplication.shared.applicationState` once and routes on it — not on what the caller asked for:

| Action | Where it runs | Why |
|---|---|---|
| Silence | `supportedModes = .background` (iOS 26+); background by default on the iOS 18 floor | With a cache it is one write and no read, so it fits a background budget |
| Check | `openAppWhenRun` + `.foreground` | It reads; a suspended read leaves a tone outside its folder |
| Restore | `openAppWhenRun` + `.foreground` | It reads the current tones before deciding what to write |

**Siri phrases are registered by `ToneZeroShortcuts`.** The 3.0 build restores an `AppShortcutsProvider`: one phrase per intent — `Is \(.applicationName) active?`, `Silence with \(.applicationName)` and `Restore with \(.applicationName)` — localized in `AppShortcuts.strings` (zh-Hans: 「是否已静音」 / 「立即静音」 / 「还原提示音」). Every phrase must carry the application-name token (App Intents rejects one without it), and the three lead with different words with no shared suffix, so Siri can tell them apart without a disambiguation list — the field failure that sank the earlier provider. Settings › Shortcuts & Siri reads the localized values from `AppShortcuts.strings` at runtime and substitutes the app-name token, so it shows the full phrase in the device language. It also lists the three localized Intent titles and builds copyable LiveContainer URLs from `tonezero://` + Base64. The panel only surfaces existing entry points; it changes no Intent, URL handling or device-operation logic.

A phrase fires one intent and nothing else, so it cannot raise LocalDevVPN first. The phrase set therefore pairs with the device-side cache, not with the tunnel: a silence phrase writes cached bytes in one write with no read, so it completes from the lock screen on either channel. Check and restore stay foreground (`openAppWhenRun` + `.foreground`) because they read; on the paired channel they still need Wi-Fi and the loopback tunnel, and when either is missing the operation fails fast with `tunnelDown` (build 64) instead of waiting for the native dial.

What the provider does not change: the three `AppIntent`s sit in the Shortcuts library with or without phrases, existing user-built Shortcuts keep working, and `supportedModes = .background` is what makes a locked-screen silence run possible.

Two constraints survive from the earlier design:

- **Failure is a return value, not a throw.** The value is two lines: `Success` / `Failed`, then the detail. Siri reads the detail only; a Shortcut can post the whole thing, or split on the newline and branch on the status. Throwing would abort the calling Shortcut before its notification, which is usually the entire point of the automation.
- **No intents inside the container.** A LiveContainer guest is not registered with iOS and only receives forwarded URLs, so inside it the entry point is `livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=<Base64>` and no return value comes back. A URL always opens the app, so this route cannot work on a locked screen either — verified on a device: the link does nothing while locked and no `url:` line reaches the log.

**What a background run cannot do** is read. So it writes only what a previous run already produced, and refuses when that is unavailable — see 2.2.

**Timing is not the app's.** A time-of-day automation is evaluated by the system's Shortcuts daemon, which is started lazily after a reboot: the first trigger after a reboot was measured arriving 1–5 minutes late, while ordinary days are punctual. The app is only launched when the trigger fires, and every log begins with `log: process start … at <utc>` followed immediately by `intent: …`, so the gap is provably outside the app.

### 2.2 The silence cache and the fast path

A full silence run is up to seven device round trips: one probe, three reads, one write, three read-backs. A read is the expensive one, because it is a move-out / read / move-back sequence — 21.1 s of a 21.3 s run on a test device, roughly 7 s per file. With the batch-read native library, the three reads (and the three read-backs) collapse into **one** AirTraffic session each, so the full path is four round trips; the point is not the speed-up but shrinking the window in which a disclosure file sits outside its system folder.

**Batch read is one session, one transaction.** `al_exploit_read_files` takes all disclosure paths in one call. Every path must share one parent directory, which is true for the three files in `Greetings/default`. The sync session stages one link plus one target asset per file, sends all `FileComplete` messages, then recovers each file over AFC. A file that was never moved out is reported as an error in its own slot — a missing optional `StartDisclosure.caf` does not fail the others, matching the tolerant semantics of the old per-file reads. If any recovered file cannot be written back, the Rust core writes back **every** byte it recovered in one batch before returning a batch-level error; Swift then repairs all tones from the local backup and never issues a follow-up read that could move another file on top of a missing one. Older native libraries without the symbol are detected with `dlsym` and fall back to the original one-at-a-time reads, so the change is backward-compatible.

The bytes do not change between runs. `SilenceCache` keeps the three files a run wrote, so a later run can write them in **one** round trip:

| Path | Round trips | Measured |
|---|---|---|
| Full (first run, or cache unusable) | 4 | one batch read ~9.2–9.8 s measured on device (three separate reads used to take 21.1 s) |
| Cached write | 1 | 3.8–4.0 s (hash check 39–52 ms, write 3.7–4.0 s) |

Two real problems shape the design:

- **A fixed bundled silence cannot be used.** Silence has to match the original's codec, rate, channels and duration; a mismatched file can disable call recording. The cache is per device and derived from what this device accepted.
- **A cache can go stale underneath the app.** iOS rebuilds the tones on a system update or a language change, and the rebuilt asset may differ in spec.

The validity key is therefore `osBuild` (`kern.osversion`, e.g. `24A446`), the first preferred language, a `generatorVersion` maintained in code, and the manifest format version. The selected length and the silence source (generated or bundled) are recorded too, but they are *repairable* rather than fatal: a mismatch is re-lengthened locally instead of refusing, because it changes no format field — see 3.3. The app's own version is deliberately **not** part of the key: an ordinary update must not force a 21-second foreground run, and changes in the generator are covered by `generatorVersion`.

```mermaid
flowchart TB
    A["Silence intent arrives"] --> B{"App on screen?"}
    B -- yes --> C["Full path can read<br/>use the cache when it matches"]
    C --> D{"Cache ready?"}
    D -- yes --> E["One write · no read<br/>≈4 s"]
    D -- no --> F["Read originals → generate → write → verify<br/>≈21 s, rebuilds the cache"]
    B -- no --> G["Background: never reads"]
    G --> H{"Usable backup?"}
    H -- no --> I["Refuse: silence once in the app"]
    H -- yes --> J{"Cache matches this<br/>OS build · language · generator?"}
    J -- no --> K["Refuse: system updated / language changed"]
    J -- yes --> L["One write · no read-back"]
```

Three gates come before a background write, all local and all free of device round trips:

1. **A usable backup must exist.** The fast path does not read back, so the backup is the only way the originals can be recovered if the write is wrong. "Usable" means every required slot holds a copy that decodes and is *not* silence, because an earlier build once filed silence away as the original. No backup is a refusal, not a fallback to reading.
2. **The environment key must match.** A mismatch means iOS may have rebuilt the tones; the old silence could be the wrong spec. The failure mode is asymmetrical on purpose: a false "needs a rebuild" costs one 21-second foreground run, a false "still fine" can break call recording.
3. **The cached bytes must still hash to the manifest.** Guards against a truncated or edited cache.

A fourth condition — the recorded length and mode agreeing with the current settings — is met *before* these gates rather than checked by them: the cache is regenerated at the selected length on the device, so the answer is "ready", not "the silence length changed".

Any miss is a refusal with a sentence the Shortcut can carry. The one asymmetry worth stating: in the **foreground** a mismatch falls through to the full read (which is also the only way to learn the new format), while in the **background** it refuses — falling back would perform reads in exactly the situation reads are unsafe in.

A cache write never fails a silence that already succeeded on the device: `cacheSilence` logs and returns. A slot without silence aborts the whole save instead of writing a partial cache, because a partial cache would leave one announcement audible and call it success.

Note what the fast path deliberately does **not** verify: it does not read the result back, so it reports "written", not "confirmed". `ToneZeroStatusStore.noteApplied(readBack: false)` records that distinction, and the status line keeps showing *not confirmed* until a Check is run. This is also why the cache never stores or compares the original's hash at write time: `sourceHash` is diagnostic only, since comparing it would need a device read — the one thing a background run cannot do.

### 2.3 The dual channel (3.0)

`Hotd0gAdapter` (direct channel) and `AirliftAdapter` (paired channel) implement the same `ToneAccess` port; the use cases do not know which one is active. The channel-selection step runs inside the setup wizard (and on an explicit Settings action): `ChannelDetection` / `SelectChannel` first ask the direct adapter for a real **connect → read required tones** probe (read-only, nothing written). Only a successful probe selects the direct channel; otherwise the wizard offers the paired channel only when its OS window is open, and the remembered route is what later operations use without probing again.

- **No version-based routing for the direct channel.** The direct adapter has no OS-version gate; the direct route is decided only by its live probe on the device. The version window belongs exclusively to the paired (AirTraffic) channel: iOS/iPadOS 18.1–27.2 beta 2. On newer releases a remembered paired route fails with `pairedChannelClosed` (writes, verify and Shortcuts share the same route guard), while a direct route keeps working whenever its probe succeeds. A failure is named by what the probe observed, not by a version table.
- **Canonical failure codes.** `Hotd0gCallResult.failureReason` forwards the C shim's `reason` field instead of parsing English detail text: `signatureMismatch`, `carrierMissing`, `libraryRefused`, `serviceUnavailable`, `serviceStuck`, `originalMissing`, `readFailed`, `grantDenied`. `ChannelDetection` and `SelectChannel` pass these codes through unchanged; unknown reasons keep a `probeUnavailable:` prefix. The wizard, home screen and Settings map each code to a localized explanation and next step.
- **Readiness is observed, not assumed.** Before each explicit probe `hd_reset_carrier()` clears the carrier cache. A failed carrier lookup is never cached, so fixing iCloud Drive or the Files folder and re-detecting takes effect immediately; a working carrier is cached.
- **Returning from pairing finishes the switch (build 56).** When the paired channel was requested and the pairing sheet closes with a pairing file present while the remembered route is not paired, Settings immediately runs the probe/switch again instead of asking the user to pick the channel a second time. The last direct-channel probe verdict (`ready` or a failure code) is stored in `ToneZeroDirectProbe` so the System compatibility panel can still report what the wizard saw after the remembered route moves to the paired channel; `resetRoute()` clears it.
- **The paired transport is re-seeded before every session (build 55).** The 2.1.6 service wrapper called `NetworkStatus.syncTargetHostsToAirlift()` before every Airlift operation; the 3.0 refactor moved the calls into packages and dropped them, so the Rust core kept its build-time dial targets after the Wi‑Fi subnet or tunnel changed — a paired read then failed before any tunnel log line (observed on a real device when manually switching channels). `AirliftAdapter` now takes a `prepare` hook invoked at the start of every `read` and `write`, and `AppComposition` wires it to `NetworkStatus.syncTargetHostsToAirlift()` (Loopback Settings and Pairing connection check call it too). `AirliftDiagnostics` pipes raw native error strings into the exported app log; `SelectChannel` projects a read-time `ToneError` onto the canonical codes (`tunnelDown`, `needsPairing`, `fileLocked`, `unrecognizedResponse`, `channelPatched`, …) instead of collapsing everything into `readFailed`, and `AirliftCallResult.classify` reserves `channelPatched` for a real patch, using `unrecognizedResponse` for unclassified replies. Settings shows the concrete cause and shortcuts to Pairing setup / Loopback settings.

**Storage layout.** Pairing records (`aircard_pairing.plist`) and the status journal (`ToneZeroStatus.json`) live in the private `Application Support/ToneZero` folder with `completeUntilFirstUserAuthentication` protection and backup exclusion. Only the original-tone backup lives in `Documents/ToneZeroBackups`; it is deliberately exposed in Files (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`, with no `CFBundleDocumentTypes`) because it contains only copies of system tones and because that exposure gives the direct channel a LocalStorage FileProvider carrier when iCloud Drive is off.

**One-time migration.** Both 2.x and the 3.0 betas before build 50 kept pairing and status in `Documents`. On first launch `ToneStorage.migrateLegacyLayoutIfNeeded()` moves `aircard_pairing.plist` / `airlift_pairing.plist` and `ToneZeroStatus.json` into the private folder, removing the Documents copy only after the destination exists (an empty or corrupt source is left alone), and leaves `Documents/ToneZeroBackups` where it is. A `.layout-v3-migrated` marker in the private folder records that migration has run; it is independent of the onboarding flag, so an earlier 3.0 beta whose setup was already finished still gets its files migrated without being forced back through the wizard. Build 50/51 layouts are not migrated separately.

### 2.4 Guided flow and UI state (builds 53–65)

**Wizard is dynamic, not a fixed five-step index.** The steps are welcome → silence length → direct detection → environment (Wi-Fi + loopback tunnel) → pairing → apply silence → check/done. Build 60 puts detection before the environment step: the direct test never needs Wi-Fi or the tunnel, so the environment step is inserted only when the direct test fails and the paired channel is available, or when the user chooses the paired channel in the detection step (including an existing pairing record adopted from 2.x, which checks the tunnel and then skips the pairing page). Progress counts only the steps that apply: five on the direct channel (`welcome, silenceMode, detection, silence, done`), seven when the paired channel is part of the run (`plannedSteps` filters both `.environment` with `usesEnvironmentStep` and `.pairing` with `usesPairingStep`). Going back to detection clears both flags so the plan is recalculated on the next Continue. Back uses a real navigation history, so from the final step it returns to the applied-silence step on the direct route and never lands on the skipped environment or pairing pages. The detection step is read-only; only the **apply silence** step writes, and Continue stays blocked until it succeeds. The final check button is not gated by OS version. If no channel is available, the last page explains that state instead of claiming setup succeeded.

**Wizard choices (build 56).** When the direct probe succeeds and the paired-channel window is open, the detection step shows Direct channel / Paired channel choice cards (direct stays selected by default) so the paired setup flow can be tested without waiting for a direct failure; choosing paired proceeds to the Wi-Fi/tunnel check and then pairing unless a pairing file already exists, in which case it checks the tunnel and adopts the paired channel without re-pairing. The silence step on a lock-capable channel also offers "Lock the tone files after applying silence"; after a successful apply the wizard locks or unlocks the device to match the choice and reports a lock failure inline.

**Settings edits the current channel in place.** The current-channel row is a dropdown selector between Direct channel and Paired channel (mutually exclusive), rather than two extra action rows under "Detect channel automatically". Selecting the other channel asks for confirmation, then probes it read-only; the outcome is shown inline inside the channel section (success fades after a few seconds, failures stay with concrete next steps and a shortcut into pairing setup when that is what is missing). Pairing setup, loopback settings and the share-pairing-file row appear only while the paired channel is current (or before any channel is set); on the direct channel they are hidden with one explanatory footnote. While the paired channel is outside its OS window its menu option is disabled and a note explains why. `ToneOperations` still guards every write, verify, restore and Shortcut entry point: a remembered paired route on a closed release returns `pairedChannelClosed`; a direct route is never rejected by version. Returning from **Pairing setup** with a pairing file present while the remembered route is not paired finishes the pending switch to the paired channel automatically, instead of requiring a second selection. The **System compatibility** panel shows the current device, the last direct-channel on-device verdict (`ToneZeroDirectProbe`: works / not available with its cause / not tested), the upstream tested range for hotd0g (iOS 15.0–27.3 RC, with no version gate in ToneZero and later releases possibly still working), and the paired-channel window; the paired value no longer repeats "Paired channel:" because the row title already says it.

**Home lock status and result feedback.** The hero card always shows the real lock state on the current route with an icon and text: "Tone files locked" / "Tone files not locked" on the direct channel, or "Locking not available on the paired channel". The mirror is refreshed after every operation, including restore (which leaves files unlocked). Success and verification results are a brief toast at the **top** of Home (it was easy to miss at the bottom) that dismisses itself after three seconds, with no OK button; only failures remain as an inline dismissible banner. Notices are not repeated at the top of Settings, and the wizard shows its own results inline after clearing the shared notice. On the direct channel the lock block also carries a warning-icon reminder to unlock before uninstalling (a locked tone stays silent and cannot be rebuilt by iOS) and a **Lock / Unlock** chip that toggles the files right on Home via `ToneScreenModel.setToneLock` (locking asks for confirmation first; both directions show busy feedback and a transient result). The Settings shortcut is a capsule chip in the route strip beside the channel pill. **Progress feedback (build 55):** the busy hint is no longer a banner inserted above the buttons (the direct channel finished so fast it flashed and shifted the layout). It is an overlay on the actions area, and `ToneScreenModel.perform` holds the busy state for a minimum of 550 ms after the work finishes before publishing the result, so the progress fade-in and the hand-over to the updated status card are readable.

**Shared silence-length state and sheet refreshes (build 61).** The chosen silence length is now `ToneScreenModel.silenceMode` (`@Published`, synced from `SilenceDuration.mode` in `refresh()`). Settings no longer keeps its own `selectedMode` `@State`; it reads the published value and calls `selectSilenceMode(_:)`, which persists to `UserDefaults`, publishes immediately and runs `followSettings()`. The wizard calls the same method when leaving the silence-length step and in `finish()`, so a length chosen in a wizard presented from Settings shows there at once — previously Settings kept its old selection until the app restarted, because `onAppear` does not fire again while it sits under a sheet. Closing the wizard or Settings sheets now also re-reads pairing files, export URL, backup/cache and lock flags.

**Apply-silence step progress placement and compact layout (build 62).** The wizard's busy card used to sit between the scroll area and the Back/Continue row; when it appeared it squeezed the ScrollView from below, clipping the Apply silence button so the card looked like it was covering it. `busyCard` now sits under `progress`, directly below "Step 4 of 5", so progress is visible at the top and the button stays intact; the duplicate inline progress rows in the detection and silence stages were removed, and during detection the top card shows "Testing the direct channel…" itself. The silence step is tighter: the stack rhythm drops from 14 to 10 pt, the backup and lock cards use 12 pt padding instead of 18, the lock tile is 28 pt instead of 34, the lock card spacing is 6 pt instead of 12, and the lock hint is now one paragraph (its `\n\n` blank line cost an extra line in both languages). Idle, applied (with "The recording tones were silenced.") and busy states all keep the closing "On the last step you can make a short test call…" hint on screen without scrolling.

**Quick-mode cache mode drift and Home readiness line (build 63).** `AppSilenceCache` used to capture `SilenceCache.configuration` — including the selected silence mode at that moment — once at construction. Switching the length later in Settings (for example Bundled minimum → Original length) made `FollowSilenceSettings` regenerate the cached bytes for the new mode while the manifest was still stamped with the old mode. In that session the manifest still matched the launch-time snapshot, so a Shortcut could still write; after the next launch the live mode no longer matched the manifest, `isReady()` refused every time and the log only showed `applyCached=cacheUnavailable`, until the cache was deleted and rebuilt. `AppSilenceCache` now resolves the configuration on every access, and `FollowSilenceSettings` rebuilds the cache locally from the stored originals (or the app's bundled assets for `.bundled`) when only the mode differs (`silenceSettingChanged`). A missing cache is left for the first full run; system, language, generator or file failures are left for the next device read rather than regenerated from an old backup; failed rebuilds clear the stale cache, and a cache save that fails after a successful device write logs `cacheSaveFailed` and clears the old copy. `applyCachedSilence` records `cacheUnavailable:<cause>` (`silenceSettingChanged`, `systemUpdated`, `damaged:<file>`, …) and the launch line prints `selected=<live mode>, key=<manifest verdict>`, so an exported log shows at once whether the manifest mode matched Settings. Home brings back the locked-screen (quick mode) readiness line on both channels: amber "Locked-screen silence not ready · …" with the specific reason or no-backup case when it cannot write, and a quiet "Locked-screen silence ready · cached …" line when it can. Home and Settings share `quickModeSummary`, which now uses `validatedSummary` to check the cached bytes too, so the UI cannot claim ready while the quick path would refuse; returning from the background re-reads the cache. A successful quick write records the applied mode, and an optional tone missing from the cache no longer fails the whole quick write.

**Paired-channel tunnel preconditions (build 64).** With the paired route selected and LocalDevVPN off, Home showed the amber tunnel banner but still left Check, Silence, Restore and Back up enabled; any tap entered the native transport, which spends its ~18 s dial budget across candidate hosts before reporting `tunnelDown`. `ToneOperations` now takes a live `pairedTransportReady` closure (Wi-Fi plus the loopback tunnel) and refuses paired operations with `tunnelDown` before opening a session; `AppComposition.selectChannel` refuses to switch to the paired route the same way; `ToneScreenModel` refreshes the interface state at the start of `perform`, publishes `pairedTransportBlocked` / `pairedTransportReady` / `pairedTransportMessage`, and Home disables Check, Silence, Restore and Back up while blocked. The wizard holds Continue on "Connect the device" until both status rows are green and shows an amber hint naming the missing one; its Apply silence and Check status buttons follow the same rule. Pairing setup refreshes its rows when the app becomes active again and disables "Check connection" until Wi-Fi and the tunnel are up. The direct route never consults these flags.

**Build 65 (v3.0.1).** The 3.0.1 release build: the same code as beta 64, with the version set to 3.0.1 and the build number to 65; no behaviour change.

**Build 66 (v3.0.2).** Two changes. (1) The direct-channel probe no longer gates on `bundleMismatch` before trying the channel: it runs `resetCarrier` / `connect` / `readOne` first and only consults the signature identifier after a failed connect. The identifier is a diagnostic signal, not a gate — a LiveContainer guest can report a mismatch while `siriactionsd` honours the host's real signature and every read succeeds. A failed read keeps its own reason; 4097 is deliberately not re-detected in Swift (the shim folds it into `serviceUnavailable`, and a GPL verbatim shim must not be edited). See the internal decision record outside the repo. (2) `Manage backup files` and `Manage silence cache` expose the same four actions (back up, import ZIP, delete all, export ZIP) plus per-file share/delete; clearing the cache moved out of Settings into its manager. Cache import accepts only `manifest.json` plus the three known tone names, writes into `TonePaths.cacheDirectory`, and relies on the manifest's OS/language/mode key and per-file hashes so a foreign cache is reported stale and never written to the device. Export is disabled unless a manifest (cache) or an original tone (backup) is present.

**Design docs move with requirements.** Any change to channel rules, wizard steps or screen behavior updates both `README` files, both `TECHNICAL_DESIGN` files and `RELEASE_NOTES.md` in the same change.

**Visual language (builds 54–65).** The UI no longer shares the stock grouped-list look of AirBeep. `ToneDesign.swift` defines a palette taken from the app icon, and build 56 makes its night variant the only one: deep navy canvas and surfaces, electric-azure/cyan signal, indigo for the paired route, amber/danger for caution, rounded typography, hairline-bordered card panels, icon tiles, icon-led hints, and press-responsive buttons (0.97 scale, 0.16 s ease-out, disabled dimming). `ToneDesign.dynamic` always resolves to the dark token; `UIUserInterfaceStyle = Dark` in the Info.plist and `.preferredColorScheme(.dark)` on the root keep system chrome, sheets and alerts dark even when the phone is in light mode. The shared `ToneBackdrop` keeps only a soft azure/cyan top glow (the two hairline arcs from build 54 were removed — they read as screen artefacts). **Motion (builds 57–58):** the Home navigation bar is hidden and the brand mark moved into the page header as `ToneWordmark` — a compact 27 pt TONEZERO (no longer enlarged, per build 58 feedback) with a signal-coloured bloom breathing behind the glyphs on a 4 s cycle, a white-core/cyan-edged highlight (70 % of the word width) that glides across via a task-driven loop about every 3.6 s with a 0.65 s rest at each end, and a beacon dot whose ring expands every 2.4 s. `ToneFireflyBorder` replaces the static bright hairline on `TonePrimaryButton` and filled `ToneChipButton` with a layered trimmed streak — halo (blurred, +3.2 pt), fading tail, white mid streak and a thick white head cap with two shadows — covering 30 % of the perimeter and lapping every 3.2 s (3.0 s on chips); `TonePrimaryButton` also breathes its outer glow between 22 % and 46 % opacity on the same cycle. The top glow of `ToneBackdrop` breathes between 70 % and 100 %. **Scenario scenes (build 58):** `ToneScreenModel` publishes a one-shot `ToneMotionCue` (`.silence` only for real writes — codes `silenced`, `silencedQuick`, `rebuiltAtNewLength`, never “already silent”; `.lock` / `.unlock` on a successful lock toggle). `ToneFireflyRitual` renders the matching Canvas scene in an overlay for the duration of the cue and then removes itself: `.silence` draws two expanding ripples from the dial plus 12 seeded cyan/white fireflies rising with sinusoidal sway for 2.6 s; `.lock` gathers 12 amber fireflies inward on a spiral path into the lock glyph under a contracting ring with a short amber flash; `.unlock` sends 12 cyan fireflies outward under an expanding ring (both 1.6 s). Particle parameters come from a deterministic hash of the index, so no array lives in state and every frame agrees. With `accessibilityReduceMotion` the overlays and the extra motion fall back to a still mark / static sheen / full-strength glow and the scenes do not play at all — the toast alone confirms the action. Home is rebuilt around a status console with a tick-ring dial (`ToneDial`), a status eyebrow (Action needed / Recheck due / Confirmed / Applied / Original / Not started), a lock block with an unlock-before-uninstalling reminder and a direct lock action chip labelled "Lock now" when unlocked and "Unlock" when locked (build 58: the bare state word "Lock" next to "Tone files not locked" read as a contradiction; the confirmation button was renamed to match and the Chinese chip says 上锁), and a "Good to know" notes card whose replacement sentence reads that tones are replaced with silence sized to each original or a shorter length chosen in Settings. The same card, and the fresh-install welcome step, also state the limits restored from 2.x and corrected in build 58: the three “du… du… du…” countdown beeps and the short “dang” at the start of a recording, and the periodic tone during a long call, are played by iOS from the read-only system volume and cannot be removed, with the tip to keep a single recording to roughly 4 minutes or less. The wizard's welcome and finish copy now names the spoken call-recording notice (not "the beeps") as what is silenced, so it no longer contradicts that caveat. The Settings shortcut is a capsule chip in the route strip, matching the channel pill and Check chip. Long Home and Settings notes are split into paragraphs where they make separate points. Settings and the wizard are scroll views of hairline panels rather than `List`/`Form` sections, with radio-card choice rows for the three silence lengths and a segmented progress strip in the wizard. Secondary screens hide the system list background and use the same backdrop and tint. **Build 59 — motion actually runs, and its state is visible.** The travelling firefly never moved in builds 57–58: `ToneFireflyBorder` animated a `phase` state from 0 to 1 and derived each layer's trim through a modulo wrap, so the final trim equalled the initial trim and SwiftUI interpolated between identical values — pixel-diffing simulator frames showed the button region frozen. It is now driven by `TimelineView(.animation(minimumInterval: 1/30))`, which re-evaluates the layers every tick with the phase wrapped per frame, and interval screenshots confirm the head travels around the button edge. To separate "my phone has no motion" from "the system switch is on", Settings › System compatibility gains a "Motion effects" row reading `accessibilityReduceMotion` ("Full motion" / "Reduced by system", the latter amber with a hint naming Settings › Accessibility › Motion › Reduce Motion), and Home logs `motion: system reduceMotion=on|off` once per launch through `UIAccessibility.isReduceMotionEnabled`. **Build 60 — calmer wordmark motion, still buttons, wizard order.** The wordmark's highlight used to stop around the middle of the word (builds 57–59): `.overlay` masked the moving gradient directly, so the mask text was centred on the 70 %-wide moving band instead of on the word itself. `ToneWordmark` now draws a seamless repeating tide of three thin cyan-edged crests (`ripplePattern`: clear → signalBright → white → signalBright → clear, tiled twice) driven per frame by `TimelineView` (`minimumInterval: 1/30`, 5.2 s per lap) inside a fixed-width container that is clipped, then masked by the wordmark text at the word's exact width (`mask(alignment: .leading)`), so the crests light every letter including the final O. The base letter gradient was dimmed (ink 0.66 → 0.40) so the crests read as light moving across the word. The rotating `ToneFireflyBorder` was removed from `TonePrimaryButton` and filled `ToneChipButton` (it spun too fast and its head was too thick, reading as a spinning lamp): both restored to a still white hairline and steady shadow, with only the press scale for feedback. `ToneFireflyBorder` is deleted; the one-shot silence/lock/unlock scenes in `ToneFireflyRitual` remain. The wizard now tests the direct channel first and shows the environment step only for the paired route (see 2.4); its hint reads that the direct channel needs no Wi-Fi or tunnel and skips the step. **Build 61 — alignment and copy cleanup.** Home's Change log card used `ToneCard`'s 18 pt padding and stood 70 pt tall, noticeably taller than the 56 / 52 pt action buttons. `ToneCard` gained a `padding` parameter; the Change log card uses 11 pt around the 34 pt row = 56 pt, and `ToneSecondaryButton` was raised from 52 to 56 pt so the primary button, secondary button and log card share one height. Settings › System compatibility paired status reads “In range — supported” without a trailing full stop. The Reduce Motion hint no longer refers to the removed firefly button edge. Copy and icon updates are localized in both catalogs (584 keys each). **Build 62 — progress card and layout on the silence step.** The wizard busy card moved from below the scroll area to directly under the step indicator ("Step 4 of 5"), so it no longer squeezes the ScrollView or covers the Apply silence button; duplicate inline progress rows on the detection and silence steps were removed. The silence step tightens its spacing (14 → 10 pt), backup and lock card padding (18 → 12 pt), lock tile (34 → 28 pt) and lock-card spacing (12 → 6 pt); the lock hint loses its blank line and becomes a single paragraph, keeping the closing test-call hint fully visible in idle, applied and busy states. **Build 63 — quick-mode cache and Home readiness.** The cache configuration is resolved per access instead of snapshotted at launch; `FollowSilenceSettings` rebuilds locally on `silenceSettingChanged` from backup originals or bundled assets and leaves other invalid states for the next device read; `applyCachedSilence` logs why it refused, the launch line includes `selected=` and `key=`; Home shows the locked-screen readiness line again, sharing `quickModeSummary` with Settings and validating cached bytes; quick writes record the applied mode and tolerate an optional tone missing from the cache.

## 3. Audio processing

### 3.1 Why the format matters

**What is actually silenced.** The three files below carry the spoken disclosure — "This call will be recorded" on English devices, "此通话将被录音" on Chinese ones — heard by both sides of the call at the start and end of recording. They do **not** carry the timer-like "du du du" and the short "dang" at the start, nor the recurring timer tone in a long call; those live on the sealed system volume and remain audible. The rest of this document calls the three files "tones" as a technical shorthand; the audible effect is the removal of the spoken disclosure only.

The tones are not all the same kind of audio:

- **Start tone** (`StartDisclosureWithTone.m4a`) — AAC in an M4A container.
- **Stop tone** (`StopDisclosure.caf`) — commonly an Opus CAF in Chinese assets; some English voice packs use an LPCM CAF instead.
- **Spoken-start variant** (`StartDisclosure.caf`) — an LPCM CAF has been seen in English assets.

AirBeep writes a fixed bundled file, which breaks when the device uses a different codec or length. The dynamic approach comes from [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence): its `静音件生成.sh` reads the original's codec, sample rate, channels and duration, generates matching silence and verifies it. Its README covers `StopDisclosure.caf` and `StartDisclosureWithTone.m4a`, with an actual call confirming the tones are gone. Its [issue 2](https://github.com/jiutinglifeng/ios-calltone-silence/issues/2) goes further: an Opus CAF original accepted a PCM s16le CAF silence file, even though the file grew from 43,139 to 157,569 bytes, and recording still worked.

ToneZero's rule is therefore: **same format first, same spec as the fallback. Bytes and codec may differ; the spec must match.** ToneZero extends that idea to the third `StartDisclosure.caf` and requires every required original to be readable before writing.

### 3.2 Spec detection and silence generation

The audio engine uses iOS system audio APIs to read each original and detect:

- container type and extension,
- codec,
- sample rate,
- channel count,
- frames / duration.

Silence generation is a three-step chain:

1. **Same format.** Opus CAF in, Opus CAF out; AAC M4A in, AAC M4A out; LPCM CAF in, all-zero samples with the original ASBD. Encoding parameters are preserved where possible.
2. **Same-spec fallback.** If that codec cannot be encoded here, keep the container and extension and generate silence with the same sample rate, channels and duration. `.caf` uses LPCM s16 CAF; `.m4a` uses AAC M4A. This is the path issue 2 validated.
3. **Neither works.** No data is returned, so nothing can be written. The error names the original spec and both failure reasons, and asks the user to file an issue with the log.

Every generated file is re-probed and checked: sample rate, channels and duration, plus a decoded-waveform peak test. The duration check compares against the **target** length — the tone's own original under `original`, 0.02 s under `generated`, the fixed file's length under `bundled` — with lossy codecs allowed one packet of tolerance. If any check fails, that path is treated as failed and the chain continues. The normal write path never uses a bundled fixed file; the bundled silence assets are a last-resort fallback only.

### 3.3 Length and recording safety

Length is not a free number in a release; it is one of three choices. `original` is the default and the untouched behaviour: each tone is regenerated at exactly its own original length, so nothing is shortened or stretched even though the three originals differ. `generated` writes the 0.02 s encoder floor (about 0.04 s), and `bundled` ("Bundled minimum" in Settings) writes the fixed files shipped in the app. A continuous slider existed in beta builds only, to find out how short a given phone accepts; as a shipping control it was ambiguous, because a value just under the longest original means something different for each of the three tones. Shortening is safe because iOS starts a call recording only after the disclosure announcement finishes — confirmed on device. What protects recording is **spec equality**, not byte equality: the codec is preserved when possible, and when it has to change, rate and channels still have to match and the result must decode as silence.

**Length is aligned to the codec's packet grid, with priming compensated.** Opus and AAC both emit one priming packet beyond the frames fed to the encoder (one Opus packet is 20 ms, one AAC packet 23.2 ms) — the source of the earlier "1 second requested, 1.02 seconds written" mismatch. The generator converts the target length into a target packet count and feeds `target − 1` packets of input, so the written file equals the target exactly: Opus on its 20 ms grid, AAC rounded to the nearest packet with at most half a packet of error (measured: 1.800 s becomes 1.810 s on AAC, while 1.460 s and 1.780 s are exact on Opus). Because `original` passes each tone's own length, equal length is per-tone and exact in packet counts — the short tones are not stretched toward the longest.

Very short lengths are device-dependent. 0.02 s of input writes about 0.04 s (two packets, the generator's floor); the bundled assets go below that floor. Only `original` has been confirmed on devices other than the one it was developed on, so `generated` and `bundled` are marked experimental in Settings and each carries a visible warning.

**Generated files are compacted before they are written.** `AVAudioFile` reserves room for a file that might grow — a CAF `free` chunk of 32 KB, an MP4 `free` box of 56 KB — and never returns it. A 0.02 s silence therefore came out at 32,774 bytes of which 49 were audio, and the m4a at 57,404 bytes of which 68 were audio: size looked unrelated to length, the cache held ~40 KB per tone, and the exported ZIP carried it too. `SilenceCompactor` drops the padding — a CAF chunk is simply omitted, an MP4 box is removed and every `stco`/`co64` entry is reduced by its size (the sample tables hold absolute offsets, so a `free` box before `mdat` shifts them) — and the compacted bytes are decoded and re-verified before they are kept. A tone is now 152 bytes at 0.04 s and 504 bytes at 1.8 s (Opus), 621 / 1,253 bytes (AAC). Nothing about the audio changes: no packet is decoded or re-encoded, and the original padded bytes are used whenever the container does not parse the way the compactor expects. The cache key is unaffected, so no existing cache is invalidated — old padded copies keep working and are replaced the next time a tone is generated or re-lengthened.

**Changing the choice no longer makes the cache unusable.** The selected mode is part of the cache key, but a mismatch is repaired instead of reported: the manifest records each tone's own original length, and switching between `original`, `generated` and `bundled` rebuilds the cached bytes on the device. That works because generation uses its input **only as a format template** — every sample it encodes is zero — so the cached file stands in for the original with no device read, no tunnel and no foreground run. Before this, a change turned quick mode and every Shortcut into "the silence length changed" until the user silenced again with the screen open, which made the one setting that saves recording time the one setting that broke automation. A rebuild is verified before it is kept (format, rate, channels, decoded waveform silent, length within 0.15 s of the per-tone target) and a failure leaves the previous cache untouched, so the next unlocked run rebuilds it from the originals. A manifest written by a slider-era build records no mode and is therefore rebuilt once on the device; anything a rebuild cannot account for — a system update, a language change, a new generator — still invalidates the cache outright.

**Bundled minimum (bypassing the generator).** On-device generation always emits one extra priming packet, so a single-packet file cannot come out of the generator. Bundled minimum writes three bundled static assets straight to the device: the m4a is AAC 44.1 kHz/mono with a 0.01 s container duration (decoded still one 23.2 ms frame); the two caf files are Opus 48 kHz/mono at one 0.02 s packet each. These are pre-generated, byte-fixed resources that never pass through AudioConverter. The price of going below 0.04 s is a **fixed spec**: they match the current originals, but will not follow if iOS rebuilds them with a different codec, so the mode is an explicit experimental opt-in. The selected mode is recorded in the cache manifest (generatorVersion 3) and the cached bytes are rebuilt for the chosen mode on the device, so a locked run always writes the mode the user selected; on an already-silent device a byte-level comparison — not duration — decides whether the device needs rewriting, so a mode switch always takes effect. All three write paths (foreground, cached quick mode, locked-screen Shortcut) share the same bytes and behave identically.

## 4. ToneZero vs AirBeep

The two pipelines differ in where the silence comes from, and that difference
drives every other row below. The step-by-step flow itself is in the
architecture diagram above and is not repeated here.

| | AirBeep | ToneZero |
|---|---|---|
| Silence source | Fixed files in app bundle (`*.caf` / `*.m4a`) | Generated on the device from the original tone, following the approach validated by ios-calltone-silence |
| Format detection | None | Detects codec, sample rate, channels, frames at runtime |
| Duration | Fixed by the bundled file | Follows the originals by default, adjustable 0.02 s to the device's longest original; priming-compensated for exact equal length |
| Languages / OS versions | Needs a silence file for each known asset | Same format first; same-spec fallback when that codec cannot be rebuilt |
| No silence can be generated | Still writes the bundled file | Writes nothing, reports both failure reasons and asks for an issue |
| Write safety | Backup, then write | Silence is generated from every required original; a backup is saved on the way but never gates the write |
| What counts as an “original” | Whatever could be read is stored | Only a file with an audible waveform is stored; a silent file is never filed as one |
| Recognizing “already silent” | Compares against the bundled files | Decodes the waveform and measures the peak; ≤ −60 dBFS is silent |
| Files that cannot be decoded | Not distinguished | Reported as unmeasured — never as silence |
| Read-back after writing | Not verified | Bytes equal, or waveform silent, both count as written |
| Result of one check | Yes / no | Silenced (with the loudest point) · still audible (names file and dB) · partly confirmed · could not check |
| Call recording | Can stop working when a fixed file does not match | Protected by spec equality and post-generation waveform checks; codec may change, spec may not |
| Pairing / tunnel / file access | AirTraffic + Airlift | Same pipeline, retained from AirBeep |
| Backup & restore | Automatic backup, one-tap restore | Optional: one-tap restore when a copy exists, otherwise a system language change |

## 5. File access and network readiness

### 5.1 Tone files

ToneZero requests scoped container access for:

- `/var/mobile/Library/CallServices/Greetings/default/StartDisclosureWithTone.m4a`
- `/var/mobile/Library/CallServices/Greetings/default/StartDisclosure.caf` (not shipped on every iOS release — skipped when absent)
- `/var/mobile/Library/CallServices/Greetings/default/StopDisclosure.caf`

<a id="system-volume-vs-user-domain"></a>

### 5.2 System volume vs user domain

The timer-like "du du du" and the short "dang" at the start of a recording, and the periodic reminder in a long call (`recurringDisclosureTwinkle.caf`), are hardcoded at `/System/Library/PrivateFrameworks/TelephonyUtilities.framework/` on the sealed, root-owned, boot-verified system volume. The files ToneZero can silence live in `/var/mobile/Library/CallServices/Greetings/default/` (the user domain).

These are different volumes. Sandbox escapes such as Airlift can only write the user domain, never the system volume. This is outside the exploit's reach, not a permission or path problem; bypassing it would mean modifying an integrity-protected file, an entirely different attack surface.

**Result:** even after the spoken start/stop disclosure is silenced, the "du du du" timer and the "dang" at the start still sound, and the periodic reminder still sounds during long calls. The only reliable workaround today is to record in segments shorter than four minutes.

### 5.3 Wi-Fi and loopback tunnel

Only the paired channel (AirTraffic) reaches the device through the loopback tunnel; the direct channel never needs Wi-Fi or the tunnel. LocalDevVPN does not work over cellular.

Readiness comes from the interface table alone (`getifaddrs`) — no route probe, no timed connection test, no background monitor:

- **Wi-Fi**: `en0` is up and carries either an IPv4 address or a non-link-local IPv6 address (anything not `fe80::/10`). An IPv6-only network therefore still counts as online.
- **Tunnel interface**: a `utun` / `ipsec` / `tap` / `ppp` interface that is up and carries an IPv4 address. The system's own `utun` helpers usually hold only link-local IPv6, so they are not mistaken for the loopback tunnel.

`ToneScreenModel.updateNetwork()` maps those two booleans to `.noWiFi`, `.noTunnel` or `.unknown` and clears `.tunnelUnreachable` when the interface set changes. The state is re-read when Home appears or returns to the foreground (`scenePhase == .active`), when the wizard's environment step appears, when PairingView appears or becomes active again, and at the start of every operation — `perform` and the `ToneOperations` façade read the live `NetworkStatus` again, so a stale published value cannot start a session.

**Build 64 gates the paired channel on that state before any native dial.** With route `.airlift` and Wi-Fi or the tunnel missing, Home's banner names the missing item and Check, Silence, Restore and Back up are disabled; `ToneScreenModel.perform`, `ToneOperations.usableAccess()` / `routeFailureCode()` and `AppComposition.selectChannel` all return `tunnelDown` immediately (a channel switch reports `.probeFailed` with the same code). Without the guard the native `idevice_ffi` tunnel provider tries up to seven candidate hosts over six rounds inside an ~18 s dial budget before reporting `tunnelDown` — that wait was the user-visible bug.

The setup wizard's environment step reads the same two interface signals, shows an amber hint naming whichever is missing and holds Continue back until both are true; its silence and check steps disable their device buttons with the same hint while the paired transport is blocked. The step deliberately has no manual check button: pairing happens in the next step, so a probe started here could only ever answer "not paired yet". PairingView's "Check connection" follows the same rule — disabled while either row is missing, re-reading the interface table first and returning the hint text instead of starting the RSD container lookup.

### 5.4 Custom target

The `AIRLIFT_TARGET_HOST` build setting chooses the loopback target; the default is `10.7.0.1`. The native library is configured once at startup, so setup checks and tone operations use the same target.

To change it, first rebuild the patched native library with `scripts/build-airlift-xcframework.sh`, then build Release with `DEVELOPMENT_TEAM=<team> AIRLIFT_TARGET_HOST=<peer IP>`.

On iOS 26.4 and later, legacy Lockdown loopback connections also depend on the physical Wi-Fi subnet. Configure both LocalDevVPN addresses for the actual network, check for address conflicts, and use precise routes rather than changing an existing proxy configuration. Reconfigure after changing Wi-Fi subnets. Target selection alone does not guarantee system-file access or successful tone replacement.

<a id="patched-releases"></a>

### 5.5 iOS 27.2 beta 3 and later: Apple closed the paired (AirTraffic) channel

Airlift can write outside Media because of three chained moves: a **relative symlink** goes into the archive, the first Book move lands it under Media (where the same relative path now points at the real directory), the second move sends the payload through that link to a place outside Media, and the third brings the file back for AFC to read. The destination check only compares the string prefix `/var/mobile/Media/`; it does not resolve what a link points at.

**iOS 27.2 beta 1 (24B5084k) and beta 2 (24B5089g) still work.** From beta 3 (24B5099f) on, both halves are closed, independently. Final 27.2 (24B119) and 27.2.1 (24B156) are affected too:

- `com.apple.streaming_zip_conduit` requires a link to **resolve inside the extraction root**: `../../../var/mobile/...` is materialised as a plain directory, absolute targets are rejected outright, and a root-level entry gets no parent traversal at all. `MAKE_LINK` returns not-supported on both `afc` and `house_arrest`, so a link cannot be created directly either.
- The destination is standardised and then prefix-checked, and anything resolving outside Media **returns without moving and without an error**.

Both halves hurt the paired channel:

- **Writes**: silence, restore, and the write-back that follows a read all use that link channel. Worse, `ATHostConnectionSendAssetCompleted` carries no per-asset result, so a caller that only checks for errors is told the write succeeded. The failure is silent.
- **Reads**: a read is move-out, read, write-back. The move out uses a different gap (the source path accepts `..`). If that still works the file is left sitting in Media with the write-back impossible; if it no longer works, a failure partway through can still leave a moved file behind. Either way a tone is at risk.

**This patch affects only the paired channel.** The direct channel (hotd0g) goes through `siriactionsd`, not AirTraffic, so it has no OS-version gate: on 27.2 beta 3 and later it is still usable whenever the on-device probe succeeds (public hotd0g reporting covers current releases including 27.3 and later betas). `SystemCompatibility.support` therefore describes the **paired-channel window only** (`.supported` for 18.1–27.2 beta 2, `.patched` from 27.2 beta 3, `.knownUnsupported` before 18.1). The decision uses the build (`kern.osversion`): only an exact match of `24B5084k` (beta 1) or `24B5089g` (beta 2) opens the paired window in 27.2. Consequences:

- A remembered **paired** route on a closed release is rejected with `pairedChannelClosed` before any device session starts — writes, restore, verify, lock refresh and Shortcuts all go through the same route guard. The home screen shows a paired-channel warning only when that route is remembered, Settings disables the paired option, and the wizard does not offer pairing when `needsAirliftSetup` is false. Files are left untouched.
- A remembered **direct** route is never blocked by a version verdict; its own failure codes (`signatureMismatch`, `carrierMissing`, etc.) explain what happened instead.

**Recovery paths:** changing the system language once (Settings › General › Language & Region) makes iOS rebuild the tone files without any exploit, so it still works on a closed paired release. If the direct channel's probe passes, ToneZero's normal restore also works there.

Evidence: upstream [airlift #11](https://github.com/0xjohnnydev/airlift/issues/11) (27.2 / 24B119, reproduced independently and later narrowed to `streaming_zip_conduit`), plus the AirCard-iOS compatibility table and issues #90, #93 and #95.

### 5.6 The direct channel: signature, carrier, and failure reasons

The direct channel talks to `siriactionsd` through `com.apple.siri.VoiceShortcuts.xpc`. It needs two things before a file read or write can work.

**Signature match (diagnostic, not a gate).** The service checks the calling app's `application-identifier`. `Hotd0gShim` reads the code signature (`SecCodeCopySelf` / `SecCodeCopySigningInformation`) and falls back to the signing identifier when the entitlement is absent, then compares it with the installed Bundle ID; a wildcard (`*`, `.*`) or a prefix/suffix mismatch sets `bundleMismatch`. What matters is only that the signed identifier matches the Bundle ID, not the certificate type: free Apple ID, paid developer and Ad-Hoc profiles all work. `Hotd0gAdapter.probe()` does **not** reject a channel on `bundleMismatch` up front: the on-device probe (P5) connects and reads for real first. A working channel passes even under a mismatch, which is the LiveContainer case (the kernel sees the host's identifier while the guest app sees its own Bundle ID). `signatureMismatch` is attributed only when the XPC connect fails while `bundleMismatch` is set; a failed file read keeps its own reason (carrier, grant, missing tone). Tools that default to `app.xxx.yyy` must still match the provisioning identifier or the connect will fail. No Siri entitlement is requested and no App Group is used.

**Carrier.** hotd0g needs a FileProvider bookmark that carries a `0x2070` record whose path starts with `fp:/` (an `fpid` of `fp:/blob/provider/domain/item`); it borrows the provider's HMAC blob from that bookmark. `FindCarrier` searches, in order:

1. the app's own `Documents` folder (LocalStorage; exposed in Files by the backup folder);
2. iCloud Drive (`CloudDocs`);
3. non-hidden subfolders of `Mobile Documents` other than CloudDocs;
4. `File Provider Storage` inside shared App Group containers and their immediate children.

A carrier is used only after the `0x2070` record resolves to an `fp:/` path of at least four segments. The old synthetic-blob fallback was removed: a fabricated blob is rejected by the service and only hid the real failure. Nothing is cached on failure; success caches the bookmark until `hd_reset_carrier()` clears it before an explicit probe. When no carrier exists the failure is `carrierMissing`, which is why the error text points at iCloud Drive and **On My iPhone › ToneZero › ToneZeroBackups** in Files.

**Failure taxonomy.** Besides those two, the shim reports `libraryRefused` (the tone directory or a tone open is denied), `serviceUnavailable` (XPC interrupted or error 4097, including a missing service), `serviceStuck` (POSIX `EPERM` / error 1 from the service), `originalMissing` (`ENOENT` on a required tone), `readFailed`, and `grantDenied`. The C layer sets `reason` alongside `detail`; Swift prefers `reason` and only falls back to stage/errno parsing for older shims.

**Not used.** `blobswap` hands out sandbox extension tokens for arbitrary Bundle IDs, but v1.1 only covers `targetPaths[0]` (containers/Data/Application) and not Library; ToneZero neither consumes it nor ships a signing helper. `worse_query` (the App Group route used by file managers on recent betas) is also not used: ToneZero requests no App Group and does not occupy that tool's role.

## 6. Backup and write gate

### 6.1 Backup store

Backups live in `Documents/ToneZeroBackups`. Normal tone operations never overwrite them. Pairing records and the status journal are not stored here — they live in the private `Application Support/ToneZero` folder (see 2.3).

Only files with an **audible waveform** are stored as originals. A tone that is already silent is never filed as the original, so a later restore cannot write silence back. Backup, restore and the “no originals to back up” decision all measure the waveform directly instead of generating a comparison silence first, so an asset format the generator cannot yet reproduce does not block those paths.

### 6.2 What still gates a write

A backup is no longer a gate. iOS regenerates the disclosure tones when the system language changes, so a missing or partial copy is recoverable without ToneZero. The one condition that remains is about the audio format:

```mermaid
flowchart TB
    A["Read every required original"] --> B{"All readable?"}
    B -- no --> C["Nothing written<br/>change the system language<br/>then retry"]
    B -- yes --> D["Generate silence with<br/>each original's codec · rate · channels · duration"]
    D --> E["Write silence"]
    E --> F["Read back:<br/>bytes equal or waveform silent"]
```

A silent file in the wrong format can disable call recording, which is why all required originals must be readable. A bundled file is only a fallback for optional slots — it is never a substitute for an unreadable required tone. Byte differences between an original and its backup are no longer compared at all: the backup is a convenience copy, not a gate.

The cached write in 2.2 adds a gate rather than relaxing one: it requires a usable backup *and* a cache whose environment key still matches, because it cannot read the originals to check the first condition and cannot re-derive the format to check the second.

### 6.3 Restore and recovery

Restore writes the backed-up originals back when a copy exists. If there is no usable backup and the device tones are still silent, ToneZero says so and points at **Settings › General › Language & Region**: changing the system language once makes iOS regenerate the originals, and that advice itself reads and writes nothing. Once the originals are back, reopen ToneZero and back up again to get a one-tap restore copy.

### 6.4 Keeping the process alive during an operation

A read is two round trips — move out, read, write back. If iOS suspends the app between them, the write-back never happens and the tone stays in Media. So every foreground device operation (back up, silence, restore, check, preview, repair) holds one silent-audio keep-alive inside `withBusyScreen`: `KeepAlive` loops an all-zero buffer with `.playback` and `.mixWithOthers`, which is enough to keep the process running, and releases it afterwards.

The background silence path deliberately holds **no** keep-alive: this target has no audio background mode, so the session would be cut the moment the app is not on screen. What keeps that run alive is the AppIntent's own runtime assertion for the duration of `perform()`, which is what a single write needs — one of the reasons the fast path is a single round trip.

`KeepAlive` is a shared, reference-counted singleton (`begin()` / `end()`), because pairing and a device operation can overlap and two independent engines would fight over the one audio session — the first `setActive(false)` would end it for the other holder. Pairing finishes with `stopAll()`, which clears every holder.

### 6.5 When a backup counts

"Present" is not "usable as an original". A backup counts only when every required slot holds a copy that exists, decodes, and is **not silence** (peak ≤ −60 dBFS, the same threshold `ToneLoudnessMeter` uses). The waveform condition is there because an earlier build filed silence away as the "original"; restoring such a copy would report success while the tones stayed silent.

This check now only decides whether the one-tap **Restore** button is offered. It never blocks silence, check or preview.

### 6.6 Why a language change is enough

Changing the system language makes iOS reinstall the disclosure greetings. This was verified repeatedly on a real device: all three files return at their original sizes and peaks. It is the recovery path documented throughout the app, including the 27.2 card where no file operation can run at all.

The consequences are deliberate:

- A missing, partial or silent backup is a lost convenience, not a dead end.
- Check and preview read the tones whenever the channel allows it; a failed read is repaired from the backup if one exists, and otherwise the user is told to change the language.
- The first-run wizard has no backup step. Its final check is optional and never gates **Finish**.
- Importing backup files from the system picker was removed: inside container-based loaders the picker's "Open" action does not complete, and no operation depends on an imported copy any more. Exporting the folder from Backup Files remains for users who want a one-tap restore on a normal install.

<a id="verification-and-state"></a>

## 7. Verification and state

### 7.1 Check

**Check** reads the tone files back, decodes them and measures peak level. At or below **−60 dBFS** a file is silent. Nothing is compared byte-for-byte with a file ToneZero wrote, so silence from another tool or an earlier install is recognized too.

There are four outcomes:

- **Silenced** — every readable file peaks at or below the threshold; the loudest point is reported.
- **Still audible** — every audible file is listed with its own peak and dB.
- **Partly confirmed** — everything readable is silent, but a required file could not be read or decoded. The last recorded state is left alone.
- **Could not check** — no file could be read at all, usually because the read channel is unavailable on that iOS release.

Files that cannot be decoded are reported as unmeasured, never as silence.

Reading a tone is not a true read: underneath, each file is moved to a staging area, read out, then written back. That is why Check stays manual and never runs on launch. An automatic check would either fail on every launch or lock the buttons behind a broken read. A “could not check” result means this attempt read nothing, not that the silence is broken.

Two things follow from that move.

**It is cached.** A complete read is kept for ten minutes and dropped by every write and whenever the app returns to the foreground, so Check followed by the preview does not move the files twice, and the first-run wizard reads the device once for backup, silence and check instead of three times. A partial read is never cached, because a later step would take a missing entry for an unreadable file instead of retrying it.

**A failed restore is repaired.** The Rust core reports two failures only after it has already told AirTraffic to move the file: `did not recover`, where the copy never appeared in Media, and `restoring it failed`, where the copy was read but the write-back did not land. Both leave the system folder short one disclosure tone. ToneZero classifies them apart from an ordinary read failure, writes the local backup straight back through the write channel — which drops a file through a symlink and never moves an existing one, so it cannot make things worse — retries three times with a short backoff, and raises a card on the home screen naming the tone. The restored bytes are the backup, so that file comes back as the original audio and the silence no longer covers it: a working device matters more than a silent one.

Check and the preview never depend on a backup. If a read leaves a tone outside its folder, the local copy is written back when one exists; otherwise the message points at a system language change, which makes iOS regenerate the tone.

### 7.2 Status state machine

The status line is a record, not a live reading. ToneZero is not a background service; it only observes while it is open.

| State | Meaning |
|---|---|
| *Silenced · confirmed* | Silence was written and a later check measured it as silent |
| *Silenced · not confirmed* | Silence was written, but nothing has confirmed it since |
| *Silenced · not confirmed after a restart* | Same, and the device restarted afterwards — the most common way silence disappears |
| *Silence is gone* | A check found the original tones back, after a reboot or iOS regeneration |
| *Original tones* | Nothing applied, or originals restored on purpose |

On iOS 27 the three greetings are re-installed from the system asset store on boot. After one reboot the files came back at their original sizes and peaks, one of them byte-identical to the backup. ToneZero detects the restart on its own and says so on the home screen instead of reporting a silence that is no longer there. After a restart, a Check that measures silence moves the state from *Silenced · not confirmed after a restart* to *Silenced · confirmed*: a check made after boot is direct evidence of the current files. Earlier builds ignored that check and only updated the state when silence was applied again.

Newer iOS versions are not hard-blocked. The home screen shows a soft “System version not verified” warning with **Continue Anyway** for the current session only; real operations decide whether the tone files are reachable.

### 7.3 Logs and privacy

The runtime log is a memory ring buffer (1000 lines) by default. **Save log to disk** under Settings › Runtime Log is off by default; a failed operation automatically saves recent events for diagnosis, without changing the switch. Exported logs redact pairing PINs.

Three details exist to make a log readable after the fact:

- **The header names its source**: `mode: memory (saving off, this process only)` or `mode: disk file (saving on, spans launches)`, with a line count. The switch only gates the disk mirror — memory is always kept — so "I turned saving off and still got a log" is the intended behaviour, and the header says so before anyone has to ask.
- **Each process starts with `log: process start pid=… at <utc>`**, and `intent:` lines carry a wall-clock stamp. `OperationTimer` answers "how long" with a monotonic clock; only these stamps answer "when", which is what a delayed background launch needs. Without them a deferred automation can only be dated by the Rust lines that happen to follow it.
- **`clear()` leaves one `log: cleared from the About screen` line.** Otherwise an export that starts mid-run is indistinguishable from one whose launch header went missing.

The same text is rendered in the app (`ToneZeroLogView`: selectable, copy, share, auto-scroll), and `exportFile()` writes it to a temporary file named `tonezero-log-<yyyy-MM-dd-HH-mm-ss>.txt` in local time. A bare string passed to `ShareLink` is exported under the system's generic plain-text name, which cannot tell two runs apart once the file reaches Files or a chat.

The repository contains no personal data, device identifiers, device models, real names or local file paths. Diagnostic output is device-agnostic. The Airlift static library is built from upstream source in CI and is not committed.

### 7.4 Tone preview

Backup Files can play a stored copy, and on request read and play the three files currently installed on the device. Both paths use the same ExtAudioFile decode as Check instead of relying on `AVAudioPlayer`'s own container handling, so anything the check can measure the preview can also play — LPCM CAF, Opus CAF and AAC M4A alike. The decoded float buffer is played through `AVAudioEngine` on a `.playback` session, which keeps the tone audible even with the ringer switch silenced.

The preview read uses the same move-and-restore channel as Check, so it stays manual: nothing is read when the screen appears, and a missing pairing or a blocked network is reported before the read starts rather than failing halfway through.

## 8. Build and release

The GitHub Actions workflow builds an unsigned IPA from source:

- The Airlift static library is compiled from upstream source in CI (not committed, to avoid a ~128 MB binary in the repository).
- `xcodebuild archive` runs with code signing disabled.
- The IPA is packaged, uploaded as an artifact and published to Releases.
- The version is read from the archived `Info.plist`, so the file name, the tag and the source cannot drift apart.
- The release body comes from `RELEASE_NOTES.md` at the repository root, not from the workflow file.
- After publishing, `altstore-source.json` is rewritten and committed back to main, so signing tools need no manual upkeep.

`RELEASE_NOTES.md` must start with exactly `## v<version>`. `scripts/compose-release-notes.py` enforces it and fails the build otherwise: the body used to be inlined in the workflow, written for one version and reused verbatim by the next tag, which republished stale notes — including a claim that had since been disproved. **Only the first section is published** — the script stops at the next `## ` heading, so archived notes kept below for older builds never leak into a release body (the v3.0.0 page once carried every beta and 2.1.6 below the current section; that was corrected in place without a rebuild). The script replaces a `<!-- build-info -->` placeholder inside the section, or appends the build info block (commit, build time, artifact size and SHA-256) when there is none. Run `python3 scripts/compose-release-notes.py --check v2.1.2` locally to confirm the first line before tagging.

One tag is meant to be built once, but GitHub can deliver the event late: in the 2026-12-03 Actions outage the tag push arrived nine minutes after the ref did. So watch a release with `scripts/watch-release.sh <tag>` rather than `gh run watch <id>`: it lists every run for the tag and calls out a second one, because two runs rewrite the same `altstore-source.json` and the later asset can disagree in byte count with the entry the first run wrote.

The bundle ID is `com.tonezero.app`, separate from the old `com.tonefit.app`. The build is unsigned, not notarized and not on the App Store; the signing tool re-signs it with the user's certificate.

## 9. Limits and legal

- Only the spoken start/stop disclosure is silenced; the "du du du" timer and "dang" at the start, and the periodic long-call reminder, remain.
- Reboots and language changes restore the originals. Reapply silence after either. A reboot leaves the cache valid (iOS swaps container metadata, not the audio spec), so a reapply is one write; a language change or iOS update invalidates it, and the next background run refuses until one foreground run rebuilds it.
- A background silence cannot confirm its own result. It reports "written", and only Check — foreground, 21 seconds — can turn that into "confirmed".
- After a reboot, the first time-of-day automation runs late (1–5 minutes in testing), because the Shortcuts daemon is started lazily and the missed trigger is flushed when the device next becomes active. No in-app scheduling can make it punctual.
- Newer iOS versions may close the underlying file-access path; the app warns but does not hard-block them.
- Removing the spoken disclosure means the other party is no longer notified by voice that the call is being recorded. The timer-like "du du du" and "dang" may still be audible, so the recording is not completely silent. Many jurisdictions require all parties to be informed. Use only where permitted by law and with the required consent. The same notice is fixed on the app's home screen, so a forwarded IPA still carries it.

<a id="license-and-attribution"></a>

## 10. License and attribution

Derived from [AirBeep](https://github.com/LinkPass888/AirBeep) (GPL-3.0). The original `LICENSE` is preserved. Credit to AirBeep, AirCard, AirliftSilence and Placard contributors for the pairing, tunnel, sandbox file-access work and the original disclosure-tone research. Dynamic on-device, spec-matched silence generation draws on the approach validated by [ios-calltone-silence](https://github.com/jiutinglifeng/ios-calltone-silence). AppIntents, the URL scheme and the pairing-code notification are adapted from [AirliftSilence-iOS](https://github.com/YiHoooong/AirliftSilence-iOS) (MIT; full notice in `Vendor/AirliftSilence-iOS/LICENSE`).

The `AirliftFFI` native core is built from [AirCard-iOS](https://github.com/mak5er/AirCard-iOS) at pinned commit `40640c4d827aeab8d798285b57d24fcf6be070d0` (MIT; copyright Johnny Franks, full notice in `Vendor/AirCard/LICENSE`). ToneZero does not fork that repository: every change is kept as an additive patch in [`scripts/airlift-read-file.patch`](scripts/airlift-read-file.patch), which adds batch file reading and the `al_exploit_read_files` symbol. Every release clones the pinned commit, applies the patch and rebuilds the static library in CI, so the exact baseline and every modification are reproducible without a fork. MIT permits modification and redistribution; the upstream copyright and licence notice are preserved verbatim.

ToneZero's change is dynamic, spec-matched silence generation with an optional backup; iOS itself remains the ultimate source of the originals. Licensed under GPL-3.0 — see [LICENSE](LICENSE).

Because the IPA gets forwarded, **Settings › About & License** inside the app also carries the AirBeep GPL attribution, the first modification date (2026-11-28) plus the running build's version read from its own `Info.plist` (so it never goes stale), the no-warranty notice, the licence link, the GitHub repository / AltStore-SideStore source URLs, a tappable note that on-device silence generation draws on the approach from ios-calltone-silence, and that the automation entry points are adapted from AirliftSilence-iOS (MIT) with a link to its licence. The full credit list and the issue 2 evidence are documented here.
