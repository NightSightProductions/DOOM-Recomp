#!/usr/bin/env python3
# Fixes applied to the translated game code (gen/) before the iOS build. Run by ios/Makefile; safe to run repeatedly.
#   python3 ios/scripts/patch_gen.py <repo root>
import glob, os, sys

# (guest function, line after which the fix goes, the fix)
FIXES = [
    # Reloading a checkpoint crashed in or after this function, which rebuilds the controls menu's lists of key names while a
    # level loads: "Memory corruption before block!", a full keyBindingInfo table, or a bad pointer. Return at once. With the
    # skip, eight reloads in a row survived. A workaround: why it goes wrong on iOS (the Mac build is fine) is unknown, and
    # the controls menu's key list may be blank or stale.
    ("F_141106f70",
     "    c->fn = 0x141106f70ull;\n",
     "    C.rsp += 8; return;   /* ios patch_gen.py */\n"),
]

root = sys.argv[1] if len(sys.argv) > 1 else "."
files = sorted(glob.glob(os.path.join(root, "gen", "code_*.c")))
for fn, after, fix in FIXES:
    head = "void %s(CPU *c) {\n" % fn
    for path in files:
        src = open(path).read()
        start = src.find(head)
        if start < 0:
            continue
        end = src.index("\n}\n", start)
        body = src[start:end]
        if fix in body:
            break
        if body.count(after) != 1:
            sys.exit("patch_gen: %s in %s does not look as expected (different game version?)" % (fn, path))
        open(path, "w").write(src[:start] + body.replace(after, after + fix) + src[end:])
        print("patch_gen: patched %s in %s" % (fn, os.path.relpath(path, root)), file=sys.stderr)
        break
    else:
        if files:
            sys.exit("patch_gen: %s not found in gen/" % fn)
