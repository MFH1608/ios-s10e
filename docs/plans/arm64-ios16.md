# Retarget plan: iOS 16.7.16 arm64 (iPhone X) instead of iOS 26 arm64e

Status: **plan / work-in-progress on branch `ios16-arm64`**. Nothing here is proven on
hardware yet, and no Apple identity value below is guessed: every value marked
`[DERIVE]` must be read out of the target IPSW before it is written into the tree.

## 1. Why this branch exists

Exynos 9820 (ARMv8.2-A) has **no PAC** (`FEAT_PAuth` absent). Every `PACIA`/`RETAA`/
`BRAA`/`LDAPR` traps and is emulated in `xnu-overlay/osfmk/arm64/b2l_arm64e_compat.c`
(~11 us per trap). The port is calibrated on an **arm64e** userland (iOS 26.6.2,
`23G90`, `iPhone17,2`), so that emulation plus the offline translation of the
arm64e dyld cache is part of the boot path.

The goal is to run a **plain arm64** userland, which needs none of that emulation.

Apple shipped the last arm64 iPhone/iPadOS releases here:

| Target | Identity | Build | Notes |
| --- | --- | --- | --- |
| **iOS 16.7.16** | **iPhone X `iPhone10,3` (D22AP)** | **`20H392`** | chosen here: 19.5:9 phone UI, closest to the S10e panel |
| iOS 16.7.16 | iPhone 8 `iPhone10,1` (D20AP) | `20H392` | 16:9, proven by `devilAPI/ios-sailfish` |
| iPadOS 17.7.11 | iPad 6th gen `iPad7,5` | `21H461` | tablet UI, newer |
| iPadOS 18.7.10 | iPad 7th gen `iPad7,11` | `22H374` | newest arm64, tablet UI |

This matches UniXNU's own guidance ("use an arm64 profile; iOS/iPadOS 18 are the last
arm64 releases") and the S7 `herolte` reference already documented in
`docs/gpu/herolte-reference.md`: **iOS 16.7.16 (iPhone X), XNU 8796**.

Source IPSW (verified reachable, 6 171 035 648 bytes):

```
https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77006/1158E502-D76D-4226-AA06-ED5E30CD1111/iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw
```

## 2. Honest cost: this is a re-port, not a config switch

`docs/plans/initial-plan.md` already says it: *"Keep exactly this version: the patches
are calibrated on it, and another version moves everything."* Re-read the scope:

- **~120 numbered patches** in `patches/` are applied to one pinned XNU
  (`ac9718f`, xnu-12377 = the iOS 26 kernel) and many shims verify the exact **23G90**
  shared-cache word/address before acting.
- Those shims are **self-guarding** (mismatch → skip), which is good: on a 16.7.16
  cache they become inert instead of corrupting anything. But the ones *needed* for
  bring-up must be **re-derived against the 20H392 cache** — that is the real work.

### Kernel shims whose constants are 23G90-specific (must be re-derived)

