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

- **Onboarding / home UI** — five-step first-run wizard, status line, primary and secondary actions, change log, and a one-line "can a locked-screen run work" indicator.
- **Readiness layer** — Wi-Fi and loopback tunnel checks, real tunnel probe, stage/progress reporting.
- **Tone service** — backup, silence, restore and check; two silence paths, chosen by where the app is.
- **Silence cache** — the exact bytes a previous run wrote, kept in `Application Support/ToneZeroSilenceCache`, so a background run can write without reading.
- **Audio engine** — spec detection, silence generation, waveform decode and peak measurement.
- **Backup store** — `Documents/ToneZeroBackups`, migration from `AirBeepBackups`.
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

Shortcuts and `tonezero://` share one layer: three separate intents (check, silence, restore) with no parameters, all entering `CallRecordingToneService.runIntentAction` and therefore the same serial queue as the on-screen buttons. An automation and a screen tap can never touch the same files at once, and the preflight (Wi-Fi, tunnel, pairing, system version) exists only once.

`runIntentAction` reads `UIApplication.shared.applicationState` once and routes on it — not on what the caller asked for:

| Action | Where it runs | Why |
|---|---|---|
| Silence | `supportedModes = .background` (iOS 26+); background by default on the iOS 18 floor | With a cache it is one write and no read, so it fits a background budget |
| Check | `openAppWhenRun` + `.foreground` | It reads; a suspended read leaves a tone outside its folder |
| Restore | `openAppWhenRun` + `.foreground` | It reads the current tones before deciding what to write |

**No Siri phrases are registered.** An `AppShortcutsProvider` used to register "ToneZero mute" and "ToneZero mute tones"; the whole provider is now gone and the three `AppIntent`s stand alone. A phrase can only fire one intent, with nowhere to raise LocalDevVPN first, so on a tunnel-only path silence fails every time. A user-built Shortcut solves it: Enable LocalDevVPN goes in front, and Siri runs the Shortcut by name. A second reason came from the field — when the three actions shared a suffix ("…tones"), Siri could not choose and listed all three; picking one brought the app forward, which routes silence down the foreground path and demands the tunnel, i.e. the same failure through a different door.

What removing the provider does not affect: `AppIntent` conformance alone puts all three actions in the Shortcuts library, so existing Shortcuts keep working, and `supportedModes = .background` is what makes a locked-screen run possible — not the phrases. Only the pre-made Siri phrases and Spotlight entries are lost.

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

Every device operation — backup, silence, restore and check — reads or writes through the LocalDevVPN tunnel. LocalDevVPN does not work over cellular.

Readiness is determined by three things:

- **Wi-Fi**: `en0` is up in the interface table and carries either an IPv4 address or a non-link-local IPv6 address. An IPv6-only network therefore still counts as online. `NWPath` is used only as a "something changed" trigger, never as the verdict — once the loopback VPN takes over the default route it reports Wi-Fi as unavailable.
- **Tunnel interface**: a `utun` / `ipsec` / `tap` / `ppp` interface that is up and carries an IPv4 address. The system's own `utun` helpers usually hold only link-local IPv6, so they are not mistaken for the loopback tunnel.
- **Real probe**: reading a PosterBoard container through the tunnel, with a 3-second timeout and a short cache.

The state machine has three blocking states: `.noWiFi`, `.noTunnel` and `.tunnelUnreachable`. When L1 is satisfied again the state must return to `.unknown`. Older builds kept the previous value here, which left the app showing "not connected" and refusing operations even after Wi-Fi or the VPN came back. Only a failed probe may set `.tunnelUnreachable`, and it is cleared when the interface set changes or the user re-runs the check.

The setup wizard's environment step reads those two interface signals directly instead of inferring them from the state enum, and both rows refresh through `NWPathMonitor` whenever Wi-Fi or the VPN is toggled. That step deliberately has no manual check button: pairing happens in the next step, so a probe started here could only ever answer "not paired yet".

### 5.4 Custom target

The `AIRLIFT_TARGET_HOST` build setting chooses the loopback target; the default is `10.7.0.1`. The native library is configured once at startup, so setup checks and tone operations use the same target.

