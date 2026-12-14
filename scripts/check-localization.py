#!/usr/bin/env python3
"""Validate the .strings catalog pairs and their use from Swift sources.

Two catalogs are checked:

* ``Localizable.strings`` — the app UI. Every ``String(localized:)`` key used
  in Swift must exist in both languages.
* ``AppShortcuts.strings`` — the Siri phrases. Every phrase declared in an
  ``AppShortcutsProvider.phrases`` array must exist (normalized) in both
  languages, every utterance must carry the application-name token in both its
  key and value (Xcode 15+ validation), and neither catalog may drift from the
  Swift declarations.

For each pair the script checks that both files parse as ``key = value;``
entries, that their key sets are identical, that no key is duplicated, and
that %-style format placeholders line up between the languages. Run from the
repository root:

    python3 scripts/check-localization.py
"""

import os
import re
import sys

ENTRY = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')
BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.S)
LINE_COMMENT = re.compile(r"//[^\n]*")
# Group 1 is the explicit argument position, group 2 the conversion character.
# Keeping them separate lets us compare by position instead of by the order the
# placeholders happen to appear in: Chinese legitimately reorders them, e.g.
# "%1$d of %2$d" becomes "%2$d 个文件里有 %1$d 个".
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?([@sduf])")
LOCALIZED_CALL = re.compile(r'String\(localized:\s*"((?:[^"\\]|\\.)*)"')

# App Shortcut phrases: interpolate the app name in Swift, but store it as the
# ${applicationName} token in AppShortcuts.strings (both key and value).
PHRASES_BLOCK = re.compile(r"phrases:\s*\[(.*?)\]", re.S)
SWIFT_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')
SWIFT_APP_TOKEN = r"\(.applicationName)"
STRINGS_APP_TOKEN = "${applicationName}"

APP_DIR = "ToneZero"


def parse(path):
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    text = LINE_COMMENT.sub("", BLOCK_COMMENT.sub("", text))

    entries = {}
    duplicates = []
    for match in ENTRY.finditer(text):
        key, value = match.group(1), match.group(2)
        if key in entries:
            duplicates.append(key)
        entries[key] = value

    residual = ENTRY.sub("", text).strip()
    return entries, duplicates, residual


def placeholders(value):
    """Map argument position to conversion type.

    Unnumbered placeholders are assigned positions in encounter order, exactly
    as String(format:) does. Comparing this map rather than the raw sequence
    still catches a missing or mistyped argument while allowing translations
    to reorder the phrases.
    """
    result = {}
    next_implicit = 1
    for match in PLACEHOLDER.finditer(value):
        position = int(match.group(1)) if match.group(1) else next_implicit
        if match.group(1) is None:
            next_implicit += 1
        result[position] = match.group(2)
    return result


def swift_sources():
    """Swift files under the app directory, skipping .lproj catalogs."""
    for root, dirs, files in os.walk(APP_DIR):
        dirs[:] = [d for d in dirs if not d.endswith(".lproj")]
        for name in files:
            if name.endswith(".swift"):
                yield os.path.join(root, name)


def used_keys():
    """Map each `String(localized:)` key to the files that use it."""
    used = {}
    for path in swift_sources():
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        for match in LOCALIZED_CALL.finditer(text):
            used.setdefault(match.group(1), []).append(path)
    return used


def declared_phrases():
    """Map each normalized App Shortcut phrase to the files declaring it."""
    used = {}
    for path in swift_sources():
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        for block in PHRASES_BLOCK.finditer(text):
            for literal in SWIFT_STRING.finditer(block.group(1)):
                phrase = literal.group(1)
                if SWIFT_APP_TOKEN not in phrase:
                    continue
                key = phrase.replace(SWIFT_APP_TOKEN, STRINGS_APP_TOKEN)
                used.setdefault(key, []).append(path)
    return used


