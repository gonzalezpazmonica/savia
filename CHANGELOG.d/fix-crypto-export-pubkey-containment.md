### Fixed
- `savia-crypto.sh export-pubkey` valida el handle como un único componente seguro y `savia-branch.sh` exige que la ruta resuelta de `write` quede dentro del worktree temporal antes de crear directorios o escribir (auditoría P2: el handle `../../../x` escribía fuera).
