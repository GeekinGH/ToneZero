#!/bin/bash
# Local pre-CI compile check.
#
# Runs the same xcodebuild archive invocation the release workflow uses, so a
# compile error surfaces here instead of after a 9-10 minute CI round trip.
#
# Run this from a normal Terminal window. macOS refuses to nest sandboxes, and
# both xcodebuild's SwiftPM manifest evaluation and the SwiftUI macro plugin
# server apply their own, so a run started from inside another sandbox dies with
# "sandbox-exec: sandbox_apply: Operation not permitted" before compiling
# anything. When that is detected the script lifts those two inner sandboxes for
# its own run only and restores the setting on exit — see step 2b.
#
# Usage:
#   bash scripts/local-build-check.sh            # compile check
#   bash scripts/local-build-check.sh --ipa      # also package an unsigned IPA
#   bash scripts/local-build-check.sh --ipa --beta "beta 4"
#                                                # test build: 3.0.0-beta.<build>
#   EXPECTED_XCODE=27.0 bash scripts/...         # pin the toolchain (default)
#
# Exit code 0 means the archive built; 1 means it failed. The full log path is
# printed either way.
set -uo pipefail

MAKE_IPA="${MAKE_IPA:-0}"
# Empty means a normal build. A label is written into the built Info.plist as
# `ToneZeroBetaLabel`, which the app shows next to its version — so a test build
# installed on the phone says so, and no source edit or version bump is needed
# per beta. Nothing in the project sets this key, so a release cannot carry it.
#
# A beta build ALSO gets a pre-release marketing version
# `<MARKETING_VERSION>-beta.<CURRENT_PROJECT_VERSION>` (e.g. 3.0.0-beta.49).
# The release keeps the plain MARKETING_VERSION (3.0.0), so a side-load source
# orders the release above every beta of it and offers an install instead of
# "Open". The project file is never edited for this; the override is passed
# to xcodebuild for the archive only.
BETA_LABEL=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ipa) MAKE_IPA=1 ;;
    --beta) shift; BETA_LABEL="${1:-beta}" ;;
    --beta=*) BETA_LABEL="${1#--beta=}" ;;
    *) echo "[WARN] unknown argument: $1" ;;
  esac
  shift
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

EXPECTED_XCODE="${EXPECTED_XCODE:-27.0}"
ARCHIVE="${ARCHIVE_PATH:-/tmp/tonezero-local.xcarchive}"
LOG="${BUILD_LOG:-/tmp/tonezero-local-build.log}"
XCFRAMEWORK="Vendor/AirCard/AirliftFFI.xcframework"

fail() { printf '\n[FAIL] %s\n' "$1" >&2; exit 1; }

# --- 1. Toolchain parity with the release workflow -------------------------
command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Install Xcode and run: sudo xcode-select -s /Applications/Xcode.app"

ACTUAL_XCODE="$(xcodebuild -version 2>/dev/null | head -n 1 | awk '{print $2}')"
if [ "$ACTUAL_XCODE" != "$EXPECTED_XCODE" ]; then
  echo "[WARN] local Xcode is $ACTUAL_XCODE, release workflow uses $EXPECTED_XCODE."
  echo "       Results may differ; CI remains the publishing authority."
else
  echo "[OK]   Xcode $ACTUAL_XCODE (matches CI)"
fi
echo "[OK]   SDK $(xcrun --sdk iphoneos --show-sdk-version)"

# --- 2. Airlift static library --------------------------------------------
# CI rebuilds this from AirCard-iOS source every release and never commits it,
# so a fresh clone has nothing to link against. Build it once and reuse it.
if [ ! -d "$XCFRAMEWORK" ]; then
  echo "[..]   $XCFRAMEWORK missing, building it (needs rustup + cargo)"
  command -v cargo >/dev/null 2>&1 || fail "cargo not found. Install Rust: https://rustup.rs and add the iOS targets:
       rustup target add aarch64-apple-ios aarch64-apple-ios-sim"
  bash scripts/build-airlift-xcframework.sh || fail "Airlift build failed (see output above)"
else
  echo "[OK]   $XCFRAMEWORK present, reusing cached build"
fi

# --- 2b. Nested-sandbox workaround ---------------------------------------
# Two inner sandboxes block a build started from inside another sandbox:
#   * SwiftPM runs Package.swift inside sandbox-exec when resolving packages.
#   * swiftc runs the macro plugin server inside sandbox-exec (SwiftUI's
#     @State / #Preview live in a macro).
# Neither can nest, so both fail with "Operation not permitted" before a single
# line of app code is compiled. When this script itself is sandboxed, lift the
# two and put the Xcode default back afterwards.
SWIFT_SANDBOX_SETTINGS=()
MANIFEST_SANDBOX_PREV=""
MANIFEST_SANDBOX_TOUCHED=0

restore_manifest_sandbox() {
  [ "$MANIFEST_SANDBOX_TOUCHED" -eq 1 ] || return 0
  if [ -n "$MANIFEST_SANDBOX_PREV" ]; then
    defaults write com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox -bool "$MANIFEST_SANDBOX_PREV"
  else
    defaults delete com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox 2>/dev/null || true
  fi
}
trap restore_manifest_sandbox EXIT

