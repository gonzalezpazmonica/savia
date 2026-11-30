---
version_bump: minor
section: Added
---

### Added

- SE-510 S1: banco de latencia por llamada (`bash scripts/hook-dispatch-bench.sh`), la pieza de S1 que faltaba según la spec. Cuenta cuántos hooks corren por evento y por herramienta, lanza los hooks reales de una herramienta en serie y en paralelo, y mide el tiempo de espera y la CPU de verdad (la de los procesos hijos, no el reloj). Cada vuelta usa una orden distinta y un HOME desechable, así que no toca la carpeta personal ni tropieza con la guarda de repetición. `check` compara una medida con el presupuesto de `config/hook-call-budget.json` (150 ms de p95, sin empeorar más de un 10 % el paralelo, la mitad de CPU que en serie) y falla cerrado si el presupuesto o la medida faltan. No cambia ningún hook ni registra nada en settings.json.
