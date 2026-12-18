---
version_bump: patch
section: Removed
---

### Removed

- Rescate de #1792 (SE-224, Slice 2): el hook `output-effort-router.sh` deja de registrarse en la tabla de enrutado de OpenCode (`hooks/routing-pretooluse.tsv`) y en `.github/hooks/savia.json`, con un test que lo fija. Nunca tuvo efecto: su stderr no llega al modelo. El script y su registro en `.claude/settings.json` salen por parche aparte, porque tocan el núcleo de gobernanza.
