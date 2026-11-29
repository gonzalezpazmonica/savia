---
version_bump: patch
section: Fixed
---

### Fixed

- La regla `pr-head` de `workflow-hmac-check.py` mira la estructura del workflow: en `pull_request_target` deja nombrar la cabeza solo en el env de un paso `run:` que se limita a traerla y contrastarla como datos (`git fetch`, `rev-parse`, `merge-base`, `cat-file -e|-t` y `test`; el contraste TOCTOU de `control-epoch.yml`). Cualquier otra orden en ese paso, la cabeza en el env de un paso `uses:`, el checkout de algo que no sea la base (incluido `refs/pull/N/merge` y la indirección por env) y `git archive` o un checkout partido con `\` dan FAIL. Órdenes y verbos se miran sobre el mismo texto sin comillas, así que `"git" show` o `git"" show` tampoco pasan. La exención solo vale para un job de forma permitida: sin `shell:` ni `defaults.run.shell` distintos de `bash` o `sh`, con `uses:` solo de `actions/checkout` de la base, y con los demás pasos limitados a `git` de datos (o `clone` de una URL `https://`), `test`, `[`, `bats` o un fichero de la herramienta clonada, sin nombrar `FETCH_HEAD` ni `refs/remotes|pull`. Cualquier otra forma del job recibe el veredicto anterior (la cabeza nombrada da FAIL), así que la regla no queda más débil que antes. Es un análisis estático: no ve un fetch de `refs/pull/N/head` que no nombre la cabeza (hueco previo). `Actions/checkout` se reconoce sin distinguir mayúsculas. `test-se501-derived` fallaba por esto desde el 2026-11-23; la nocturna sigue en rojo por `test-se510-s2-guard-fixes` hasta que su workflow instale Bun.
