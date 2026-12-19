---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- El respaldo de OpenCode contra pushes forzados ya no se salta con una mención ejecutable (`echo 'git push origin +feat' | sh`): bloquea también los refspec `+rama`, `--mirror` y los grupos de opciones cortas con `f` (`-uf`). El mismo cambio para el hook bash va como parche aparte.
- `guard-parity-check.sh` sale con 2 y un mensaje si `--out`, `--corpus` o `--ts-entry` no llevan valor, en lugar de girar sin fin.
- La defensa de la marca de instalación ignora raíces temporales amplias puestas por entorno (`TMPDIR=/` o un ancestro del HOME real), que hacían temporal al repo entero y evitaban el rechazo.
- La prueba de la marca intacta exige que las suites del plano de control terminen con éxito, no solo que el hash no cambie.
- La evidencia de SE-511 deja de publicar tamaños por pieza local (memoria, perfil) de la operadora.