if sandbox-exec -p '(version 1) (allow default)' /usr/bin/true >/dev/null 2>&1; then
  echo "[OK]   no outer sandbox, every build sandbox stays on"
else
  echo "[..]   outer sandbox detected, lifting the SwiftPM manifest + macro plugin sandboxes"
  MANIFEST_SANDBOX_PREV="$(defaults read com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox 2>/dev/null || true)"
  defaults write com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox -bool YES
  MANIFEST_SANDBOX_TOUCHED=1
  SWIFT_SANDBOX_SETTINGS+=('OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox')
fi

# --- 3. Archive with the exact CI settings --------------------------------
PROJECT_VERSION=$(grep -m 1 "MARKETING_VERSION" ToneZero.xcodeproj/project.pbxproj | sed 's/.*= //; s/;//')
PROJECT_BUILD=$(grep -m 1 "CURRENT_PROJECT_VERSION" ToneZero.xcodeproj/project.pbxproj | sed 's/.*= //; s/;//')
BETA_VERSION_OVERRIDE=()
if [ -n "$BETA_LABEL" ]; then
  BETA_MARKETING="${PROJECT_VERSION}-beta.${PROJECT_BUILD}"
  BETA_VERSION_OVERRIDE=("MARKETING_VERSION=${BETA_MARKETING}")
  echo "[..]   beta marketing version: $BETA_MARKETING"
fi
echo "[..]   building archive, log: $LOG"
rm -rf "$ARCHIVE"
xcodebuild archive \
  -project ToneZero.xcodeproj \
  -scheme ToneZero \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ${BETA_VERSION_OVERRIDE[@]+"${BETA_VERSION_OVERRIDE[@]}"} \
  ${SWIFT_SANDBOX_SETTINGS[@]+"${SWIFT_SANDBOX_SETTINGS[@]}"} > "$LOG" 2>&1
RC=$?

# The build rewrites SHA256SUMS for the locally built library; keep the tree
# clean because that file tracks the CI-built binaries, not this one.
git checkout -- Vendor/AirCard/SHA256SUMS 2>/dev/null || true

if [ $RC -ne 0 ]; then
  echo
  echo "================ ERRORS ================"
  grep -E "error:" "$LOG" | sort -u | head -n 30
  echo "========================================"
  echo "Full log: $LOG"
  fail "archive failed (exit $RC)"
fi

# Surface warnings too; they never fail the build but they drift into errors.
WARNINGS=$(grep -c "warning:" "$LOG" || true)
echo "[OK]   archive built (${WARNINGS} warnings, see $LOG)"

# --- 4. Report the shipped version ---------------------------------------
APP="$ARCHIVE/Products/Applications/ToneZero.app/Info.plist"
if [ -f "$APP" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP")
  BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP")
  echo "[OK]   version $VERSION (build $BUILD)"

  EXPECTED_VERSION="$PROJECT_VERSION"
  if [ -n "$BETA_LABEL" ]; then
    EXPECTED_VERSION="${PROJECT_VERSION}-beta.${PROJECT_BUILD}"
  fi
  if [ "$VERSION" != "$EXPECTED_VERSION" ]; then
    echo "[WARN] built $VERSION but expected $EXPECTED_VERSION"
  fi

  TAG=$(git describe --tags --exact-match 2>/dev/null || true)
  if [ -n "$TAG" ] && [ "$TAG" != "v$VERSION" ]; then
    echo "[WARN] checked out tag $TAG does not match version $VERSION"
    echo "       Remember to bump MARKETING_VERSION before tagging."
  fi
fi

echo
echo "Local pre-check passed. Push the code, then push the v* tag to publish."

# --- 5. Optional: beta label, then an unsigned IPA for a side-loading tool --
# The release workflow builds its own IPA; this one exists so a test build can
# be installed without a CI round trip. It is byte-for-byte the archived app,
# just wrapped in Payload/ the way every side-loading tool expects.
if [ -n "$BETA_LABEL" ]; then
  # Added after the archive and before packaging: the app is unsigned here, so
  # editing its Info.plist cannot invalidate a signature. The app reads the key
  # and appends it to the version it displays.
  /usr/libexec/PlistBuddy -c "Delete :ToneZeroBetaLabel" "$APP" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :ToneZeroBetaLabel string $BETA_LABEL" "$APP" \
    || fail "could not write the beta label into $APP"
  echo "[OK]   beta label: $BETA_LABEL"
fi

if [ "$MAKE_IPA" = "1" ] || [ "${MAKE_IPA:-0}" = "1" ]; then
  IPA="${IPA_PATH:-/tmp/ToneZero-local.ipa}"
  APP_BUNDLE="$(dirname "$APP")"
  STAGE="$(mktemp -d)"
  mkdir -p "$STAGE/Payload"
  cp -R "$APP_BUNDLE" "$STAGE/Payload/"
  rm -f "$IPA"
  ( cd "$STAGE" && /usr/bin/zip -qry "$IPA" Payload )
  rm -rf "$STAGE"
  echo "[OK]   unsigned IPA: $IPA ($(du -h "$IPA" | cut -f1 | tr -d ' '))"
  echo "       Install it with your side-loading tool; it is not signed."
fi
