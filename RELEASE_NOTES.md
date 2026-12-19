## v3.0.3

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This release adds a **Settings › Shortcuts & Siri** panel. It lists the exact
Siri phrases for the device language (including the app-name token), the three
localized Shortcuts action names, and copyable LiveContainer URLs for silence,
check and restore. The panel reads the existing phrase table and builds the
existing `tonezero://` links; no Intent, URL handling or device operation
changed. Both READMEs and both technical design documents were updated in the
same change.

Only the on-screen guidance changed: no channel, audio, cache or backup
behaviour is different from v3.0.2.

## v3.0.2

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This release makes the direct channel work inside LiveContainer and gives both
managed folders the same set of file tools.

- **The direct channel is decided by the device, not by a signature precheck.**
  The adapter used to refuse the direct channel before trying it whenever the
  signed application identifier did not match the Bundle ID. Inside
  LiveContainer the guest sees its own Bundle ID while the kernel sees the
  host's identifier, so a channel that actually worked was rejected. The probe
  now runs the real connection and file read first; a mismatch is consulted only
  after a genuine connection failure, and a failed read keeps its own reason
  (missing carrier, refused grant, missing tone) instead of being misreported
  as a signature problem. Verified on device: the wizard detects the direct
  channel as ready, it stays available after the LiveContainer bundle mapping
  is turned off, and no false signature warning appears.
- **Backup and cache management now offer the same four actions.** Both
  "Manage backup files" and "Manage silence cache" can back up, import a ZIP,
  delete all, and export a ZIP, plus per-file share and delete. For the cache,
  "back up" runs silence once and saves the resulting bytes; this also rebuilds
  the quick-mode copy on an already-silent device. Export is disabled when there
  is nothing worth keeping. Imported ZIPs accept only known file names, and a
  cache from another device or iOS build is detected by its manifest and refused
  by the quick path instead of writing stale bytes.
- **Clearing the cache moved into its manager.** Settings no longer carries a
  separate "Forget cached silence" button; the action lives with the other
  cache files, next to the matching controls for backups.