To change it, first rebuild the patched native library with `scripts/build-airlift-xcframework.sh`, then build Release with `DEVELOPMENT_TEAM=<team> AIRLIFT_TARGET_HOST=<peer IP>`.

On iOS 26.4 and later, legacy Lockdown loopback connections also depend on the physical Wi-Fi subnet. Configure both LocalDevVPN addresses for the actual network, check for address conflicts, and use precise routes rather than changing an existing proxy configuration. Reconfigure after changing Wi-Fi subnets. Target selection alone does not guarantee system-file access or successful tone replacement.

<a id="patched-releases"></a>

### 5.5 iOS 27.2 beta 3 and later: Apple closed the channel

Airlift can write outside Media because of three chained moves: a **relative symlink** goes into the archive, the first Book move lands it under Media (where the same relative path now points at the real directory), the second move sends the payload through that link to a place outside Media, and the third brings the file back for AFC to read. The destination check only compares the string prefix `/var/mobile/Media/`; it does not resolve what a link points at.

**iOS 27.2 beta 1 (24B5084k) and beta 2 (24B5089g) still work.** From beta 3 (24B5099f) on, both halves are closed, independently. Final 27.2 (24B119) and 27.2.1 (24B156) are affected too:

- `com.apple.streaming_zip_conduit` requires a link to **resolve inside the extraction root**: `../../../var/mobile/...` is materialised as a plain directory, absolute targets are rejected outright, and a root-level entry gets no parent traversal at all. `MAKE_LINK` returns not-supported on both `afc` and `house_arrest`, so a link cannot be created directly either.
- The destination is standardised and then prefix-checked, and anything resolving outside Media **returns without moving and without an error**.

Both halves hurt us:

- **Writes**: silence, restore, and the write-back that follows a read all use that link channel. Worse, `ATHostConnectionSendAssetCompleted` carries no per-asset result, so a caller that only checks for errors is told the write succeeded. The failure is silent.
- **Reads**: a read is move-out, read, write-back. The move out uses a different gap (the source path accepts `..`). If that still works the file is left sitting in Media with the write-back impossible; if it no longer works, a failure partway through can still leave a moved file behind. Either way a tone is at risk.

So ToneZero **refuses every device operation on these releases, reads included**: `SystemCompatibility.support` returns `.patched`, `prepareForOperation()` and the preview read return before any network check, the home screen shows a red card with no "continue anyway", and the wizard disables its step buttons. 27.2 beta 2 is exempt — all operations work there.

The version number cannot tell these releases apart: 27.2 beta 1, beta 2, beta 3, final and 27.2.1 all report `27.2.0` to `ProcessInfo`. The decision uses the build (`kern.osversion`) instead: only an exact match of `24B5084k` (beta 1) or `24B5089g` (beta 2) returns `.supported`; every other 27.2 build is `.patched`. The build is also recorded once at launch for logs and bug reports.

**The only recovery path left**: change the system language once (Settings › General › Language & Region). iOS rebuilds the tone files itself, and that path goes through no exploit, so it still works on a patched release.

Evidence: upstream [airlift #11](https://github.com/0xjohnnydev/airlift/issues/11) (27.2 / 24B119, reproduced independently and later narrowed to `streaming_zip_conduit`), plus the AirCard-iOS compatibility table and issues #90, #93 and #95.

## 6. Backup and write gate

### 6.1 Backup store

Backups live in `Documents/ToneZeroBackups`. Older `AirBeepBackups` folders are migrated on first launch. Backups are kept and are not overwritten by normal tone operations.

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

`RELEASE_NOTES.md` must start with exactly `## v<version>`. `scripts/compose-release-notes.py` enforces it and fails the build otherwise: the body used to be inlined in the workflow, written for one version and reused verbatim by the next tag, which republished stale notes — including a claim that had since been disproved. The `<!-- build-info -->` placeholder at the end is replaced by the same script with the commit, build time and SHA-256. Run `python3 scripts/compose-release-notes.py --check v2.1.2` locally to confirm before tagging.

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
