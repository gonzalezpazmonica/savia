---
version_bump: patch
section: Fixed
---

Cierre de la auditoría externa de org-registrar y del libro de la relación: `relacion-capture.sh` ya no ejecuta código incrustado en el texto (los campos se pasan por entorno, no dentro del código Python); `org-registrar.py propose` valida antes de escribir y se niega a copiar a una carpeta dentro de un repo versionado; `index` ignora enlaces simbólicos que salen del directorio; `query` falla con código distinto de cero si el grafo es ilegible en vez de devolver `[]`; `relacion-report.sh` usa un único libro (`LEDGER`) y su test comprueba el contenido.
