# Las rutas privadas ya no entran en un commit por un `git add` desde la terminal

La guarda de rutas sensibles solo miraba las herramientas de edición y de escritura, y nadie la tenía conectada. Un `git add .claude/profiles/active-user.md` desde la terminal llegaba al commit sin que nada lo parara. Ahora el `pre-commit` de git revisa lo que de verdad va en el commit y lo rechaza si alguna ruta figura en `config/sensitive-paths.yaml` (la lista de permitidos sigue ganando; sacar un fichero sensible del repo sigue pudiéndose).
