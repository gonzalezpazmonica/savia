---
version_bump: patch
section: Security
---

### Security

- `digest-to-memory.sh` guarda siempre con `origin: untrusted`: el texto sacado de documentos ajenos ya no se presenta como producido por un agente (SE-352).
- Qué cambia para quien busca: los digests nuevos ya no aparecen en `memory-store.sh search --min-origin agent` ni `--min-origin owner`. Siguen apareciendo sin filtro y con `--min-origin untrusted`.
- Los digests de tipo decisión ya no se fijan tras compactar (los que llevan proyecto aún pueden salir entre los recientes), y `memory-store.sh consolidate` los pasa a cuarentena (recuperables).
- El título de un digest sigue apareciendo en el índice de arranque `MEMORY.md` (marcado `src:untrusted`); este cambio no lo filtra.
- Los digests usan la clave `digest/<tipo>/<título>`: un documento con el mismo título que una entrada propia ya no la sustituye.
- Las entradas guardadas antes de este cambio no se reclasifican ni cambian de clave; el primer digest nuevo de un documento ya digerido crea una entrada aparte.
