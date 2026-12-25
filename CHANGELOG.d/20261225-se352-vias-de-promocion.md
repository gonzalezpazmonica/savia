---
version_bump: patch
section: Fixed
---

- SE-352: reguardar un contenido ya registrado como `untrusted`/`system` ya no lo sube de clase (solo `--source user:explicit`); `memory-consolidate.sh distill` solo agrupa entradas `owner`/`agent`; `tool:WebFetch`, `tool:WebSearch` y `tool:web-research` se clasifican `untrusted`; `audit-origins` usa un solo proceso y cumple el límite de 2 s con 5000 entradas.
