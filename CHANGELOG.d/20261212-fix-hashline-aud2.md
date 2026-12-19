---
version_bump: patch
section: Fixed
---

### Fixed

- Arreglos de la segunda auditoría externa de hashline y del registro de ediciones:
  - `hashline-edit.sh` ya no ejecuta como código Python el texto que se le pasa para reemplazar; los valores viajan como argumentos y la escritura va bajo bloqueo de fichero.
  - Si el guard falla por cualquier motivo que no sea «desactualizado» o «ancla no encontrada», el wrapper aborta sin editar (antes seguía y escribía).
  - El wrapper acepta un cuarto argumento opcional con el hash del ancla leído al principio y rechaza el cambio (salida 1) si el contexto cambió desde entonces.
  - `hashline-guard.sh check` valida bien el ancla de la primera y la última línea de un fichero sin cambios.
  - `edit_ledger_verify.py` devuelve error (salida 2) cuando git no puede calcular el ancestro común o un diff, en vez de omitir en silencio los cambios confirmados.