| File | What is pinned to 23G90 |
| --- | --- |
| `xnu-overlay/bsd/dev/b2l_hakios_apple80211.c` | IO80211 builder `0x25d48006c`, ASSOCIATE 908/5528-byte layouts, event fields |
| `xnu-overlay/iokit/Kernel/arm/B2LMetalAccel.cpp`, `userspace/metal/*`, `userspace/metal/scion/*` | Metal `MTLAddDevice 0x18612ab04`, `sliceIDForDevice:`, `-targetDeviceArchitecture` |
| `userspace/b2l_accel_gles.c` | QuartzCore `0x183f3bdcc` GLES/Metal branch words |
| `xnu-overlay/bsd/kern/b2l_amfi_constraint.h` | dyld 23G90 bit 6 (`ALLOW_LIBRARY_INTERPOSING`) |
| `xnu-overlay/bsd/kern/b2l_kbd_dictation.h` | two UIKit methods in `dyld_shared_cache_arm64e.03` |
| `xnu-overlay/bsd/kern/b2l_exec_bluetooth.h`, `B2LBluetooth.cpp` | bluetoothd 23G90 addresses/layouts |
| `xnu-overlay/iokit/Kernel/arm/b2l_amfi_cache_pins.h` | "development pins for iPhone17,2 / 23G90 extensions.plist" |
| `xnu-overlay/iokit/Kernel/arm/B2LPlatformExpert.cpp` | forces root compatible `D94AP`, `hw.model iPhone17,2`, `/product` product-id 0x2b (D94's), audio acoustic-id `8017` |
| `xnu-overlay/bsd/kern/b2l_profile_cache.h` | regenerates MG after `hw.model` becomes `D94AP` |
| `userspace/system-app-bootstrap.m`, `userspace/b2l-runtime-mode.h` | gate on `iPhone17,2` / `23G90` |

## 3. Two strategies

### A. Keep the iOS 26 kernel (xnu-12377), swap in the 16.7.16 arm64 userland
- Cheapest for the patch series: **no rebase**. `MASTER.arm64.b2l` is already
  `machine "arm64"`; `b2l_arm64e_compat` is a boot-arg runtime layer, so it simply
  stays off.
- Risk: kernel (iOS 26) and userland (iOS 16) generations differ. Most 23G90 shims go
  inert; ABI/kext/MobileGestalt/launchd differences are unknown until booted.

### B. Downgrade XNU to xnu-8796 (the iOS 16 generation) — what the S7 did
- Generation-matched (kernel + userland both 16.x), which is how UniXNU's arm64
  profiles are built.
- Cost: **rebase the entire 120+ patch series** from xnu-12377 → xnu-8796, then
  re-derive every shim above. This is a months-scale effort, not a patch.

Recommendation: try **A** first as an experiment (cheap, reversible), keep **B** as the
fallback, and only commit to B if A's boot fails for generation reasons.

## 4. Is the arm64e translation actually the bottleneck?

Worth checking before spending the effort, because the fork **already** removes most of
the arm64e cost offline:

- `tools/b1l/static-translate/nc-static.c` converts the Apple cache ahead of time
  (`nc-static apply`; B1L-0250 converted ~41.5 M cache words) — trays the kernel no
  longer takes.
- `scripts/unsign-branches.py` rewrites `BRAA`/`RETAA`/`LDAPR` in **our own** Mach-Os
  (Metal/GL). Its own note: B1L-0102 converted Mesa atomics that trapped ~700 000
  times a boot.

So the residual trap rate after static translation is unknown but likely well below
"every instruction". The fork's own notes put other, **version-independent** costs in
front: the 4 KiB-page → 16 KiB slide-page code-signature path, the CPU copy of the
frame to the panel (~9 ms), and DVFS. Those are untouched by moving to iOS 16.

Action: measure the *actual* trap count on the current 23G90 boot
(`b2l_arm64e_compat_snapshot`, `docs/arm64e-runtime.md`) and the static-translate
coverage before committing weeks to the re-port. If traps are already rare and the lag
is the framebuffer copy, iOS 16 will not make it faster.

## 5. Mechanical changes (safe, do first)

These do not depend on the deep re-port and can land on this branch early.

1. **`userspace/b2l-runtime-mode.h`** — retarget the gate:
   `hw.machine` `iPhone17,2` → `iPhone10,3`; `ProductBuildVersion` `23G90` → `20H392`;
   drop the `b2l_arm64e_compat=1` requirement (that is the whole point).
   *Depends on §6 identity: `hw.machine` comes from the device tree, so this is only
   consistent once `uefi/XnuLoader/DeviceTree.c` is updated too.*
2. **`.github/workflows/build-boot.yml`** — `IPSW_URL` → the 20H392 URL above; rename
   the "23G90 launchd.plist" cache key/steps to `20H392` so the bootstrap
   (`scripts/build-userspace-bootstrap.py`) is derived from the 16.7.16 image.
   **Keep** the KDK and `SDKVERSION=26.5`: the kernel is still xnu-12377 (strategy A).
3. **`tools/b1l/linux/build-ios-root.sh`** — **done** (`ae873a0`): reads
   `WORK/ipsw-20H392`, takes the **arm64** cache (`dyld_shared_cache_arm64` + 42
   subfiles, 43 total), asserts no `_arm64e` cache exists, and copies it as shipped
   instead of running `nc-static apply` (B1L-0250) / the MediaServices `nop-call`.
   The macOS `tools/b1l/build-ios-root.sh` is **now retargeted too**: 20H392, no AEA
   (unzips the three plain members and lets `hdiutil` attach the UDIF/raw-APFS images),
   same arm64-cache assertion, name kept `ios26-userdata.hfs.img` (override
   `IOS_ROOT_IMAGE`). `tools/b1l/install-translated-cache.sh` refuses a root without an
   arm64e cache so it cannot be run against the arm64 image.
4. **`scripts/b2l_board.py`**, **`tools/b1l/board.sh`**, `uefi/XnuLoader/BoardDisplay.h`
   — display profile. iPhone X is 375×812 pt @3x = 1125×2436 px, which is *larger* than
   the 1080×2280 panel; the current beyond0lte canvas (880×1912 @2x) is the
   iPhone17,2 layout. Choose deliberately (see §7), do not guess.

## 6. Identity values that must be derived `[DERIVE]`

Do not hard-code these from memory. Read them from the 16.7.16 IPSW.

**Derived (from `Firmware/all_flash/DeviceTree.d22ap.im4p`, 20H392), now in the tree:**

| Property | D94 (iOS 26, old) | **D22 (iPhone X, new)** |
| --- | --- | --- |
| `target-type` (root) | `D94` | **`D22`** |
| `hw.machine` / `model` | `iPhone17,2` | **`iPhone10,3`** |
| `product-name` / `product-description` | `iPhone 16 Pro Max` | **`iPhone X`** |
| `artwork-device-subtype` | `2868` (0xb34) | **`2436` (0x984)** |
| `artwork-scale-factor` | 3 (presented @2x here) | **3 (presented @2x here)** |
| `product-id` (20 bytes) | `T8tXo…` | **`fd 07 9b 29 81 44 a7 de b4 d7 c8 7f ef 3e b4 74 d8 f0 e7 eb`** |
| `/product/audio` `acoustic-id` | `0x1f51` (8017) | **absent** (no such node) |

Consequences already applied: `artwork-device-subtype` = 2436 in
`uefi/XnuLoader/DeviceTree.c`; `B2LPlatformExpert.cpp` forces `D22AP`/`iPhone10,3`
and the D22 `product-id`; the `acoustic-id` injection is now off by default
(`b2l_audio_acoustic=1` restores the D94 `8017`), because iOS 16's D22AP tree has
none and that generation identifies the phone by `product-id`.

Still to check against the image (not guessed):

- `graphics-featureset-class` — **confirmed**: the 20H392 d22ap tree says `APPLE4`
  (fallbacks `APPLE3:APPLE3v1:APPLE2:APPLE1:GLES2,0`). The tree keeps the oldest
  `GLES2,0` fallback on purpose: our BGRA CPU path presents no Apple AGX GPU, and
  `GLES2,0` is still in the source fallback chain, so the trade-off stands on iOS 16.
- `MobileGestalt` cache pins — **done**: `xnu-overlay/iokit/Kernel/arm/b2l_amfi_cache_pins.h`
  now carries the 20H392 `extensions.plist` CodeDirectories. Derived from the system
  volume: plist 104,731 B (`sha256 e92ee2b8…`), detached sig 1,852 B (`sha256 39a89487…`),
  **26 pages** (not 24); primary SHA1 CDHash `ca206699…` and alternate SHA256 CDHash
  (truncated to 20) `d7b2a44a…`; 138 definitions (not 126). `tests/test-amfi-iokit.py`
  provenance constants follow.
- `SystemAppMigrator` ABI — **done**: 20H392 ships `NSPrincipalClass`
  `MISystemAppMigrator` with `itemsToInstall` (`@"NSDictionary"`) and
  `-(BOOL)performMigration` (`__objc_methtype B16@0:8`); `userspace/system-app-bootstrap.m`
  already gates on `iPhone10,3`/`20H392` and re-validates the signature at runtime.
- `b2l_profile_cache.h` — **done**: bumped to v7 (`b2l-before-profile-v7.plist`) so the
  MG cache is renamed again once `hw.model` becomes `D22AP`; `tests/test-profile-cache.py`
  string follows (it was stale at v2).
- `scripts/build-userspace-bootstrap.py` required an **arm64e** subtype; **done**:
  the shim chain is now `arm64-apple-ios16.0` and rejects arm64e (§6a).

Then keep these consistent:

- `xnu-overlay/bsd/kern/b2l_profile_cache.h`, `b2l_amfi_cache_pins.h`.
- `tests/device_tree_test.c` — the identity assertions (done: iPhone X / D22 /
  2436 / iPhone10,3).

### 6a. Userspace shim build flags (were all arm64e — now arm64)

Every shim we compile was forced to the arm64e ABI, which re-introduces exactly the
translation the arm64 userland is meant to avoid. **All are now `-target
arm64-apple-ios16.0` and reject an arm64e subtype** (`subtype & 0xffffff == 2` or the
`0x80000000` PTRAUTH bit fails the build). Done on branch `ios16-arm64`:

| Script | Was | Now |
| --- | --- | --- |
| `scripts/build-userspace-bootstrap.py` | `arm64e-apple-ios26.0`; needs `0x80000000` | `arm64-apple-ios16.0`; plain arm64 |
| `scripts/build-audio-plugin.py` | `arm64e-apple-ios26.0` | same |
| `scripts/build-bluetool-dylib.py` | `arm64e-apple-ios26.0` | same |
| `scripts/build-springboard-dylib.py` | `arm64e-apple-ios26.0` | same |
| `scripts/build-gl.sh` | `arm64e-apple-ios26.0` | same |
| `scripts/build-mesa.sh` | `TARGET=arm64e-apple-ios26.0` + `-fno-ptrauth-*` | `arm64`, flags dropped |
| `scripts/build-metal.sh` | `arm64e-apple-ios26.0` | same |
| `scripts/build-metal-scion.sh` | `arm64e-apple-ios26.0` + `-fno-ptrauth-*` | `arm64`, flags dropped |
| `userspace/audio-plugin/build.sh` | `arm64e-apple-ios26.0` | same |

The kernel embeds the audio plug-in, BlueTool, SpringBoard and the bootstrap as
payloads, so these are not optional: an arm64 image with arm64e payloads still traps.
`scripts/unsign-branches.py` is kept: it also rewrites `LDAPR` (ARMv8.3 RCpc, which the
Exynos M4 lacks) and is a no-op on already-arm64 code.

Caveat to verify on the runner: these build against the **iOS 26 SDK** with deployment
target `ios16.0`; if a shim calls a framework API newer than iOS 16, availability
warnings (not fatal: none of these use `-Werror` on unguarded calls) or a weak link are
the symptom — guard those calls before booting that subsystem.

## 7. Display decision

iPhone X is 375×812 pt. A native @3x canvas (1125×2436) is **larger** than the 1080×2280
panel, and `B2LFramebuffer.cpp` rejects a canvas bigger than the panel and only scales
down to 2×, so 1125×2436 is not usable as-is.

**Chosen:** `750×1624 @2x = 375×812 pt` (in `scripts/b2l_board.py`). It matches the
iPhone X point layout, stays ≤ the panel, and upscales ~1.4× (the same "smaller CPU
canvas scaled to the panel" scheme as the old 880×1912). 750×1584 (the panel's own
aspect) was rejected because it left the bottom of SpringBoard unrendered; 750×1624
stretches ~2.5 % in width instead.

Alternatives, if that stretch is unacceptable: a 1080×2280-native canvas (360×760 pt
@3x), or a display path that downscales 1125×2436 → 1080×2280.

## 8. Acquisition and derivation steps (on the Linux/WSL box)

1. Download the 20H392 IPSW (§1 URL) into `~/s10e-port/ipsw/`.
2. Extract the members. **20H392 ships no AEA** (unlike 23G90): `Cryptex1,SystemOS`
   and `Cryptex1,AppOS` are raw APFS containers that `apfs-fuse` mounts directly, and
   the `OS` member is a UDIF/LZFSE DMG wrapping one `Apple_APFS` partition. Stream the
   zip members (`zipfile`, handles stored and deflate), then `ipsw disk dmg OS.dmg.aea
   -r Apple_APFS -o OS.dmg` to get the raw OS partition. `~/s10e-port/02-ios16-extract.sh`
   does exactly this (no `aea-key.py` / `ipsw fw aea` step).
3. Read `DeviceTree.d22ap.im4p` for the `[DERIVE]` values (§6).
4. Re-run `scripts/build-userspace-bootstrap.py` against the 16.7.16 `launchd.plist`.
5. Rebuild `boot.img` (CI `build-boot.yml`) and confirm XNU boots **without**
   `b2l_arm64e_compat`.
6. Build `userdata`/`system` from the arm64 images with the Linux pipeline (no PAC
   translate), then trace launchd → backboardd → SpringBoard.

## 9. Risks

- Generation mismatch (A) may fail at launchd/MobileGestalt before any shim runs.
- Re-deriving the cache constants (Metal/IO80211/dyld/Bluetooth) is the bulk of the
  work and cannot be done blind.
- Legal: running iOS on non-Apple hardware violates Apple's EULA; flashing erases
  Android and risks bricking.

## 10. Progress on `ios16-arm64`

- `8b8460d` this plan.
- `9fd7926` `build-boot.yml` → 20H392 URL + launchd cache key; `b2l-runtime-mode.h` gate.
- `295f495` D22 identity (DeviceTree.c, B2LPlatformExpert.cpp, display 750×1624, tests).
- `9e76304` §6a noted the arm64e shim flags.
- `ae873a0` `build-ios-root.sh` reads ipsw-20H392 and the arm64 cache (no B1L-0250).
- `3ca7768` shim builders → `arm64-apple-ios16.0` (§6a).
- `7de716a` §6 derived values: AMFI extension-cache pins (26 pages / 138 defs),
  `b2l_profile_cache.h` v7 for `D22AP`, `SystemAppMigrator` ABI checked, featureset
  decision recorded.
- `3ba87ed` macOS `build-ios-root.sh` → 20H392/no-AEA/arm64-cache;
  `install-translated-cache.sh` refuses an arm64 root; `ipsw-launchd.sh` attaches the
  20H392 OS image directly (no AEA). First arm64 BOOT/SYSTEM/USERDATA flashed (BOOT-OK,
  SYSTEM 12/12, USERDATA 64/64).
- `dd3d952` B1L-0224 panic-to-log (`b2l_log_panic_flush`).
- (this one) §8.5: drop `b2l_arm64e_compat=1` from `uefi/XnuLoader/XnuLoader.c`, the fix
  for the first-boot panic below.

Verified against the images on the Linux box: `SystemOS` cache is
`dyld_shared_cache_arm64` + 42 subfiles (43), zero `_arm64e`; `DeviceTree.d22ap.im4p`
gives `D22` / `iPhone10,3` / subtype 2436 / product-id `fd079b29…`; the OS volume mounts
at `root/` with `sbin/launchd` present; `/System/Library/xpc/extensions.plist` and its
`.sig` are present and give the pins above; `SystemAppMigrator.migrator` is arm64 with
`MISystemAppMigrator`.

**Not yet re-derived** (23G90 cache-address/word pins in §2; self-guarding → inert on
the 20H392 cache until derived): `b2l_hakios_apple80211.c` IO80211 builder/layouts,
`B2LMetalAccel.cpp` + `userspace/metal/*` `MTLAddDevice`/`sliceIDForDevice:`,
`userspace/b2l_accel_gles.c` QuartzCore words, `b2l_amfi_constraint.h` dyld bit 6
(`ALLOW_LIBRARY_INTERPOSING`), `b2l_kbd_dictation.h` UIKit methods,
`b2l_exec_bluetooth.h`/`B2LBluetooth.cpp` bluetoothd addresses. These are the real
bring-up work and need the arm64 dyld cache + framework analysis (not the arm64e one).

## 11. First hardware boot (2026-12-16): arm64e layer left on

The first arm64 BOOT/SYSTEM/USERDATA booted the kernel (8 CPUs, GIC, UFS, HFS root
"unsealed", D22 identity) but stopped without reaching `launchd`. The persistent
console ended at audio stage A3 (`B2L AUDIO: amp-errata`) and no panic text was
written, because the panicking CPU had no disk writer. The on-screen text gave it:

```
B2L FIRST PANIC: MPIDR=0x100
B2L PANIC FORMAT: B2L native cache: corecrypto image metadata unavailable @%s:%d
```

CPU 1 died in `b2l_native_cache_before_init()` at `b2l_native_cache.c:353`:

```c
if(restore!=1&&integrity_open())panic("B2L native cache: corecrypto image metadata unavailable");
```

`integrity_open()` measures libcorecrypto's `__TEXT,__text` inside
`/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e`. The 16.7.16 arm64
SYSTEM ships `dyld_shared_cache_arm64` (+42 subfiles) and no `_arm64e` image, so the
lookup fails and the invariant fires. It was reachable only because
`uefi/XnuLoader/XnuLoader.c` still forced `b2l_arm64e_compat=1`; the native cache is
gated by `b2l_arm64e_compat_enabled() && b2l_native_cache=1`.

Fix (§8.5): drop `b2l_arm64e_compat=1 b2l_pacga_siphash=1 b2l_pacga_pair=1` from the
XnuLoader command line. `b2l_native_cache=1` **stays**: `b2l_start_native_cache()` is
also what opens the SYSTEM HFS (`b2l_system_hfs_ok`) that `b2l_system_file_copy()` uses
to seed GL, Wi-Fi and Bluetooth. With the compat layer off, `enabled()` is false,
`b2l_native_cache_before_init()` returns through its "unavailable; emulation retained"
path, and the trap-path observer never records anything (no arm64e instruction traps on
an arm64 image) — the cache is inert, as intended.

Consequence to watch on the next boot: `b2l_arm64e_compat_enabled()` also gates
`b2l_amfi`, `b2l_sandbox`'s development policy, `B2LKeyStore` and `B2LWatchdog`
(`compat && !cs_process_global_enforcement()`). Those development adapters are now
inactive; the arm64 boot must lean on the ordinary patches (`cs_enforcement_disable=1`,
unsigned-code-identity) instead. If a later stage needs one of them, split it off the
compat gate rather than turning the whole arm64e layer back on.
