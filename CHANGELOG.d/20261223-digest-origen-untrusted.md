---
version_bump: patch
section: Security
---

### Security

- `digest-to-memory.sh` guarda siempre con `origin: untrusted`: el texto sacado de documentos ajenos ya no se presenta como producido por un agente (SE-352).
- Qué cambia para quien busca: los digests nuevos ya no aparecen en `memory-store.sh search --min-origin agent` ni `--min-origin owner`. Siguen apareciendo sin filtro y con `--min-origin untrusted`.
- Los digests de tipo decisión ya no se fijan tras compactar (los que llevan proyecto aún pueden salir entre los recientes), y `memory-store.sh consolidate` los pasa a cuarentena (recuperables).
- El título de un digest sigue apareciendo en el índice de arranque `MEMORY.md`; este cambio no lo filtra. El puente lo recorta (también en la entrada guardada) para que la clave y la marca `src:untrusted` quepan en los 150 caracteres de la línea.
- Seguimiento pendiente: `scripts/memory-index-rebuild.sh` regenera el índice sin marcas `src:` (en la prueba añadió la línea sin marca y conservó la marcada).
- Los digests usan la clave `digest/<tipo>/<título>`: un documento con el mismo título que una entrada propia ya no la sustituye.
- Las entradas guardadas antes de este cambio no se reclasifican ni cambian de clave; el primer digest nuevo de un documento ya digerido crea una entrada aparte.
