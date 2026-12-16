# B1L-0225 : premier boot arm64 — le panic venait du calque arm64e resté actif

Identique à 0224 (console persistante + vidage du panic), plus la correction du premier
panic du boot arm64. 0224 n'a jamais été construit (files d'attente macOS encombrées) ;
cette révision la remplace et garde le vidage du panic.

## Le panic

Le premier boot arm64 (BOOT/SYSTEM/USERDATA flashés, base `3ba87ed`) démarre le noyau
(8 CPU, GIC, UFS, racine HFS « unsealed », identité D22) puis s'arrête au milieu de la
sonde audio, sans `launchd`. Écran :

```
B2L FIRST PANIC: MPIDR=0x100
B2L PANIC FORMAT: B2L native cache: corecrypto image metadata unavailable @%s:%d
```

Le CPU 1 meurt dans `b2l_native_cache_before_init()` (`bsd/kern/b2l_native_cache.c:353`) :
`integrity_open()` cherche le texte mesuré de libcorecrypto dans
`/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e`. Le SYSTEM arm64 de la
16.7.16 ne contient que `dyld_shared_cache_arm64` (+42 sous-fichiers), donc la recherche
échoue et l'invariant lève le panic. Il n'était atteignable que parce que
`uefi/XnuLoader/XnuLoader.c` passait encore `b2l_arm64e_compat=1` : le cache natif est
gardé par `b2l_arm64e_compat_enabled() && b2l_native_cache=1`.

## Modification

`uefi/XnuLoader/XnuLoader.c` : retrait de `b2l_arm64e_compat=1 b2l_pacga_siphash=1
b2l_pacga_pair=1` de `command_line` (point §8.5 du plan). Le noyau et le userland sont
arm64 purs : le calque arm64e n'a plus rien à émulér.

`b2l_native_cache=1` **reste** : `b2l_start_native_cache()` est aussi ce qui ouvre le
HFS SYSTEM (`b2l_system_hfs_ok`) utilisé par `b2l_system_file_copy()` pour injecter les
bibliothèques GL, le firmware Wi-Fi et le Bluetooth. Compat éteint, `enabled()` est faux
et `b2l_native_cache_before_init()` sort par son chemin « unavailable; emulation
retained » ; aucun piège n'écrit de traduction sur une image arm64, le cache est inerte.

À surveiller : `b2l_arm64e_compat_enabled()` garde aussi `b2l_amfi`, la politique de
développement de `b2l_sandbox`, `B2LKeyStore` et `B2LWatchdog`. Ces adaptateurs sont
maintenant inactifs ; le boot arm64 doit s'appuyer sur les patchs ordinaires
(`cs_enforcement_disable=1`, identité non signée). Si une étape ultérieure en a besoin,
la sortir du garde compat plutôt que de rallumer tout le calque arm64e.

## Résultat

À remplir : BOOT `<hash>`, flash, puis `out/logs/BOOT-<horodatage>.txt` et le point
d'arrêt suivant.
