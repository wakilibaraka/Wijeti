#!/usr/bin/env python3
"""Parity check between WijetiLocalizedStrings.Key and the .strings tables."""
import re, glob, sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENUM = os.path.join(ROOT, "Sources/WijetiMacOS/Localization/WijetiLocalizedStrings.swift")
LPROJ = os.path.join(ROOT, "Resources/WijetiLocalizedStrings.lproj")

src = open(ENUM).read()
enum_keys = set(re.findall(r'case (\w+) = "', src))

files = sorted(glob.glob(os.path.join(LPROJ, "*.strings")))
if not files:
    print("no .strings files found")
    sys.exit(1)

locales = {}
for f in files:
    ks = set()
    for line in open(f):
        m = re.match(r'"(\w+)"\s*=', line)
        if m:
            ks.add(m.group(1))
    locales[os.path.basename(f)] = ks

# all locale files share the same key set
base_name = list(locales)[0]
base = locales[base_name]
for name, ks in locales.items():
    if ks != base:
        print("MISMATCH: %s has %d keys, %s has %d keys" % (name, len(ks), base_name, len(base)))
        print("  missing:", sorted(base - ks))
        print("  extra:  ", sorted(ks - base))
        sys.exit(1)

# no orphans: every .strings key must be an enum case
orphans = base - enum_keys
if orphans:
    print("ORPHAN KEYS (in .strings but not in enum):", sorted(orphans))
    sys.exit(1)

# full coverage: every enum key must be in every locale file
missing = enum_keys - base
if missing:
    print("MISSING KEYS (in enum but not in .strings): %d" % len(missing))
    for k in sorted(missing)[:20]:
        print("   ", k)
    sys.exit(1)

print("localization OK: %d keys across %d locales" % (len(enum_keys), len(locales)))
