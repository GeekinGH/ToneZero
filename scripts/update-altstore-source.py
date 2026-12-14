#!/usr/bin/env python3
"""Insert or replace one version in the AltStore source.

Run by the release workflow once the unsigned IPA is published, and safe to run
by hand. It only touches `apps[].versions`, so the descriptive fields stay under
manual control:

    python3 scripts/update-altstore-source.py \
        --version 1.1.7 --build 9 \
        --url https://github.com/GeekinGH/ToneZero/releases/download/v1.1.7/ToneZero-v1.1.7-unsigned.ipa \
        --size 13700000

Re-running for the same version replaces that entry instead of adding a second
one, so a re-published release does not leave duplicates behind.
"""

import argparse
import datetime
import json
import os
import sys

REPO = "https://github.com/GeekinGH/ToneZero"
DEFAULT_BUNDLE = "com.tonezero.app"


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file", default="altstore-source.json")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--url", required=True, help="direct download URL of the IPA")
    parser.add_argument("--size", required=True, type=int, help="IPA size in bytes")
    parser.add_argument("--date", help="ISO 8601 UTC timestamp; defaults to now")
    # Native call recording first shipped in iOS 18.1; 18.0 has no tones.
    parser.add_argument("--min-os", default="18.1")
    parser.add_argument("--bundle", default=DEFAULT_BUNDLE)
    parser.add_argument("--keep", type=int, default=20, help="versions to retain")
    parser.add_argument("--notes", help="release notes; defaults to a link to the release")
    return parser.parse_args()


def main():
    args = parse_args()

    if not os.path.exists(args.file):
        sys.exit(f"{args.file} not found")
    if args.size <= 0:
        sys.exit(f"refusing to write a size of {args.size} bytes")
    if not args.url.startswith("https://"):
        sys.exit(f"download URL must be https, got {args.url}")

    with open(args.file, encoding="utf-8") as handle:
        source = json.load(handle)

    apps = source.get("apps") or []
    app = next((item for item in apps if item.get("bundleIdentifier") == args.bundle), None)
    if app is None:
        sys.exit(f"no app with bundleIdentifier {args.bundle} in {args.file}")

    date = args.date or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    notes = args.notes or (
        "Unsigned build — sign it with your own certificate.\n\n"
        f"Release notes: {REPO}/releases/tag/v{args.version}"
    )

    entry = {
        "version": args.version,
        "buildVersion": args.build,
        "date": date,
        "localizedDescription": notes,
        "downloadURL": args.url,
        "size": args.size,
        "minOSVersion": args.min_os,
    }

    kept = [item for item in app.get("versions", []) if item.get("version") != args.version]
    versions = [entry] + kept
    # Newest first by timestamp: version strings do not sort reliably ("1.1.10"
    # would land before "1.1.9").
    versions.sort(key=lambda item: item.get("date", ""), reverse=True)
    app["versions"] = versions[: args.keep]

    with open(args.file, "w", encoding="utf-8") as handle:
        json.dump(source, handle, ensure_ascii=False, indent=2)
        handle.write("\n")

    print(f"{args.file}: {args.version} ({args.build}), {args.size} bytes, "
          f"{len(app['versions'])} version(s) listed")


if __name__ == "__main__":
    main()
