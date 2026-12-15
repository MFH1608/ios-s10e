#!/bin/bash
# Build the 32 GiB case-sensitive Journaled HFS+ iOS 16 (20H392, iPhone X) arm64
# root for the S10 port, following beyond2lte-ios/docs/ios-userspace-root.md.
# Run with sudo:
#
#   sudo bash build-ios-root.sh
#
# Reads the 20H392 images in ~/Developer/s10-port/ipsw-20H392 and writes
# beyond2lte-ios/out/ipsw/ios26-userdata.hfs.img (the name is kept for the rest
# of the tooling; override with IOS_ROOT_IMAGE). 20H392 ships no AEA: the OS
# member is a plain UDIF/LZFSE DMG and the two cryptexes are raw APFS containers,
# so no key is fetched. A native arm64 userland needs no B1L-0250 PAC
# translation: the dyld cache is copied exactly as shipped. Touches no phone.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
user_home=$(eval echo "~${SUDO_USER:-$USER}")
port="$user_home/Developer/s10-port"
ipsw="${IOS_IPSW_DIR:-$port/ipsw-20H392}"
tools="$port/b1l-tools"
repo="$port/beyond2lte-ios"
python="$user_home/Developer/tools/mamba/envs/s10/bin/python3"
out="$repo/out/ipsw"
image="${IOS_ROOT_IMAGE:-$out/ios26-userdata.hfs.img}"
log="$out/build-ios-root.log"

mkdir -p "$out"
# B1L-0250: an earlier image is kept, renamed with its date (nothing is deleted).
if [[ -e "$image" ]]; then
  old="$image.before-$(date -r "$image" +%Y%m%d-%H%M)"
  [[ ! -e "$old" ]] || { echo "$old already exists; move it away first" >&2; exit 1; }
  mv "$image" "$old"
  [[ ! -e "$image.sha256" ]] || mv "$image.sha256" "$old.sha256"
  echo "earlier image kept as $old"
fi
exec > >(tee "$log") 2>&1

echo "== 0/7 source images"
if [[ ! -f "$ipsw/OS.dmg" || ! -f "$ipsw/SystemOS.dmg" || ! -f "$ipsw/AppOS.dmg" ]]; then
  # If 02-ios16-extract.sh was not run, take the three plain members straight
  # from the IPSW (no AEA for 20H392). hdiutil attaches the UDIF OS/DMG and the
  # raw APFS cryptexes alike.
  src="$user_home/Downloads/iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw"
  [[ -f "$src" ]] || {
    echo "missing $src (or place raw OS/SystemOS/AppOS.dmg in $ipsw)" >&2; exit 1; }
  mkdir -p "$ipsw"
  unzip -o -q "$src" 087-86698-044.dmg 087-86593-047.dmg 087-86715-047.dmg -d "$ipsw"
  mv "$ipsw/087-86698-044.dmg" "$ipsw/OS.dmg"
  mv "$ipsw/087-86593-047.dmg" "$ipsw/SystemOS.dmg"
  mv "$ipsw/087-86715-047.dmg" "$ipsw/AppOS.dmg"
  chown -R "${SUDO_USER:-root}" "$ipsw"
fi
ls -la "$ipsw"/OS.dmg "$ipsw"/SystemOS.dmg "$ipsw"/AppOS.dmg

