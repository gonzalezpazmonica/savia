### Fixed

- El detector de listas blancas de `.gitignore` ya entiende los escapes de Git (`\ `, `\#`, `\!`, `\*`) en las excepciones: antes calculaba la ruta con la barra invertida y dejaba pasar un cambio que publicaba un proyecto cuyo nombre lleva un espacio. Test nuevo en `tests/test-gitignore-whitelist-delta-escapes.bats`; el cambio del hook va como parche porque `.claude/hooks/` lo aplica la orquestadora.
