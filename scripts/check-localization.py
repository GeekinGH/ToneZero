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

# SwiftUI view initializers and modifiers whose first positional string
# argument is a LocalizedStringKey: Text("..."), Button("...") { }, Label("..."),
# Toggle("...", ...), .alert("...", ...), etc. These resolve through the same
# .strings catalog at runtime, but String(localized:) only catches the explicit
# calls — so a rewritten UI can ship with untranslated English literals unless
# these are checked too. A literal containing an interpolation `\(` is not a
# constant key and is skipped.
LOCALIZED_LITERAL = re.compile(
    r'\b(?:Text|Button|Label|Toggle|Section|NavigationLink|Link)\s*\(\s*"((?:[^"\\]|\\.)*)"'
)
LOCALIZED_MODIFIER = re.compile(r'\.(?:alert|confirmationDialog)\s*\(\s*"((?:[^"\\]|\\.)*)"')
# Named arguments typed as LocalizedStringKey in the app's own banner/view helpers.
LOCALIZED_NAMED = re.compile(r'\btitle:\s*"((?:[^"\\]|\\.)*)"')
# Computed properties and helper functions declared to return LocalizedStringKey
# also feed SwiftUI's catalog. Their literals appear as `return "..."`, not as a
# Text/Button argument, so a UI rewrite can ship English titles while every
# direct-literal check still passes. Capture the whole declared body, then pull
# string literals out of it.
LOCALIZED_KEY_BODY = re.compile(
    r'\b(?:var|func)\s+\w+[^\n{]*?:\s*LocalizedStringKey\s*\{(.*?)\n\s*\}',
    re.S,
)
RETURN_LITERAL = re.compile(r'\breturn\s+"((?:[^"\\]|\\.)*)"')
# App helpers whose string parameters are typed as LocalizedStringKey. Their
# literals are neither a SwiftUI view initializer nor a `title:` label.
LOCALIZED_HELPERS = (
    re.compile(r'\bcreditRow\(\s*"((?:[^"\\]|\\.)*)"'),
)

# App Shortcut phrases: interpolate the app name in Swift, but store it as the
# ${applicationName} token in AppShortcuts.strings (both key and value).
PHRASES_BLOCK = re.compile(r"phrases:\s*\[(.*?)\]", re.S)
SWIFT_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')
SWIFT_APP_TOKEN = r"\(.applicationName)"
STRINGS_APP_TOKEN = "${applicationName}"

APP_DIR = "ToneZero"

# Files whose string literals are diagnostics / internal error text / format
# strings, never UI shown to a user. They may legitimately stay English: the
# log is a developer artifact and these strings describe machine states.
NON_UI_SWIFT = {
    "ToneZero/SilenceGenerator.swift",
    "ToneZero/ToneLoudness.swift",
    "ToneZero/SilenceCache.swift",
    "ToneZero/ToneZeroLog.swift",
    "ToneZero/BackupSupport.swift",
    "ToneZero/Airlift/TendiesEngine.swift",
    "ToneZero/Airlift/TargetHostConfig.swift",
}

# Natural-language literals in otherwise UI files that are written to the log
# or used as an error's localizedDescription handed to the log, not displayed
# as a settled screen label. Kept English on purpose; listed explicitly so a
# future edit cannot quietly add an untranslated UI string.
INTERNAL_PREFIXES = (
    "pairing:",
    "log:",
    "detect:",
    "verify:",
    "silence cache:",
    "AirBeep reference",  # link label is a proper noun / brand
)

# Fragments of source code that happen to contain words (e.g. the separator
# argument in a `joined(separator:)` interpolation) are not messages.
CODE_FRAGMENT_MARKERS = ("joined(separator:", "separator:", "components(", "prefix(")

# `pairingStatus` is assigned but never rendered by any view (the pairing UI
# uses its own fixed labels), so these progress strings are not user-facing.
# They stay as exact literals; listed here so the prose sweep ignores them.
NON_UI_LITERALS = {
    "Starting local host…",
    "Broadcasting… open Settings to pair",
    "Failed: empty pairing file",
    "Advertising — open Settings › Privacy & Security › Developer Mode",
}

# A literal is a candidate UI string if it reads like English prose: spaces
# and at least one alphabetic word. Single identifiers, paths, and format-only
# strings are not.
LANGUAGE_LITERAL = re.compile(r"[A-Za-z]{2,}")
SWIFT_ALL_STRINGS = re.compile(r'"((?:[^"\\]|\\.)*)"')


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


def literal_keys():
    """Map SwiftUI LocalizedStringKey literals to the files that use them."""
    used = {}
    pattern_list = (
        LOCALIZED_LITERAL, LOCALIZED_MODIFIER, LOCALIZED_NAMED, *LOCALIZED_HELPERS
    )
    for path in swift_sources():
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        keys = []
        for pattern in pattern_list:
            keys.extend(match.group(1) for match in pattern.finditer(text))
        # A `LocalizedStringKey` return type makes every `return "..."` inside
        # that body a catalog key, including switch branches such as alert
        # titles and state headlines.
        for body in LOCALIZED_KEY_BODY.finditer(text):
            keys.extend(match.group(1) for match in RETURN_LITERAL.finditer(body.group(1)))
        for key in keys:
            # Skip interpolations and empty/whitespace-only literals —
            # neither is a constant catalog key.
            if "\\(" in key or not key.strip():
                continue
            used.setdefault(key, []).append(path)
    return used


def prose_literals():
    """All English-prose string literals in the app, mapped to their files.

    This is deliberately syntax-agnostic: instead of enumerating SwiftUI view
    names (which misses `LabeledContent`, `.navigationTitle`, helper arguments,
    plain `String` state, and every future container), it looks at every string
    literal and flags the ones that read like a sentence. Any that are not in
    the catalog and are not an explicitly allowed internal string are reported.
    """
    found = {}
    for path in swift_sources():
        normalized = path.replace(os.sep, "/")
        if normalized in NON_UI_SWIFT:
            continue
        with open(path, encoding="utf-8") as handle:
            for line_no, line in enumerate(handle, 1):
                stripped = line.strip()
                if stripped.startswith("//"):
                    continue
                for match in SWIFT_ALL_STRINGS.finditer(line):
                    value = match.group(1)
                    if "\\(" in value or not LANGUAGE_LITERAL.search(value):
                        continue
                    if " " not in value:
                        continue
                    if value in NON_UI_LITERALS:
                        continue
                    if value.startswith(INTERNAL_PREFIXES):
                        continue
                    if any(marker in value for marker in CODE_FRAGMENT_MARKERS):
                        continue
                    found.setdefault(value, []).append(f"{normalized}:{line_no}")
    return found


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

            literals = literal_keys()
            print(f"   SwiftUI literal keys referenced in Swift: {len(literals)}")
            for key in sorted(set(literals) - set(en)):
                pair_failed = True
                print(f"   !! SwiftUI literal missing from EN: {key[:90]!r} <- {literals[key]}")
            for key in sorted(set(literals) - set(zh)):
                pair_failed = True
                print(f"   !! SwiftUI literal missing from ZH: {key[:90]!r} <- {literals[key]}")

            # Syntax-agnostic backstop: any English prose literal that is not a
            # catalog key and not an allowed internal string ships untranslated.
            prose = prose_literals()
            print(f"   English prose literals in Swift (non-catalog, non-internal): {len(prose)}")
            for key in sorted(set(prose) - set(en)):
                pair_failed = True
                print(f"   !! untranslated UI prose missing from EN: {key[:90]!r} <- {prose[key]}")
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
