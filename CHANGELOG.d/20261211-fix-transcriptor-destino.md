---
version_bump: patch
section: Fixed
---

### Fixed

- `extract-teams-transcripts.py` (auditoría externa de Codex, P1): la transcripción cruda se escribía en cualquier `--out-dir`, incluido `projects/.../meetings/raw` dentro del repo y sin ignore. Ahora `check_out_dir` rechaza (exit 2, antes de abrir el navegador, y también en `save_transcript`) un destino dentro de un repo git salvo que `git check-ignore` lo marque como ignorado; si git no se puede ejecutar, rechaza.
- `transcriptor-mark-digested.sh` (P2): aceptaba cualquier ruta con `/`, incluidas rutas absolutas externas, escapes con `..` y enlaces simbólicos. Ahora la ruta real debe quedar dentro de la raíz real de reuniones; si no, falla sin tocar el `meta.json`.
