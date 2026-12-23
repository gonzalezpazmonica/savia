---
version_bump: patch
section: Fixed
---

Arreglos de la auditoría externa de embeddings y búsqueda: la búsqueda híbrida ya no envía notas a un servidor de embeddings que no sea local (si la URL no es de esta máquina, usa solo palabras clave) y no indexa enlaces que apunten fuera de la carpeta; reconstruir el índice de memoria con un almacén sin extensión .jsonl ya no sobrescribe el almacén; el servidor local de embeddings limita el tamaño de lo que acepta.
