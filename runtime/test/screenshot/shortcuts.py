"""Fail when two menu items share a key equivalent + modifier mask.

Reads every keyEquivalent:@"x" in cocoa_bridge.mm. An item without a
setKeyEquivalentModifierMask: before the next item defaults to Command (AppKit's
default). Also requires the Screenshot item to exist with a non-empty shortcut.
"""

import re
import sys

src = open(sys.argv[1], encoding="utf-8").read()
MODS = {"Command": "cmd", "Shift": "shift", "Option": "opt", "Control": "ctrl"}
item_re = re.compile(r'keyEquivalent:@"([^"]+)"')
pairs = []
matches = list(item_re.finditer(src))
for i, m in enumerate(matches):
    end = matches[i + 1].start() if i + 1 < len(matches) else len(src)
    window = src[m.end() : min(end, m.end() + 400)]
    mask = re.search(r"setKeyEquivalentModifierMask:([^;]*);", window)
    cut = re.search(r"\[\[NSMenuItem alloc\]|addItemWithTitle", window)
    if mask and cut and cut.start() < mask.start():
        mask = None
    mods = (
        {"cmd"}
        if mask is None
        else {MODS[k] for k in MODS if "NSEventModifierFlag" + k in mask.group(1)}
    )
    line = src.count("\n", 0, m.start()) + 1
    pairs.append((m.group(1).lower(), tuple(sorted(mods)), line))

seen = {}
bad = 0
for key, mods, line in pairs:
    if (key, mods) in seen:
        print(
            "DUPLICATE shortcut %s+%s at lines %d and %d"
            % ("+".join(mods), key, seen[(key, mods)], line)
        )
        bad += 1
    seen[(key, mods)] = line
shot = re.search(r'initWithTitle:@"Screenshot"[^;]*keyEquivalent:@"([^"]+)"', src)
if not shot:
    print("Screenshot menu item with a shortcut not found")
    bad += 1
print(
    "%d shortcuts checked: %s"
    % (len(pairs), ", ".join("%s+%s" % ("+".join(m), k) for k, m, _ in pairs))
)
sys.exit(1 if bad else 0)
