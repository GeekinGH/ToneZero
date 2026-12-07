## v2.1.5

Unsigned IPA. Sideload with your own certificate.

2.1.5 fixes one status bug introduced by the earlier restart handling.

- **Check now clears the restart warning.** After a reboot iOS restores the
  original disclosure tones, so a silence confirmed before the reboot is no
  longer trusted and the home screen showed an orange "restarted" state. But a
  check made *after* this boot is direct evidence: the code compared the check
  time to the boot time the wrong way round, so a successful Check could never
  clear the warning — only re-applying the silence did. That is fixed. A check
  completed more than 30 seconds after boot now shows the silence as confirmed.
- **No more duplicate restart message.** The separate orange "The phone
  restarted" banner is gone. The status card already carries the restart state
  and the Check action, so one message now says it once. The two strings that
  only the removed banner used were deleted from both locales, which remain
  349/349 in sync.
- **Chinese docs use consistent terms.** The Chinese README and Technical
  Design now use one term for the fast path and for the lock-screen Shortcut,
  matching the English wording.

Nothing else changed. The silence path is still one write from the per-device
cache, about four seconds, in the background. No Siri phrases are registered;
use your own Shortcut.

Known behaviour, not a bug: the first time-of-day automation after a reboot
runs 1–5 minutes late — iOS defers the trigger until the device is next active.

<!-- build-info -->

## v2.1.4

Unsigned IPA. Sideload with your own certificate.

2.1.4 reads all three call-recording tones in **one** AirTraffic session instead
of three. The point is safety, not just speed: a tone spends less time outside
its system folder.

- **Batch read with one transaction.** The native core adds `al_exploit_read_files`,
  which moves out, reads and writes back all three tones inside a single tunnel
  session. A file that is absent or fails to come back is reported in its own
  slot, so a missing optional `StartDisclosure.caf` does not sink the other two.
  If any recovered file cannot be written back, the core writes **every** byte
  it recovered back in one batch before failing; ToneZero then repairs all
  tones from the local backup instead of starting another read that could move
  a file on top of a missing one. A full run drops from seven device round trips
  to four, and measured read time fell from about 21 s to 9–10 s on a test
  device. Older native libraries are detected and keep the original per-file
  reads.
- **The "beep" wording was wrong.** What ToneZero silences is the spoken
  disclosure — "This call will be recorded" — heard by both sides. The timer-like
  "du du du" and the short "dang" at the start, and the recurring tone in a long
  call, are outside the files this app can change and remain audible. The README
  and Technical Design now say so.
- **Screenshots load faster.** Fifteen images were resized and converted to
  WebP; the set is about 77% smaller. The three LiveContainer links are now
  separate, tappable-to-copy blocks labelled silence / check / restore.
- **Attribution expanded.** The README and Technical Design now state that the
  AirliftFFI native core comes from AirCard-iOS (MIT), that ToneZero keeps its
  changes as an additive patch rather than a fork, and that CI rebuilds it from
  a pinned commit.

Nothing else changed. The background silence path is still one write from the
per-device cache, about four seconds. No Siri phrases are registered; use your
own Shortcut.

Known behaviour, not a bug: the first time-of-day automation after a reboot
runs 1–5 minutes late — iOS defers the trigger until the device is next active.

**Build info — use this to verify you have the latest file:**

- Commit: `1aa78f7f6b48ec085d9b0694d146922e86a4ce12`
- Built (UTC): 2026-12-05T10:38:48Z
- ToneZero: 10382929 bytes, SHA-256 `9197758a7f3444c7bfea54b10419fc3880313c35b779e391bd319aea2e3fdf10`

## v2.1.3

Unsigned IPA. Sideload with your own certificate.

2.1.3 fixes one wrong status indicator on the home screen.

- **The "locked-screen silence ready" line no longer shows green when it would
  refuse.** It used to look only at the silence cache. The background write
  also needs a usable original backup, so deleting the backup in Files left a
  valid cache, a green indicator and a Shortcut that failed with "no usable
  original backup". The indicator now requires both conditions, and says
  "no usable original backup" when the cache is fine but the backup is not.
  Network state is deliberately not part of this line: the locked-screen
  Shortcut raises LocalDevVPN before the action runs.

Nothing else changed. The silence path is still one write from the per-device
cache, about four seconds, in the background. No Siri phrases are registered;
use your own Shortcut.

Known behaviour, not a bug: the first time-of-day automation after a reboot
runs 1–5 minutes late — iOS defers the trigger until the device is next active.
