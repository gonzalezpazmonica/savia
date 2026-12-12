### Seguridad

- Auditoría externa del aislamiento entre proyectos: el guard que impide tocar otro proyecto ahora resuelve la ruta real (`../` y enlaces simbólicos, también cuando el proyecto ajeno es un enlace hacia fuera del workspace) y se niega si no entiende la entrada; el guard de credenciales también mira el contenido que se escribe (tokens de Azure DevOps y GitHub, claves privadas), incluso en `docs/` y en ficheros cuyo nombre contiene `test-`, y se niega si no hay ruta. Solo `tests/` y `*.bats` pueden llevar valores de ejemplo.
