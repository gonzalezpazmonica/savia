---
version_bump: patch
section: Fixed
---

### Fixed

- SE-453 S27 (resto S6): la lista de permitidos SH01 de `data-sovereignty-gate.sh` (variable `NON_CODE`) anclaba solo el principio de muchas entradas (`^Microsoft`, `^HTTP`, `^API`, `^Chrome`, `^github`, `^class `, `^import `...). Un dato real que empezara así («Microsoft Ibérica, cliente X», «APIs del Banco Y») se tomaba por código y el BLOCK bajaba a WARN en ficheros .py/.sh/.ts. Ahora son token completo: `HTTPS?`, `REST`, `API`, `SDK`, `Chrome|Chromium|...`, `github`, los nombres de excepción y de campos de Azure DevOps, etc. Siguen siendo prefijo legítimo los módulos con puntos y sin espacios (`urllib.x`, `System.IO`, `Microsoft.Extensions.Logging`), los kwargs `nombre=valor`, las palabras clave seguidas de un solo identificador y las llamadas `f(...)` sin espacios. Tests en `tests/test-sovereignty-gate-sh01-anchors.bats` (daemon falso; entidades inventadas).