attached=()
cleanup() {
  # Clean unmount first so the HFS journal is closed; force only as a fallback.
  for m in "${attached[@]:-}"; do
    [[ -n "$m" ]] || continue
    hdiutil detach "$m" >/dev/null 2>&1 || hdiutil detach -force "$m" >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

# attach IMAGE [options...] -> prints the mount point. Runs in $(...), so the
# caller records the mount point for cleanup.
attach() {
  local mnt
  mnt=$(hdiutil attach -plist -nobrowse -owners on "$@" |
    grep -A1 '<key>mount-point</key>' | grep -o '<string>.*</string>' | sed 's/<[^>]*>//g' | head -1)
  [[ -n "$mnt" ]] || { echo "attach failed: $*" >&2; exit 1; }
  echo "$mnt"
}

echo "== 1/7 create raw 32 GiB case-sensitive Journaled HFS+"
hdiutil create -size 32g -layout NONE -fs "Case-sensitive Journaled HFS+" \
  -volname B2LIOSROOT -type UDTO -o "$out/ios26-userdata.hfs"
mv "$out/ios26-userdata.hfs.cdr" "$image"
chown "${SUDO_USER:-root}" "$image"

echo "== 2/7 attach images"
root=$(attach -readwrite -imagekey diskimage-class=CRawDiskImage "$image"); attached+=("$root")
os=$(attach -readonly "$ipsw/OS.dmg"); attached+=("$os")
sysos=$(attach -readonly "$ipsw/SystemOS.dmg"); attached+=("$sysos")
appos=$(attach -readonly "$ipsw/AppOS.dmg"); attached+=("$appos")
echo "root=$root os=$os systemos=$sysos appos=$appos"
mdutil -i off "$root" >/dev/null 2>&1 || true   # no Spotlight index written into the iOS root
[[ -x "$os/sbin/launchd" && -d "$sysos/System/Library/Caches/com.apple.dyld" ]] || {
  echo "unexpected source layout" >&2; exit 1; }

echo "== 3/7 copy OS"
"$python" -I "$tools/copy-tree.py" "$os" "$root" --report "$out/copy-os.json"
echo "== 4/7 copy cryptexes"
mkdir -p "$root/private/preboot/Cryptexes"
"$python" -I "$tools/copy-tree.py" "$sysos" "$root/private/preboot/Cryptexes/OS" --report "$out/copy-systemos.json"
"$python" -I "$tools/copy-tree.py" "$appos" "$root/private/preboot/Cryptexes/App" --report "$out/copy-appos.json"

echo "== 5/7 prepare-ios-root.py (dry run, apply, verify)"
"$python" -I "$repo/scripts/prepare-ios-root.py" "$root" --dry-run
"$python" -I "$repo/scripts/prepare-ios-root.py" "$root" --report "$out/prepare-report.json"
"$python" -I "$repo/scripts/prepare-ios-root.py" "$root" --verify

echo "== 5b/7 dyld shared cache (arm64, shipped as-is)"
# 20H392 carries only dyld_shared_cache_arm64 (+ .01.. subfiles). An arm64 cache
# has no pointer-auth fixups, so there is nothing to rewrite (B1L-0250 was
# 23G90/arm64e only). Step 4 already copied it in; confirm the bytes survived
# copy-tree.py and leave them untouched.
dyld_dir="$sysos/System/Library/Caches/com.apple.dyld"
rel=private/preboot/Cryptexes/OS/System/Library/Caches/com.apple.dyld
if compgen -G "$dyld_dir/dyld_shared_cache_arm64e*" >/dev/null; then
  echo "arm64e cache under $dyld_dir; this branch builds the arm64 userland only" >&2
  exit 1
fi
cache=()
shopt -s nullglob
for f in "$dyld_dir"/dyld_shared_cache_arm64*; do
  case "$f" in *.atlas|*.symbols) continue;; esac
  cache+=("$f")
done
shopt -u nullglob
[[ ${#cache[@]} -ge 40 ]] || { echo "expected >=40 arm64 cache files, found ${#cache[@]}" >&2; exit 1; }
n=0
for f in "${cache[@]}"; do
  name=$(basename "$f"); dst="$root/$rel/$name"
  [[ -f "$dst" ]] || { echo "missing target $name" >&2; exit 1; }
  cmp -s "$f" "$dst" || { echo "$name in the image is not the shipped cache" >&2; exit 1; }
  n=$((n + 1))
done
echo "arm64 cache files in place: $n"
echo "standalone Mach-Os (outside the cache, /private/var and the staged apps): arm64, no rewrite"
nc="$tools/static-translate/nc-static"
if [[ -x "$nc" ]]; then
  macho_files() {
    find "$root" -xdev -type f -size +8k ! -path '*/com.apple.dyld/*' ! -path "$root/private/var/*" -print0
    [[ ! -d "$root/private/var/staged_system_apps" ]] || find "$root/private/var/staged_system_apps" -xdev -type f -size +8k -print0
  }
  macho_files | xargs -0 "$nc" macho 2>/dev/null | grep -E 'MACHO TOTAL' | sort | uniq -c || true
fi

echo "== 6/7 unmount and fsck"
sync
cleanup; attached=()
dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$image" | awk 'NR==1{print $1}')
attached+=("$dev")
fsck_hfs -fn "$dev"
cleanup; attached=()

echo "== 7/7 hash"
shasum -a 256 "$image" | tee "$out/ios26-userdata.hfs.img.sha256"
echo "done: $image"