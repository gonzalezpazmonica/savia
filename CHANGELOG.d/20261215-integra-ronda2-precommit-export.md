## Fixed

- El pre-commit solo exige `config/sensitive-paths.yaml` y `check-staged-sensitive.sh` en repos que declaran la política (en HEAD o en el índice); los repos ajenos que heredan el hook por `core.hooksPath` global ya no quedan bloqueados. El guion se busca en el repo y, si falta, junto al hook. `vaults-export.sh` recomprueba que el fichero no sea un enlace justo antes de leerlo y copiarlo (carrera find→cp). Documentado que ampliar la allowlist exige dos commits.
