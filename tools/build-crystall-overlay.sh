#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Builds crystall-overlay-x64.dll (crystall-overlay/overlay.c) with llvm-mingw into app/Madeira/arm64ec-windows: the app puts it in the place
# of Steam's gameoverlayrenderer64.dll before a Minecraft game starts, so the game's Microsoft sign-in page can be shown by iOS.
# Not tracked: a build that fails here fails the step. Run from the repository root.
set -eu
R="$(pwd)"
MINGW="${MINGW:-$R/toolchains/llvm-mingw-20260421-ucrt-macos-universal/bin}"
OUT="$R/build/crystall-overlay"
SHIP64="${SHIP_DIR:-$R/app/Madeira/arm64ec-windows}"
NAME=crystall-overlay-x64.dll
mkdir -p "$OUT" "$SHIP64"

# check_pe <file> <farm dir or "">
check_pe() {
    python3 - "$1" "$2" <<'PY'
import os, struct, sys
path, farm = sys.argv[1], sys.argv[2]
data = open(path, "rb").read()
pe = struct.unpack_from("<I", data, 0x3C)[0]
assert data[pe:pe + 4] == b"PE\0\0", "not a PE image"
m = struct.unpack_from("<H", data, pe + 4)[0]
assert m == 0x8664, "machine %#x is not x86-64" % m
opt = pe + 24
magic = struct.unpack_from("<H", data, opt)[0]
assert magic == 0x20B, "optional header magic %#x" % magic
assert struct.unpack_from("<H", data, pe + 22)[0] & 0x2000, "not a DLL"
nsec = struct.unpack_from("<H", data, pe + 6)[0]
secs = pe + 24 + struct.unpack_from("<H", data, pe + 20)[0]
sections = [struct.unpack_from("<8sIIII", data, secs + 40 * i) for i in range(nsec)]
def rva2off(rva):
    for name, vsize, vaddr, rsize, roff in sections:
        if vaddr <= rva < vaddr + max(vsize, rsize):
            return roff + rva - vaddr
    raise AssertionError("rva %#x not in a section" % rva)
dd = opt + 112
imp_rva = struct.unpack_from("<I", data, dd + 8)[0]
names = []
o = rva2off(imp_rva)
while True:
    f = struct.unpack_from("<IIIII", data, o)
    if f[3] == 0:
        break
    n = rva2off(f[3])
    names.append(data[n:data.index(b"\0", n)].decode().lower())
    o += 20
ok = {"kernel32.dll", "user32.dll"}
bad = [n for n in names if n not in ok and not n.startswith("api-ms-win-crt-")]
assert not bad, "imports outside the allowed set: %s" % bad
if farm and os.path.exists(os.path.join(farm, "ntdll.dll")):
    have = {f.lower() for f in os.listdir(farm)}
    missing = [n for n in names if not n.startswith("api-ms-win-") and n not in have]
    assert not missing, "imports the farm %s does not have: %s" % (farm, missing)
PY
}

"$MINGW/x86_64-w64-mingw32-clang" -O2 -Wall -Wextra -Werror -shared -Wl,--no-insert-timestamp -Wl,--strip-all -o "$OUT/$NAME" "$R/crystall-overlay/overlay.c"
check_pe "$OUT/$NAME" "$SHIP64"
cp "$OUT/$NAME" "$SHIP64/$NAME"
echo "::notice::$NAME built ($(wc -c < "$OUT/$NAME" | tr -d ' ') bytes)"
