---
version_bump: patch
section: Fixed
---

### Fixed

- Gate OSV, fusion11 P2-1 (PR 1771): con una rama destino sin `docs/security/osv-baseline.json`, todas las excepciones contaban como altas y el gate bloqueaba la PR que instala la línea base. Ahora ese caso se informa como arranque (`bootstrap`) y no cuenta altas; una línea base ilegible en la base sigue fallando cerrado y los avisos sin excepción siguen bloqueando. El test del snapshot del 2026-11-28 ya no exige las 143 excepciones tras la poda: exige que cada una salga del snapshot.
