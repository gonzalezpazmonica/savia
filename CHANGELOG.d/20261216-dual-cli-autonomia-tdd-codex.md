### Fixed
- dual-cli: la política de autonomía rechaza segmentos `..`/separadores que solo aparecen al plegar NFKC (p. ej. `．．` fullwidth) y `--add-dir` rechaza bucles de symlinks (Python ≥ 3.13 no los detectaba al resolver). Incluye las 4 commits de `agent/fix-20261211-aud2-dual-cli` aún sin fusionar y la suite `tests/codex/test_dual_cli_autonomia_codex.py` (18 casos).
