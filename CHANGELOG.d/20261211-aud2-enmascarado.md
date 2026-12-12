---
version_bump: patch
section: Fixed
---

- El enmascarado ya no da por seguro un texto solo porque nada cambió: el demonio reescanea lo enmascarado y `masked-digest.sh` se niega a entregarlo si quedan datos sensibles sin clasificar o no se puede verificar.
- `unmask` sin mapa ya no devuelve el texto recibido; solo el error por stderr.
- Los mapas de enmascarado se escriben con un temporal único y permisos 0600 desde su creación, sin seguir symlinks preplantados.
- El anonimizador de twins cubre rutas con espacios; el de twins de código anonimiza json/jsonl/yaml/txt y falla ante formatos no admitidos en vez de copiarlos.
- Los sustitutos del propio mapa de enmascarado no cuentan como residuo: un texto bien enmascarado ya no se rechaza por contener los nombres sustitutos.
- Las dos pruebas de ocultación de enmascarado dejan de saltarse sin demonio (las demás de test-masked-digestion siguen necesitándolo) y se elimina una aserción anulada con `|| true`.
- `mask()` del demonio descarta un sustituto del mapa solo por igualdad exacta y solo en tipos NER (PERSON/ORG/LOC); antes comparaba por contención y dejaba pasar nombres reales como «Alice».
