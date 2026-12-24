---
version_bump: patch
section: Security
---
- El juez de atajos, el modo de solo lectura y el control de referencias a ficheros privados dejaban pasar sin mirar algunas entradas que no se podían leer (texto cortado o que no es JSON, o con una forma inesperada). Ahora las bloquean y lo dicen. Una entrada vacía o una entrada válida sin ruta se tratan como antes.
