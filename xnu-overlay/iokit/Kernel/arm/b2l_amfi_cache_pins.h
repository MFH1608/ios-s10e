/* SPDX-License-Identifier: BSD-2-Clause
 * Owner-selected development pins for iPhone10,3 (D22) / 20H392 extensions.plist.
 * These are local admission pins, not an Apple signature or trust-chain claim.
 * Both CodeDirectories and all 26 content pages were checked against the exact
 * plist/signature pair; tests/test-amfi-iokit.py verifies provenance separately.
 *
 * Derived from the 16.7.16 (20H392) system volume:
 *   /System/Library/xpc/extensions.plist      104731 bytes  sha256 e92ee2b8…
 *   /System/Library/xpc/extensions.plist.sig    1852 bytes  sha256 39a89487…
 * primary SHA1 CDHash and alternate SHA256 CDHash truncated to 20 bytes.
 */
#ifndef B2L_AMFI_CACHE_PINS_H
#define B2L_AMFI_CACHE_PINS_H
static const uint8_t b2l_extension_cache_cdhashes[][20] = {
    {0xca, 0x20, 0x66, 0x99, 0x3e, 0x9b, 0x4b, 0xbd, 0x90, 0xe4, 0xbf, 0xc9, 0x4b, 0x97, 0xc5, 0x79, 0x04, 0xd2, 0x78, 0x74},
    {0xd7, 0xb2, 0xa4, 0x4a, 0xbd, 0x20, 0x45, 0x71, 0xf3, 0xf8, 0xa8, 0xfa, 0xc2, 0x8a, 0xc9, 0xcd, 0x9b, 0x4a, 0x65, 0x9f},
};
#endif
