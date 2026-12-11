### Arreglos de la auditoría de referencias y whitelist

- El validador de notas de vault ya no acepta frontmatter ambiguo: claves duplicadas, líneas que no son YAML y delimitadores `---` indentados se rechazan.
- La guarda de referencias a proyectos del plugin TS bloquea también cuando el `.gitignore` no tiene ninguna línea `!projects/`.
- Parche pendiente de aplicar por la orquestadora (hooks): contenido pasado de 30 000 caracteres, lista vacía de proyectos, JSON malformado, symlinks a vaults y falsos positivos con fracciones como 7/100.
