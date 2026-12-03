---
version_bump: minor
section: Added
---

### Added

- Concesión diaria de lectura de una cúpula N2 (SE-436 S5b): `scripts/dome-grant.sh <cúpula> [horas]` crea un fichero local que caduca como mucho a las 16 h y nunca pasada la medianoche, y el guard de cúpulas (Python y puerto TS) deja de preguntar por cada lectura de esa cúpula. Solo lectura y solo N2: escribir sigue preguntando y N3 o superior sigue denegado. El directorio de concesiones y el guion están protegidos por el propio guard: crearlas pregunta a la persona (y se deniega en ejecución autónoma), también cuando la orden usa `~`, `$HOME` o la ruta del HOME con comodines o llaves en el primer componente (`~/.sav*`, `cd ~ && cd .s*/dome*`). Es una regla de forma, no una garantía.

Límite declarado (decisión de la operadora, 2026-12-03: «Límite declarado»). La guarda es léxica: un agente con el mismo usuario puede fabricar una concesión con formas que no reconoce (una ruta troceada o calculada en `python3 -c`, una variable como `x=.sav; cd ~/${x}ia`, un comodín que el guard no prevé). Lo que protege de verdad son las reglas `deny` de la operadora: `Edit(//**/.savia/dome-grants/**)`, `Write(//**/.savia/dome-grants/**)` y `Bash(*/.savia/dome-grants*)`. El impacto queda acotado: solo da lectura de cúpulas N2, N3 o superior sigue en `deny` y la concesión caduca a medianoche. También: el reloj fijo de pruebas ya no vale con `SAVIA_DOME_GRANTS_DIR` vacío (igual en Python y TS), y el comentario del cinturón dice que decide por forma, no por destino. Límite conocido: una ruta construida dentro de un intérprete (`python3 -c`) queda a cargo del sandbox o del modo mediado. Tests en `tests/python/test_dome_grant.py`, `tests/hooks/test-dome-grant.bats` y la tabla compartida de casos.
