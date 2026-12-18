# Maintaining ToneZero from a Linux machine

A Linux box can be the primary development machine. It cannot run Xcode, the iOS
simulator, or sign/sideload an IPA, but the GitHub Actions workflow compiles,
tests and packages the unsigned IPA on an `xcode-27` runner. GitHub is the
handoff point; the Mac is only needed for device-level work.

## What runs where

| Work | Linux | GitHub Actions | Mac (on demand) |
| --- | --- | --- | --- |
| Source, docs, release notes, localization catalogs | yes | — | — |
| Localization / strings / release-notes checks | yes | also on tag builds | — |
| `swiftc -parse` syntax check | yes | — | — |
| Swift package tests | no (Apple-only frameworks) | yes, on manual runs | yes |
| Full Xcode archive + unsigned IPA | no | yes | yes |
| Publishing a Release and updating the sideload source | yes, via `git push`/`gh` | yes, on `v*` tags | — |
| Simulator, UI rendering, real device, signing, sideload | no | — | yes |

## One-time setup on Linux

1. Install `git`, `python3` and the [GitHub CLI](https://cli.github.com/).
   A Swift toolchain is optional and is only used for syntax-only parsing.
2. Authenticate (the WorkBuddy account does **not** grant GitHub access):

   ```bash
   gh auth login
   gh auth setup-git
   ```

3. Clone the repository and open that clone as the WorkBuddy workspace:

   ```bash
   git clone https://github.com/GeekinGH/ToneZero.git
   cd ToneZero
   ```

   WorkBuddy accounts do not sync local folders between machines. The Git
   repository on GitHub is the single source of truth.

## Checks you can run locally

```bash
python3 scripts/check-localization.py
python3 scripts/check-swift-strings.py
python3 scripts/compose-release-notes.py --check vX.Y.Z   # the version you are preparing
```

For changed Swift files, syntax-only parsing works without Apple SDKs:

```bash
swiftc -parse path/to/ChangedFile.swift path/to/OtherFile.swift
```

## Full compile and tests without Xcode

Dispatch the existing build workflow manually on `main`:

```bash
gh workflow run release-unsigned.yml --ref main
gh run list --workflow release-unsigned.yml --limit 3
gh run watch <run-id>
```

A manual run builds Airlift, runs all Swift package tests, verifies the
localization catalogs, archives the app and uploads a testing IPA. It does
**not** create a Release or change the sideload source, because every publish
step is gated on a `v*` tag. Use this before merging and after any change to
Swift code, the Xcode project, or the Airlift patch.

## Day-to-day changes

1. Edit and commit on Linux; run the local checks above.
2. Push to `main`. Pushing to `main` intentionally triggers no build.
3. Dispatch the manual workflow when the change touches code or the project file.
4. Hand off to the Mac only for simulator, UI, signing, sideload or real-device
   call-recording verification. Describe the exact build and steps in the handoff.

## Releasing from Linux

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
   `ToneZero.xcodeproj/project.pbxproj` (both Debug and Release entries).
2. Put the new notes at the very top of `RELEASE_NOTES.md` as `## vX.Y.Z`.
   Only the first section is published; older sections must stay below it.
3. Run the three local checks with the new version number.
4. Commit and push the tag:

   ```bash
   git push origin main
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```

5. The tag triggers CI on `xcode-27`. It checks that the tag matches the built
   version, composes the body from the first notes section, publishes the
   unsigned IPA, and commits the updated `altstore-source.json` back to `main`.
6. Watch the run, then verify:

   ```bash
   gh run watch <run-id>
   gh release view vX.Y.Z
   curl -fsSL https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json
   git pull --ff-only origin main
   ```

## Limits and gotchas

- Local Swift tests cannot run on Linux: `ToneCore` imports `AVFoundation`,
  `AudioToolbox` and `CryptoKit`; `ToneAccess` uses `Darwin` and `AirliftFFI`.
  Use the manual CI run instead.
- `gh auth login` is needed on the Linux box for pushing and for dispatching
  workflows. The Mac's credentials do not carry over.
- Keep the IPA unsigned. Signing happens on the user's device through
  SideStore, AltStore, Feather or a similar tool.
- If a CI archive fails, fix it on Linux and re-dispatch the manual workflow;
  do not tag again until a manual run is green.
