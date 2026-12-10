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

<!-- build-info -->