def main():
    pairs = [
        (
            "ToneZero/en.lproj/Localizable.strings",
            "ToneZero/zh-Hans.lproj/Localizable.strings",
            "localizable",
        ),
        (
            "ToneZero/en.lproj/AppShortcuts.strings",
            "ToneZero/zh-Hans.lproj/AppShortcuts.strings",
            "appshortcuts",
        ),
    ]
    failed = False

    for en_path, zh_path, kind in pairs:
        print(f"== {en_path} <-> {zh_path}")
        pair_failed = False
        en, en_dups, en_residual = parse(en_path)
        zh, zh_dups, zh_residual = parse(zh_path)
        print(f"   EN keys: {len(en)}  ZH keys: {len(zh)}")

        if en_residual:
            pair_failed = True
            print(f"   !! unparsed content in EN: {en_residual[:300]!r}")
        if zh_residual:
            pair_failed = True
            print(f"   !! unparsed content in ZH: {zh_residual[:300]!r}")
        for key in en_dups:
            pair_failed = True
            print(f"   !! duplicate EN key: {key[:80]!r}")
        for key in zh_dups:
            pair_failed = True
            print(f"   !! duplicate ZH key: {key[:80]!r}")

        for key in sorted(set(en) - set(zh)):
            pair_failed = True
            print(f"   !! missing in ZH: {key[:90]!r}")
        for key in sorted(set(zh) - set(en)):
            pair_failed = True
            print(f"   !! missing in EN: {key[:90]!r}")

        for key in sorted(set(en) & set(zh)):
            en_ph = placeholders(en[key])
            zh_ph = placeholders(zh[key])
            if en_ph != zh_ph:
                pair_failed = True
                print(f"   !! placeholder mismatch {key[:70]!r}: en={en_ph} zh={zh_ph}")

        if kind == "localizable":
            # Every String(localized:) key referenced from Swift must exist in
            # both catalogs, otherwise that string ships untranslated.
            used = used_keys()
            print(f"   String(localized:) keys referenced in Swift: {len(used)}")
            for key in sorted(set(used) - set(en)):
                pair_failed = True
                print(f"   !! referenced but missing from EN: {key[:90]!r} <- {used[key]}")
            for key in sorted(set(used) - set(zh)):
                pair_failed = True
                print(f"   !! referenced but missing from ZH: {key[:90]!r} <- {used[key]}")
        elif kind == "appshortcuts":
            phrases = declared_phrases()
            print(f"   App Shortcut phrases declared in Swift: {len(phrases)}")
            for key in sorted(set(phrases) - set(en)):
                pair_failed = True
                print(f"   !! phrase declared in Swift but missing from EN: {key[:90]!r} <- {phrases[key]}")
            for key in sorted(set(phrases) - set(zh)):
                pair_failed = True
                print(f"   !! phrase declared in Swift but missing from ZH: {key[:90]!r} <- {phrases[key]}")
            for key in sorted(set(en) - set(phrases)):
                pair_failed = True
                print(f"   !! EN utterance not declared in Swift (drift): {key[:90]!r}")
            for key in sorted(set(zh) - set(phrases)):
                pair_failed = True
                print(f"   !! ZH utterance not declared in Swift (drift): {key[:90]!r}")
            # Xcode 15+ rejects an utterance whose key or value lacks the token.
            for key, value in en.items():
                if STRINGS_APP_TOKEN not in key or STRINGS_APP_TOKEN not in value:
                    pair_failed = True
                    print(f"   !! EN utterance missing applicationName token: {key[:90]!r}")
            for key, value in zh.items():
                if STRINGS_APP_TOKEN not in key or STRINGS_APP_TOKEN not in value:
                    pair_failed = True
                    print(f"   !! ZH utterance missing applicationName token: {key[:90]!r}")

        if not pair_failed:
            print("   OK: identical keys, no duplicates, placeholders consistent, all Swift references present")
        failed = failed or pair_failed

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
