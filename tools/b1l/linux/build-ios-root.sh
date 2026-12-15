#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# Linux/WSL version of tools/b1l/build-ios-root.sh: the 32 GiB case-sensitive Journaled
# HFS+ iOS 16 (20H392, iPhone X) arm64 root for USERDATA. A native arm64 userland needs
# no B1L-0250 PAC translation: the dyld cache is copied exactly as shipped.
# Run as root. Touches no phone.
#
#   build-ios-root.sh [WORK]       (default WORK=/root/s10e)
#
# Needs: WORK/ipsw-20H392/{OS,SystemOS,AppOS}.dmg as raw APFS (02-ios16-extract.sh),
# apfs-fuse, hfsprogs (mkfs.hfsplus, fsck.hfsplus), a kernel with HFS+
# (WSL: HFSPLUS_KO=/path/hfsplus.ko), cc, python3. 20H392 ships no AEA: the OS is a
# plain UDIF/LZFSE DMG and the two cryptexes are raw APFS, so no key is fetched.
# Same steps as the macOS script: truncate/mkfs.hfsplus/loop mount, apfs-fuse;
# copy-tree.py, prepare-ios-root.py unchanged.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }
work=${1:-/root/s10e}
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
ipsw="${IOS_IPSW_DIR:-$work/ipsw-20H392}"
out="$work/out"
image="${IOS_ROOT_IMAGE:-$out/ios26-userdata.hfs.img}"
log="$out/build-ios-root.log"
nc="$work/bin/nc-static"
mnt="$work/mnt"
rel=private/preboot/Cryptexes/OS/System/Library/Caches/com.apple.dyld

for t in apfs-fuse mkfs.hfsplus fsck.hfsplus cc python3; do
  command -v "$t" >/dev/null || { echo "missing $t" >&2; exit 1; }
done
for d in OS SystemOS AppOS; do [[ -f "$ipsw/$d.dmg" ]] || { echo "missing $ipsw/$d.dmg" >&2; exit 1; }; done
if ! grep -qw hfsplus /proc/filesystems; then
  modprobe hfsplus 2>/dev/null || insmod "${HFSPLUS_KO:?kernel has no HFS+; set HFSPLUS_KO to a matching hfsplus.ko}"
fi
mkdir -p "$out" "$work/bin" "$mnt"/{root,os,systemos,appos}
if [[ -e "$image" ]]; then
  old="$image.before-$(date -r "$image" +%Y%m%d-%H%M)"
  [[ ! -e "$old" ]] || { echo "$old already exists; move it away first" >&2; exit 1; }
  mv "$image" "$old"; [[ ! -e "$image.sha256" ]] || mv "$image.sha256" "$old.sha256"
  echo "earlier image kept as $old"
fi
exec > >(tee "$log") 2>&1

cleanup() {
  for m in appos systemos os; do mountpoint -q "$mnt/$m" && fusermount3 -u "$mnt/$m" || true; done
  if mountpoint -q "$mnt/root"; then sync; umount "$mnt/root" || umount -l "$mnt/root" || true; fi
}
trap cleanup EXIT

echo "== 0/7 nc-static"
cc -std=c11 -O2 -D_GNU_SOURCE -I"$repo/common/cache" -I"$repo/xnu-overlay/bsd/kern" \
  "$repo/tools/b1l/static-translate/nc-static.c" "$repo/common/cache/b2l_cache_core.c" \
  "$repo/common/cache/CacheSha.c" -o "$nc"

echo "== 1/7 raw 32 GiB case-sensitive Journaled HFS+"
truncate -s 32G "$image"
mkfs.hfsplus -s -J -v B2LIOSROOT "$image" >/dev/null