- **Signing guidance rewritten.** The README now separates installing from a
  source (the tool signs with the IPA's own Bundle ID) from re-signing an IPA
  by hand (set the tool's App ID / Bundle ID / provisioning identifier to
  `com.tonezero.app`, keep a team prefix if present, no wildcard, any
  certificate, no Siri entitlement needed), and explains how to verify the
  result. A note in the backup folder warns why its files must be kept.
- **No pairing or lock behaviour change.** The paired channel, locking, and
  quick mode keep their existing rules.

## v3.0.1

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This maintenance release follows 3.0.0. It fixes the locked-screen quick-mode
cache getting stuck after a silence-length change, brings the quick-mode
readiness line back to Home, and stops paired-channel actions from waiting on
a loopback tunnel that is not connected. It collects everything from beta.63
and beta.64.

- **Quick mode recovers after a silence-length change.** Changing the length in
  Settings regenerated the cached bytes while the manifest still carried the
  old mode, so the next launch refused every locked-screen Shortcut with
  `cacheUnavailable` until the cache was deleted. The cache now resolves its
  configuration on every access, and a mode-only mismatch rebuilds locally from
  the stored originals (or the bundled assets for the bundled length) with no
  device read. A missing cache and system, language or generator problems are
  left for the first full run instead of being rebuilt from an old backup.
- **Home shows quick-mode readiness again.** An amber "Locked-screen silence
  not ready" hint (with the specific reason) or a quiet "ready" line appears
  whenever the cached copy can or cannot be used, and the Home and Settings
  summaries validate the cached bytes rather than only the manifest, so they
  cannot say ready while a locked-screen run would refuse.
- **Paired-channel actions stop at the missing tunnel.** With the paired
  channel selected and LocalDevVPN disconnected, Home showed its amber tunnel
  banner but still let Check, Restore, Silence and Back up be tapped; each tap
  entered the native transport and spent its ~18 s dial budget across seven
  candidate hosts before reporting `tunnelDown`. The operation layer now
  resolves Wi-Fi and the loopback tunnel on every call and returns `tunnelDown`
  before opening a session, Home disables the four actions while the banner is
  up, and switching to the paired channel in Settings refuses immediately.
- **The wizard and Pairing setup follow the same rule.** "Connect the device"
  holds Continue until both rows read Connected and names the missing one; the
  silence and check buttons wait for the same condition; Pairing setup
  refreshes its rows when the app becomes active and disables "Check
  connection" until Wi-Fi and the tunnel are up, answering at once instead of
  waiting for the 18 s timeout.
- **No behaviour change on the direct channel.** Wi-Fi and the tunnel are never
  consulted there; the direct route stays judged by its own probe.
- **Diagnostics.** `applyCachedSilence` logs `cacheUnavailable:<cause>`, the
  launch line prints `selected=<live mode>, key=<manifest verdict>`, and a
  blocked paired action is logged as `route: blocked:tunnelDown` or
  `select: blocked tunnelDown`.

## v3.0.0-beta.64 (build 64)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build stops the paired channel from launching a doomed session while the
loopback tunnel is off, on Home, in the wizard and in pairing setup.

- **Why actions spun for about 18 seconds.** With the paired channel selected
  and LocalDevVPN disconnected, Home showed the amber "Loopback Tunnel Required"
  banner but still left Check, Restore, Silence and Back up enabled. Tapping any
  of them entered the native transport, which spends its ~18 s dial budget
  across seven candidate hosts before reporting `tunnelDown`. The same applied
  to the wizard's Apply silence and Check status buttons, to switching to the
  paired channel in Settings, and to "Check connection" on the Pairing setup
  page.
- **Blocked up front, with the existing guidance.** Home dims and disables
  Check, Silence, Restore and Back up while a paired route has no Wi-Fi or
  tunnel. The operation façade resolves Wi-Fi and the tunnel on every call and
  returns `tunnelDown` immediately, so an action started from a stale screen
  (or a Shortcut while the tunnel is off) fails fast instead of waiting. The
  wizard's "Connect the device" step now holds Continue until both rows are
  green and shows which one is missing; its Apply silence and Check status
  buttons follow the same rule. Settings refuses to switch to the paired
  channel with `tunnelDown` right away instead of reading for 18 seconds first,
  and Pairing setup disables "Check connection" until Wi-Fi and the tunnel are
  connected, refreshing its rows when you come back from LocalDevVPN.
- **No behaviour change on the direct channel.** Wi-Fi and the tunnel are
  never consulted there; the direct route stays judged by its own probe.

## v3.0.0-beta.63 (build 63)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build fixes the quick-mode (locked-screen Shortcut) cache getting stuck
unavailable after a silence-length change, and brings the quick-mode readiness
line back to Home.

- **Why Shortcuts kept failing with "cache unavailable".** `AppSilenceCache`
  captured `SilenceCache.configuration` once at launch, including the selected
  silence mode. Switching the length later in Settings (for example bundled →
  original) regenerated the cached bytes while the manifest was still stamped
  with the old mode. A locked-screen Shortcut in that session could still
  write, but after the next launch the live mode and the manifest disagreed,
  so `isReady()` refused every time (`applyCached=cacheUnavailable`) until the
  cache was deleted and rebuilt. The configuration is now resolved on every
  cache access, and `FollowSilenceSettings` treats a mode-only mismatch
  (`silenceSettingChanged`) as a local rebuild from the stored originals
  (bundled mode rebuilds from the app's bundled assets). A missing cache is
  left for the first full run, and system/language/generator/file problems
  are left for the next device read instead of being regenerated from an old
  backup. Failed rebuilds clear the stale cache; a failed cache write after a
  successful device write is logged as `cacheSaveFailed`.
- **Diagnostics now name the reason.** `applyCachedSilence` logs
  `cacheUnavailable:<cause>` (for example `silenceSettingChanged`,
  `systemUpdated`, `damaged:<file>`), and the launch line prints
  `selected=<live mode>, key=<manifest verdict>`, so a future exported log
  shows immediately whether the manifest mode differed from Settings.
- **Home shows quick mode readiness again.** The 3.0 status console had
  dropped 2.x's locked-screen line. Home now shows an amber
  "Locked-screen silence not ready · tap Silence once with the screen
  unlocked" (or the specific reason / no-backup case) whenever quick mode
  cannot write, and a quiet "Locked-screen silence ready · cached …" line when
  it can. The Home and Settings summaries validate the cached bytes, not just
  the manifest, so they cannot show ready while the quick path would refuse;
  returning to the app re-reads the cache after external deletion.
- **Small consistency fixes.** A successful quick write now records the
  applied mode in the cache port, optional tones missing from the cache no
  longer fail the whole quick write, and a quick write accepts a cache that
  only has the required tones when the optional tone is not on the device.

## v3.0.0

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

ToneZero 3.0 is the dual-channel release: a direct write that needs no pairing
or tunnel wherever the device allows it, the paired channel kept for the iOS
releases that still permit it, and a rebuilt "deep sea" interface around the
status console. It collects everything from beta.52 through beta.62.

- **Two channels, chosen by a real test.** The wizard probes the **direct
  channel** (hotd0g through `siriactionsd`) with a real read/write/check,
  remembers the working route, and only prepares the **paired channel**
  (Airlift pairing file + LocalDevVPN loopback tunnel) when the direct probe
  fails or the paired route is chosen on purpose. The direct channel has **no
  iOS version gate** — only the probe decides. The paired channel keeps its
  iOS/iPadOS 18.1 – 27.2 beta 2 window (27.2 beta 3 and later have AirTraffic
  closed). The app also checks the certificate and Bundle ID
  (`com.tonezero.app`), discovers the direct carrier and reports named
  failure codes, each with localized next steps.
- **A wizard that follows the route.** Welcome → silence length → test the
  direct channel → (paired only) Wi-Fi and loopback tunnel → pairing → apply
  silence → done. The direct route is five steps and never shows "Connect the
  device" or pairing; going back to the test recalculates the plan. The
  silence-length choice is shared through `ToneScreenModel`, so a choice made
  in the wizard is reflected in Settings immediately, and the wizard's lock
  choice is applied right after the write.
- **Deep-sea redesign.** Dark navy canvas and panels, azure/cyan signal,
  indigo for the paired route, amber caution, rounded type, hairline cards,
  and a status console on Home with a tick-ring dial, status eyebrow, lock
  block and "Good to know" notes. The TONEZERO wordmark carries a seamless
  ripple of three cyan-edged crests across the whole word (including the final
  O); buttons stay still with a static hairline and press scale only. Real
  silence writes, locks and unlocks play one-shot firefly scenes — ripples and
  rising fireflies for silence, an amber spiral for lock, cyan outward burst
  for unlock — all skipped under Reduce Motion, with a Motion effects row in
  Settings › System compatibility that shows whether the system is holding
  motion still.
- **Accurate limits, clearer labels.** The "Good to know" card and welcome
  step state that the three "du… du… du…" countdown beeps, the short "dang"
  start tone and the periodic tone during a long call come from the read-only
  system volume and cannot be removed (keep a single recording to roughly four
  minutes or less to avoid the periodic tone). Home's lock chip reads "Lock
  now" / "Unlock" (上锁 / 解锁) so it no longer contradicts "Tone files not
  locked" beside it.
- **Data and migration.** Pairing records and the status journal live in
  `Application Support/ToneZero` (file-protected, excluded from device
  backups); original-tone backups stay in the visible
  `Documents/ToneZeroBackups`, which also serves as the direct channel's
  LocalStorage carrier. 2.x and pre-build-50 layouts migrate once on first
  launch without pushing an already finished setup back through the wizard.
- **Last polish (builds 61–62).** Change log row, primary and secondary
  buttons share one 56 pt height; paired-channel status shows no trailing full
  stop; the wizard's progress card sits under the step indicator instead of
  over the Apply silence button, and the apply-silence step is compact enough
  that the closing test-call hint is visible without scrolling.

## v3.0.0-beta.62 (build 62)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build fixes the wizard's write step on a phone screen: the progress card
no longer sits over the action button, and the closing test-call hint is
visible without scrolling.

- **Progress card moved under the step indicator.** While silence was being
  applied, the busy card sat between the scroll area and the Back/Continue
  row. It squeezed the ScrollView from below, so the Apply silence button was
  clipped at the bottom and the card appeared to cover it. The card now sits
  directly below "Step 4 of 5" — in view at the top, with the button intact.
  The duplicate inline progress rows on the detection and apply-silence steps
  were removed, and the top card also carries the "Testing the direct
  channel…" text during detection.
- **Apply-silence step fits one screen.** The lock card was about 130 pt tall
  (18 pt card padding, a 34 pt icon tile, and a blank line inside the hint),
  pushing the closing "On the last step you can make a short test call…" hint
  below the fold. The step now uses a 10 pt rhythm, 12 pt padding on the
  backup and lock cards, a 28 pt lock tile, 6 pt inside the lock card, and the
  lock hint reads as one paragraph (no blank line) in both languages. Idle,
  applied and busy states all show the test-call hint without scrolling.

## v3.0.0-beta.61 (build 61)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build clears up small Settings and Home polish issues, and fixes the
silence-length selection staying stale in Settings after re-running the wizard.

- **Paired-channel status punctuation.** Settings › System compatibility now
  reads "In range — supported" (Chinese: 在支持范围内 — 可用) without a trailing
  full stop, matching the other status rows.
- **Change log row height.** Home's Change log card was 70 pt tall while the
  primary and secondary buttons were 56 / 52 pt. The card is now the same
  56 pt as the buttons, and secondary buttons are 56 pt too so all action
  rows and the log card share one rhythm.
- **Silence-length selection stays in sync.** Choosing Bundled minimum in the
  wizard and returning to Settings used to show the old Original length until
  the app was restarted: Settings kept its own `selectedMode` snapshot and its
  `onAppear` does not fire again while it is covered by the wizard sheet. The
  chosen length now lives in `ToneScreenModel.silenceMode` (published);
  Settings reads it directly and the wizard updates it through
  `selectSilenceMode(_:)`. Dismissing the wizard or Settings sheets also
  re-reads pairing, backup, cache and lock state. The Reduce Motion hint in
  Settings no longer mentions the removed firefly button edge.

## v3.0.0-beta.60 (build 60)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build calms the motion, fixes the wordmark light reaching the end of the
word, and corrects the wizard order so the direct channel never sees Wi-Fi or
tunnel setup.

- **Wizard: detect first, connect only for the paired channel.** The steps are
  now Welcome → silence length → **test the direct channel** → (only if the
  paired channel is needed or chosen) Wi-Fi and loopback tunnel → pairing →
  apply silence → done. The direct route is five steps and skips both the
  "Connect the device" and pairing pages entirely; going back to detection
  recalculates the plan.
- **Wordmark ripple reaches every letter.** The old sweep stopped around the
  middle because the mask was centred on the moving band. `TONEZERO` now has a
  seamless ripple of three soft cyan-edged crests washing across the entire
  word including the final O (about 5.2 s per lap), with the base letters
  slightly dimmed so the crests visibly light them.
- **Buttons are still again.** The rotating firefly edge and breathing glow
  were removed from primary and filled capsule buttons (too fast, head too
  thick, read as a spinning lamp). They are back to a static bright hairline
  and steady shadow, with press scale feedback only. The one-shot silence,
  lock and unlock success scenes remain.

## v3.0.0-beta.59 (build 59)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build fixes the button firefly animation that never actually moved and
adds a way to see why animations may be held still on a device.

- **Firefly edge now really travels.** Builds 57–58 animated a wrapped phase
  whose start and end trim values were identical, so SwiftUI froze the streak.
  It is now driven frame by frame by `TimelineView`, and the white head with
  its glow and tail visibly laps the primary/filled button border every ~3.2 s.
- **"Motion effects" row in Settings › System compatibility.** Shows "Full
  motion" or "Reduced by system"; when iOS Reduce Motion is on, an amber hint
  explains that the wordmark, firefly edge and success scenes are kept still
  and names the path to turn it off (Settings › Accessibility › Motion ›
  Reduce Motion). The runtime log now also records
  `motion: system reduceMotion=on|off` once per launch.

## v3.0.0-beta.58 (build 58)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build corrects the unavoidable-sounds wording, makes the deep-sea motion
visible, adds success scenes and clears up the Home lock wording.

- **Accurate "sounds that cannot be removed" wording.** Home's "Good to know"
  card and the fresh-install welcome step now say: the three "du… du… du…"
  countdown beeps and the short "dang" at the start of a recording, and the
  periodic tone during a long call, are played by iOS from the read-only system
  volume and cannot be removed — keep a single recording to roughly 4 minutes
  or less to avoid the periodic tone. (Matches the 2.x description, verified
  against AirBeep, ios-calltone-silence and AirliftSilence-iOS.)
- **Visible base motion.** TONEZERO is no longer enlarged — it shrinks slightly
  to 27 pt — and now carries a breathing signal bloom behind the letters, a
  wider white-core/cyan highlight gliding across about every 3.6 s with a real
  rest at each end, and a faster expanding ring on its beacon dot. The firefly
  edge on primary and filled capsule buttons is thicker, brighter and longer
  (30 % of the perimeter, a lap about every 3.2 s) with layered tail and
  glowing head; the primary button's outer glow breathes on the same cycle.
  The backdrop glow breathes between 70 % and 100 % opacity.
- **Success scenes.** Writing silence on the direct route plays two ripples
  leaving the status dial and a small shoal of cyan-white fireflies rising and
  fading (about 2.6 s, once per real write). Locking gathers amber fireflies
  spirally into the lock glyph under a closing ring with a brief flash;
  unlocking releases cyan fireflies outward under an opening ring. Both are
  skipped under Reduce Motion.
- **Clearer lock action.** The Home lock row's chip now reads "Lock now" when
  the files are unlocked and "Unlock" when locked (Chinese: 上锁 / 解锁),
  instead of the bare word "Lock" next to "Tone files not locked"; the
  confirmation button matches.

## v3.0.0-beta.57 (build 57)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build restores the "sounds ToneZero cannot remove" explanation and adds
motion to the deep-sea night look.

- **Unavoidable sounds explained again.** The Home "Good to know" card and the
  fresh-install welcome step now state that the countdown beeps before
  recording, the single "du" when recording starts, and the periodic tone
  during a long recording are played by iOS from the read-only system volume
  and cannot be removed — with the tip to keep one recording under 4 minutes
  to avoid the periodic tone. The wizard's welcome and finish copy now says the
  spoken call-recording notice is what gets silenced, instead of calling it
  "the beeps", which contradicted the caveat.
- **Larger, living wordmark.** TONEZERO moved out of the small navigation-bar
  slot into the Home header at 30 pt, with a slow highlight sweeping across
  the letters and a pulsing signal dot. Reduce Motion keeps it still.
- **Firefly button edge.** The flat bright hairline on the primary button
  (and filled capsule buttons) is replaced by a travelling light: a white head
  with a cyan halo and fading tail that runs around the rounded edge.
- **Breathing backdrop.** The azure/cyan top glow of the deep-navy backdrop
  now brightens and dims very slowly, like light moving through deep water.
  Reduce Motion keeps it at full strength.

## v3.0.0-beta.56 (build 56)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build follows a real-device UI pass on the beta 55 look: the night palette
is now the only palette, Home can lock and unlock directly, the wizard offers
both channels and an optional lock, and several flows and texts were tightened.

- **Dark palette everywhere.** The night colours (deep navy surfaces, azure to
  cyan signal, indigo paired route, amber cautions) are used in both system
  appearances; `UIUserInterfaceStyle = Dark` plus the root dark colour scheme
  keep system chrome, sheets and alerts dark too. The Home Settings button
  moved out of the toolbar into the route strip as a capsule chip matching the
  channel pill and Check.
- **Lock and unlock from Home.** The lock row now has a Lock / Unlock chip
  (locking asks for confirmation first, unlocking runs immediately) with busy
  feedback and a transient confirmation, instead of only sending you to
  Settings.
- **Wizard choices.** When the direct channel works and the paired window is
  open, the detection step offers Direct / Paired choice cards so the paired
  setup can be tested manually. The silence step on the direct channel offers
  a "Lock the tone files after applying silence" switch.
- **Paired switch finishes after pairing.** Returning from Pairing setup with
  a pairing file present (while the remembered route is not paired) now
  re-runs the channel test and switches automatically instead of requiring a
  second selection.
- **System compatibility rewritten.** The paired-channel row no longer repeats
  its own title; the direct-channel row shows the last on-device verdict
  (works / not available with its cause / not tested) and the upstream tested
  range (iOS 15.0–27.3 RC, no version gate in ToneZero, later releases may
  still work).
- **Copy fixes.** The Chinese credits link for AirBeep now reads "AirBeep 项目"
  instead of leaving "reference" untranslated; long Home and Settings notes are
  split into paragraphs.

## v3.0.0-beta.55 (build 55)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build follows a real-device UI pass: it re-colours the interface to echo
the app icon, removes the background arcs, makes progress and result feedback
visible, and fixes manual switching to the paired channel.

- **Icon-matched palette.** The interface now takes its colours from the app
  icon: a cool paper canvas in light mode, the icon's deep navy in dark mode,
  and an electric-azure-to-cyan accent with a matching gradient on the primary
  button. The paired route keeps an indigo tint; amber and danger stay for
  cautions. The two hairline arcs in the backdrop are gone — only a soft
  azure/cyan top glow remains.
- **No more flashing progress hint.** A direct-channel write finishes in a few
  hundred milliseconds, so the old banner appeared and vanished in a frame and
  shifted the layout. The busy hint is now an overlay on the actions area, and
  the busy state is held for at least 550 ms before the result is published.
- **Results show at the top.** Transient success/verification confirmations
  moved from the bottom of Home to a toast under the navigation bar; they
  still fade by themselves after three seconds with no button. Failures remain
  inline and dismissible.
- **Manual paired-channel switch fixed.** The 3.0 refactor had dropped the
  2.1.6 call that re-seeds the native transport with current Wi-Fi/loopback
  host candidates before every Airlift session, so paired reads failed before
  even reaching the tunnel. `AirliftAdapter` now runs that preparation before
  every read/write (Loopback Settings and the pairing connection check do too).
  Channel-test failures also keep their real cause (`tunnelDown`,
  `needsPairing`, `fileLocked`, `unrecognizedResponse`, …) instead of a
  generic "could not read", the raw native error text is written to the app
  log, and Settings offers **Open pairing setup** and **Loopback settings**
  shortcuts for paired-channel failures.

## v3.0.0-beta.54 (build 54)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build replaces the stock grouped-list look with ToneZero's own visual
language, corrects the home footer copy to match the silence-length
customisation, and makes the uninstall-before-unlock reminder visible on Home.

- **New visual language.** A dynamic "after-hours signal" theme: warm stone
  canvas and ink text in light mode, blue-black canvas with mint signal accent
  in dark mode, periwinkle for the paired route and amber/danger for cautions.
  Rounded typography, hairline-bordered panels, a shared backdrop with a soft
  glow and two hairline arcs, icon tiles beside rows and notes, and
  press-responsive controls (0.97 scale over 0.16 s ease-out). Home is rebuilt
  around a status console with a tick-ring dial and a state eyebrow. Settings
  and the wizard are stacks of panels instead of `List`/`Form` sections; the
  three silence lengths are radio cards and the wizard progress is a segmented
  strip. Secondary sheets use the same backdrop and tint.
- **Accurate home copy.** The old "equal-length silence" footer sentence is
  replaced by a "Good to know" card with icons: start/stop disclosure tones
  are replaced with silence sized to each original — or a shorter length
  chosen under Settings › Silence customisation — and changing the system
  language still forces the originals back.
- **Lock reminder on Home.** On the direct channel the lock block always shows
  a warning-icon note to unlock before uninstalling ToneZero (a locked tone
  stays silent and iOS cannot rebuild it), and while locked an **Unlock in
  Settings** chip opens Settings. The Locking panel repeats the warning with
  an icon when locking is on.
- **Docs and localisation.** Both READMEs, both technical designs and these
  notes are updated; both string catalogs are in sync (554 keys each).

## v3.0.0-beta.53 (build 53)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build fixes the settings channel selector, capability-scoped settings,
home lock status and result feedback, adds the wizard's missing silence step,
and corrects the OS gate so it only applies to the paired channel.

- **Channel picker in Settings.** The **Current channel** row is now a
  dropdown between Direct channel and Paired channel instead of two parallel
  action rows under "Detect channel automatically". Switching asks for
  confirmation, probes read-only, keeps the old route on failure, and reports
  the outcome inline inside the channel section. **Pairing setup**, **Loopback
  settings** and **Share pairing file** appear only while the paired channel is
  current (or before any channel is chosen); on the direct channel they are
  hidden with one explanatory footnote. The paired option is disabled outside
  its OS window.
- **Home lock state and transient feedback.** The hero card always shows the
  real lock state with an icon and text (locked / not locked / locking not
  available on the paired channel), refreshed after every operation and after
  restore. Success and verification results are now a brief toast that fades
  on its own — no persistent green card and no extra OK button — and they no
  longer appear at the top of Settings. Only failures stay until dismissed.
- **Wizard silence step and real Back history.** The wizard now runs
  welcome → silence length → environment → detection → pairing (only when
  needed) → **apply silence** → check. Progress counts only the steps that
  apply (6 on direct, 7 with pairing), Back follows navigation history instead
  of a step index (so direct-route Back from the last page returns to apply
  silence, never to the skipped pairing page), and the final check is no longer
  disabled by an OS version. When no channel is available, the last page says
  so instead of claiming setup succeeded.
- **OS gate applies only to the paired channel.** The paired (AirTraffic)
  channel keeps its iOS/iPadOS 18.1–27.2 beta 2 window; a remembered paired
  route on 27.2 beta 3 or later now fails with `pairedChannelClosed` in writes,
  restore, verify and Shortcuts. The direct (hotd0g) channel is never blocked
  by a version — it is still decided only by the on-device probe. Failure
  guidance suggests the paired channel only when its window is open. This
  corrects the beta.52 note that the product-level refusal covered every
  operation.
- **Documentation.** README, TECHNICAL_DESIGN (EN/ZH) and these notes describe
  the new flow, channel selector, lock indicator and paired-only version gate.

## v3.0.0-beta.52 (build 52)

Unsigned IPA. Sideload with your own certificate that keeps Bundle ID
`com.tonezero.app`.

This build adds the 3.0 dual-channel architecture (direct via hotd0g, paired via
Airlift), makes the direct channel's certificate, carrier and failure reasons
explicit, and splits private records from the visible original-tone backup.

- **Two channels, chosen by a real test.** The wizard probes the **direct
  channel** with a real read/write/check through `siriactionsd`, remembers the
  working route, and only guides **paired channel** setup (pairing file +
  LocalDevVPN tunnel) when the direct probe fails. Later operations take the
  remembered route without probing again. The direct adapter has **no OS
  version gate** — only the probe result decides. The product-level refusal on
  iOS 27.2 beta 3 and later is unchanged.
- **Certificate users and Bundle ID.** A free Apple ID, paid developer or
  Ad-Hoc profile all work, provided the signed app's application identifier
  matches `com.tonezero.app`. Tools that rewrite it (for example Signulous
  defaulting to `app.xxx.yyy`) must enable **Match provisioning identifier**
  before re-signing. A wildcard or mismatched identifier fails with
  `signatureMismatch` before any file is touched; ToneZero requests no Siri
  entitlement, no App Group and no iCloud container.
- **Carrier discovery for the direct channel.** hotd0g borrows a FileProvider
  bookmark carrying a `0x2070` record. ToneZero now looks in its own
  Documents folder (LocalStorage, exposed in Files by the backup folder), then
  iCloud Drive, then `Mobile Documents` subfolders, then shared App Group
  `File Provider Storage`. The fabricated-blob fallback is gone; a failed
  lookup is not cached and a successful one is cleared before each explicit
  re-detect.
- **Failures say what happened.** Canonical codes — `signatureMismatch`,
  `carrierMissing`, `libraryRefused`, `serviceUnavailable`, `serviceStuck`,
  `originalMissing`, `readFailed`, `grantDenied` — are forwarded from the
  native shim and shown with localized next steps in the wizard, home screen
  and Settings instead of a generic probe error.
- **Private records, visible backup.** Pairing records and the status journal
  now live in `Application Support/ToneZero` (file-protected, excluded from
  device backups). The original-tone backup stays in
  `Documents/ToneZeroBackups`, exposed in Files, and doubles as the direct
  channel's LocalStorage carrier when iCloud Drive is off.
- **One-time migration.** 2.x and 3.0 betas before build 50 kept pairing and
  status in Documents. The first launch moves them into the private folder
  once, keeps the backup in place, and records a migration marker separate
  from the onboarding flag so an earlier beta with setup already finished is
  migrated without being sent back through the wizard. Build 50/51 layouts are
  not migrated.

## v2.1.6

Unsigned IPA. Sideload with your own certificate.

2.1.6 replaces the experimental silence-length slider with three named choices,
gives Settings a structure that says what each piece of data is, and stops the
generated silence files from carrying a 32 KB pad of empty container space.

- **Three choices instead of a slider.** `Settings › Silence customisation` now
  offers **Original length** (the default), **Generated minimum** and **Bundled
  minimum**. The slider was the wrong control for a release: one number covered
  three tones of three different lengths, so a value just under the longest
  original read as "slightly shorter" while doing something different to each
  tone — and nothing on screen said so. The three choices say what each one
  does. Original length is the untouched behaviour and the only one confirmed
  on other devices; the other two are marked experimental, with the warning
  shown only when one of them is selected.
- **Original length is exact, per tone.** Each tone is regenerated at its own
  original length, on the codec's packet grid, with the encoder's priming
  packet compensated. Nothing is stretched toward the longest tone and nothing
  comes out 0.02 s longer than its source. The row no longer prints the three
  lengths: they are read from the device, so the numbers differ between an
  English and a Chinese phone, and a line of figures read like a spec.
- **Changing the choice no longer breaks quick mode.** The selected mode is part
  of the cache key, but a mismatch is now repaired instead of reported: the
  locked-screen copy is rebuilt on the device from the cached bytes — no device
  read, no tunnel, no foreground run — so quick mode and every Shortcut keep
  working the moment the choice changes. A rebuild is verified before it is
  kept; if it fails, the old copy stays and the next unlocked run rebuilds it
  from the originals. Before this, a length change turned every Shortcut into
  "the silence length changed" until the user silenced again with the screen
  open.
- **Settings is grouped by what the data is.** The old "Backup & Pairing" page
  is gone. **Airlift** holds pairing and now carries a visible "Share pairing
  file" row with its size — it was a toolbar icon inside the setup sheet, which
  was too easy to miss for the one record whose loss means pairing again.
  **Original Tone Backup** holds the three originals only. **Silence
  customisation · experimental** holds the three choices, and **Quick mode**
  holds the cache state, the folder and the clear. Silence is no longer the
  first section: it is a test-grade optimisation, not the reason anyone opens
  Settings.
- **Clearing the quick-mode copy asks first.** It is an alert with Cancel, not a
  one-button popover that a mis-tap could fire.
- **Generated silence no longer carries a 32 KB pad.** `AVAudioFile` reserves a
  `free` chunk (CAF) or `free` box (MP4) for a file that might grow and never
  returns it, so a 0.02 s silence was 32,774 bytes of which 49 were audio. The
  padding is now dropped — an MP4 box is removed and every `stco`/`co64` offset
  reduced by its size — and the compacted bytes are decoded and re-verified
  before they are kept; if the container does not parse as expected, the padded
  bytes are used. A tone is a few hundred bytes instead of tens of KB, the
  three-file cache is about 1 KB, and the exported ZIP no longer carries the
  padding. The cache key is unchanged, so no existing copy is invalidated.
- **The home status row speaks the selected language.** The middle step read
  "Silence" on a Chinese phone because its string was missing from the Chinese
  catalogue; it now reads 静音, next to 备份 and 检查.

Upgrading from a beta build that had the slider keeps the phone's behaviour:
"use bundled" becomes Bundled minimum, a shortened custom value becomes
Generated minimum, and a value at the top becomes Original length.
