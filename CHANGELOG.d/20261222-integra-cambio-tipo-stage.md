## Fixed

- Los guards de pre-commit (rutas sensibles, privacidad de proyectos y escaneo de contenido) ya no omiten los cambios de tipo (fichero <-> enlace simbólico): filtran el stage con `--diff-filter=d`, todo salvo borrados. El arreglo equivalente de `confidentiality-scan.sh` (núcleo de gobernanza) queda sin aplicar en `docs/evidence/barridos/20261222-nucleo-confidentiality-scan-cambio-tipo.patch`.
