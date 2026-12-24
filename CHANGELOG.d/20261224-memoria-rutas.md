---
version_bump: patch
section: Security
---

### Security

- Puerta de escritura de memoria (SE-345): revisa también las notas sueltas de la memoria automática, además del índice, y reconoce el nombre de campo de ruta que usan otros arneses.
- La misma puerta bloquea cuando no puede analizar la ruta de destino, sigue mirando las rutas que no llegan como texto y reconoce la carpeta de configuración aunque sea un enlace.
