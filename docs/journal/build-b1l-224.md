# B1L-0224 : écrire le panic dans la console persistante

Premier build `ios16-arm64` (iOS 16.7.16 arm64, iPhone X) où le panic n'est plus seulement dessiné à l'écran. Le log
persistant du boot précédent s'arrêtait juste après la sonde audio A3, sans texte de panic : `b2l_early_panic()` écrit
dans l'anneau, mais seul le fil `b2l_log_worker` vidait cet anneau vers le disque, et ce fil ne tourne plus une fois le
panic pris.

## Modification (`xnu-overlay/osfmk/arm64/`)

- `b2l_persistent_log.c/.h` : nouvelle `b2l_log_panic_flush()`. Le premier hook de panic s'exécute **avant**
  `ml_panic_trap_to_debugger()`, qui est ce qui arrête les autres CPU ; à cet instant les autres CPU tournent encore et
  les verrous de stockage ont des propriétaires vivants. Le vidage prend donc le writer normalement et n'exige aucun
  verrou détenu par une machine déjà arrêtée. Le writer (et son tampon de page) est partagé avec le worker via le mot
  atomique `drain_busy` : une passe du worker en cours est attendue (bornée à deux secondes), sinon le vidage est
  abandonné au lieu de courir en parallèle. Pas de verrou spécial, pas de mode « panic » qui ignorerait les verrous.
- `b2l_early.c` : `b2l_early_panic()` finit par `b2l_log_panic_flush()` ; et pendant le panic, `b2l_early_putc` re-vide
  tous les 512 octets, pour que le message et la trace de XNU (imprimés après le hook, sur le même chemin de console)
  survivent aussi.
- `tests/test_early_console.py` : stub `b2l_log_panic_flush`, plus le `vm_offset_t`/`vm_kernel_slide` manquant (le test
  ne compilait plus depuis l'ajout de la chaîne de frames).
- `docs/persistent-console.md` : section « Panic drain ».

## Résultat

À remplir : BOOT `<hash>`, flash, puis `out/logs/BOOT-<horodatage>.txt`.
