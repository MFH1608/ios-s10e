#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# ipsw-launchd.sh IPSW-or-URL OUT.plist -- macOS only (hdiutil; aea for 23G90).
# Take /System/Library/xpc/launchd.plist unmodified from the IPSW's OS image, for
# scripts/build-userspace-bootstrap.py (B2L_LAUNCHD_PLIST) when no iOS root image exists,
# e.g. on a CI runner. Only the OS member is fetched (HTTP Range for a URL).
#
# 20H392 (iOS 16.7.16) stores the OS member as a plain UDIF/LZFSE DMG and ships no AEA,
# so it is attached as-is. 23G90 (iOS 26) wraps it in AEA1: then its key comes from
# Apple's public WKMS server (tools/b1l/aea-key.py) and hdiutil attaches the decrypted DMG.
set -euo pipefail
src=$1 out=$2
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON_COMMAND:-python3}"
work="$(mktemp -d)"; mnt=""
detach(){ if [[ -n "$mnt" ]]; then hdiutil detach "$mnt" -force >/dev/null 2>&1 || true; fi; rm -rf "$work"; }
trap detach EXIT
read -r name start size < <("$py" "$here/zip-member.py" "$src" --manifest-key OS)
echo "OS image $name: $size bytes at $start"
if [[ "$src" == http* ]]; then
  curl -fsS --retry 3 -r "$start-$((start + size - 1))" "$src" -o "$work/os.bin"
else
  "$py" - "$src" "$start" "$size" "$work/os.bin" <<'EOF'
import sys
src, start, size, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
with open(src, 'rb') as f, open(out, 'wb') as o:
    f.seek(start)
    while size:
        block = f.read(min(size, 1 << 24))
        if not block:
            sys.exit('IPSW ends inside the OS image')
        o.write(block)
        size -= len(block)
EOF
fi
[[ $(stat -f %z "$work/os.bin") -eq $size ]] || { echo "short OS image" >&2; exit 1; }
if [[ "$(head -c 4 "$work/os.bin")" == AEA1 ]]; then
  echo "AEA1 OS image (23G90): fetching the WKMS key"
  head -c 65536 "$work/os.bin" > "$work/os.head"
  key="$("$py" "$here/aea-key.py" "$work/os.head")"
  aea decrypt -i "$work/os.bin" -o "$work/os.dmg" -key-value "$key"
  rm -f "$work/os.bin"
else
  echo "plain OS image (20H392, no AEA): attaching the stored DMG"
  mv "$work/os.bin" "$work/os.dmg"
fi
mnt=$(hdiutil attach -plist -nobrowse -readonly "$work/os.dmg" |
  grep -A1 '<key>mount-point</key>' | grep -o '<string>.*</string>' | sed 's/<[^>]*>//g' | head -1)
[[ -n "$mnt" ]] || { echo "no mountable volume in the OS image" >&2; exit 1; }
cp "$mnt/System/Library/xpc/launchd.plist" "$out"
[[ "$(head -c 8 "$out")" == bplist00 ]] || { echo "unexpected launchd.plist" >&2; exit 1; }
shasum -a 256 "$out"