echo "== 2/7 mount"
mount -t hfsplus -o loop,force,rw "$image" "$mnt/root"
grep -E " $mnt/root hfsplus .*\brw\b" /proc/mounts >/dev/null || { echo "HFS+ root is not mounted read-write" >&2; exit 1; }
apfs-fuse "$ipsw/OS.dmg" "$mnt/os"
apfs-fuse "$ipsw/SystemOS.dmg" "$mnt/systemos"
apfs-fuse "$ipsw/AppOS.dmg" "$mnt/appos"
src_os="$mnt/os/root" src_sys="$mnt/systemos/root" src_app="$mnt/appos/root"
[[ -x "$src_os/sbin/launchd" && -d "$src_sys/System/Library/Caches/com.apple.dyld" ]] || {
  echo "unexpected source layout" >&2; exit 1; }

echo "== 3/7 copy OS"
python3 -I "$repo/tools/b1l/copy-tree.py" "$src_os" "$mnt/root" --report "$out/copy-os.json"
echo "== 4/7 copy cryptexes"
mkdir -p "$mnt/root/private/preboot/Cryptexes"
python3 -I "$repo/tools/b1l/copy-tree.py" "$src_sys" "$mnt/root/private/preboot/Cryptexes/OS" --report "$out/copy-systemos.json"
python3 -I "$repo/tools/b1l/copy-tree.py" "$src_app" "$mnt/root/private/preboot/Cryptexes/App" --report "$out/copy-appos.json"

echo "== 5/7 prepare-ios-root.py (dry run, apply, verify)"
python3 -I "$repo/scripts/prepare-ios-root.py" "$mnt/root" --dry-run
python3 -I "$repo/scripts/prepare-ios-root.py" "$mnt/root" --report "$out/prepare-report.json"
python3 -I "$repo/scripts/prepare-ios-root.py" "$mnt/root" --verify

echo "== 5b/7 dyld shared cache (arm64, shipped as-is)"
dyld_dir="$src_sys/System/Library/Caches/com.apple.dyld"
if find "$dyld_dir" -maxdepth 1 -name 'dyld_shared_cache_arm64e*' -print -quit | grep -q .; then
  echo "arm64e cache under $dyld_dir; this branch builds the arm64 userland only" >&2
  exit 1
fi
mapfile -t cache < <(find "$dyld_dir" -maxdepth 1 -name 'dyld_shared_cache_arm64*' ! -name '*.atlas' ! -name '*.symbols' | sort -V)
[[ ${#cache[@]} -ge 40 ]] || { echo "expected >=40 arm64 cache files, found ${#cache[@]}" >&2; exit 1; }
# An arm64 cache carries no pointer-auth fixups, so there is nothing to rewrite (that
# was B1L-0250, 23G90/arm64e only). Step 4 already copied it in; confirm the bytes
# survived copy-tree.py and leave them untouched.
n=0
for f in "${cache[@]}"; do
  name=$(basename "$f"); dst="$mnt/root/$rel/$name"
  [[ -f "$dst" ]] || { echo "missing target $name" >&2; exit 1; }
  cmp -s "$f" "$dst" || { echo "$name in the image is not the shipped cache" >&2; exit 1; }
  n=$((n + 1))
done
echo "arm64 cache files in place: $n"
echo "standalone Mach-Os (outside the cache, /private/var and the staged apps): arm64, no rewrite"
macho_files() {
  find "$mnt/root" -xdev -type f -size +8k ! -path '*/com.apple.dyld/*' ! -path "$mnt/root/private/var/*" -print0
  [[ ! -d "$mnt/root/private/var/staged_system_apps" ]] || find "$mnt/root/private/var/staged_system_apps" -xdev -type f -size +8k -print0
}
macho_files | xargs -0 "$nc" macho 2>/dev/null | grep -E 'MACHO TOTAL' | sort | uniq -c || true

echo "== 6/7 unmount, initialize the journal (as newfs_hfs does), fsck"
cleanup; trap - EXIT
python3 -I "$repo/tools/b1l/linux/hfs-journal-init.py" "$image"
fsck.hfsplus -f -n "$image"

echo "== 7/7 hash"
sha256sum "$image" | tee "$image.sha256"
echo "done: $image"
