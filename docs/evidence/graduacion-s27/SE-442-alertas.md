---
spec: SE-442
resto: RESTO-442-c
medido_en: 3f3d80896 (main, 2026-12-10)
alertas_abiertas: 43
---

# Triaje de alertas abiertas de code scanning (SE-442 resto c)

Fuente: `gh api repos/gonzalezpazmonica/pm-workspace/code-scanning/alerts?state=open --paginate` (43 abiertas). Esta lista **no cierra nada en GitHub**: los descartes son propuestas para la operadora. Las 59 de la revisión S27 han bajado a 43 (el triaje medio de #1673 y SE-465 cerró el resto).

Decisiones: `CORREGIDA` (cambio + test en este slice; la alerta se cierra sola cuando CodeQL/Scorecard reanalice main), `DESCARTE PROPUESTO` (motivo concreto), `PENDIENTE` (no tocada; tope de 10 correcciones por slice, solo se usan 6).

Test de las correcciones: `tests/test-dockerfiles-pinned.bats` (4 tests; con los cambios revertidos fallan 1, 2 y 4, con ellos pasan los 4).

## Crítica

| id | regla | fichero | decisión | motivo |
|---|---|---|---|---|
| 132 | DangerousWorkflowID (Scorecard) | `.github/workflows/control-epoch.yml:29` | DESCARTE PROPUESTO | Usa `pull_request_target` a propósito (el test sale de la base, no de la PR). Hace checkout de `base.sha`, no de la cabeza; la cabeza se trae solo como datos con `git fetch`, nunca se ejecuta. `permissions: contents: read`, sin secretos, `persist-credentials: false`. Lo verifica `tests/test-control-epoch-ci.bats`. Scorecard marca el patrón sin distinguir base de cabeza. |
| 20 | py/command-line-injection | `scripts/savia-bridge.py:1696` | DESCARTE PROPUESTO | `subprocess.Popen` con lista (sin shell). El mensaje del cliente va tras `--` (`cmd.extend(["--", message])`), así que no se interpreta como opción; el binario sale de `find_claude_cli()`, no del cliente. CodeQL no modela el terminador `--`. |

## Altas

| id | regla | fichero | decisión | motivo |
|---|---|---|---|---|
| 13 | py/insecure-protocol | `scripts/tests/test_integration_specs.py:154` | CORREGIDA | El contexto TLS del test admitía TLS 1.0/1.1; ahora `minimum_version = TLSv1_2` (test 4). |
| 126 | js/disabling-certificate-validation | `projects/soul-continuity/src/cli/setup.ts:69` | DESCARTE PROPUESTO | `rejectUnauthorized:false` es deliberado: el certificado es autofirmado y la confianza es la huella SPKI de `tls/cert.pem`, comparada tras el handshake (`servePinned`); sin coincidencia devuelve `false`. |
| 23 | py/clear-text-logging-sensitive-data | `scripts/vault-validate.py:437` | DESCARTE PROPUESTO | Falso positivo por el nombre: el valor impreso es `confidentiality` (etiqueta N1-N4b), no un secreto. |
| 24 | py/clear-text-logging-sensitive-data | `scripts/vault-validate.py:442` | DESCARTE PROPUESTO | Igual que #23: los errores nombran el campo `confidentiality` y su etiqueta. |
| 48 | py/path-injection | `scripts/savia-bridge.py:3547` | DESCARTE PROPUESTO | La ruta pasa por `_contain_path` (realpath de ambos lados, prefijo con separador, rechazo de absolutas y NUL) antes de `write_text`. CodeQL no reconoce el saneador propio. |
| 106, 107, 108, 109, 110, 111, 112, 113 | py/path-injection | `scripts/savia-bridge.py:2965-3032` | DESCARTE PROPUESTO | Mismo saneador `_contain_path` en `/files` y `/files/content`, tras `_require_auth`. Reestructurarlo para que CodeQL lo entienda sería un cambio sin comportamiento nuevo y no verificable en local (no hay CodeQL aquí): si la operadora prefiere cerrarlas por código, queda como tarea aparte. |
| 128 | py/http-response-splitting | `scripts/savia-bridge.py:2273` | DESCARTE PROPUESTO | `Access-Control-Allow-Origin` no usa el texto del cliente: `_origin_ok` devuelve el origen reconstruido de una lista permitida. |
| 60 | BinaryArtifactsID | `projects/savia-mobile-android/gradle/wrapper/gradle-wrapper.jar` | PENDIENTE | Decisión de la operadora: validar el wrapper con `gradle/actions/wrapper-validation` (CI nueva) o aceptar el binario estándar de Gradle. |
| 63 | CodeReviewID | proyecto | DESCARTE PROPUESTO | Mide aprobaciones de otra persona en cada PR; con operadora única es estructural (Rule 8 y autonomous-safety). No es corregible por código. |
| 62 | VulnerabilitiesID | proyecto | PENDIENTE | 91 avisos OSV; los gestiona SE-466 (triaje de dependencias). |

## Medias y bajas

| id | regla | fichero | decisión | motivo |
|---|---|---|---|---|
| 72 | PinnedDependenciesID | `docker/savia-test/Dockerfile:1` | CORREGIDA | `FROM ubuntu:22.04` fijada por digest. |
| 77 | PinnedDependenciesID | `docker/savia-test/Dockerfile:18` | CORREGIDA | `claude-code@2.1.332` (misma versión que `scripts/savia-travel-ops.sh`). |
| 73 | PinnedDependenciesID | `tests/pentest-lab/mock-metadata/Dockerfile:1` | CORREGIDA | `python:3.11-slim` por digest. |
| 74 | PinnedDependenciesID | `tests/pentest-lab/mock-servers/Dockerfile:1` | CORREGIDA | Ídem. |
| 75 | PinnedDependenciesID | `tests/pentest-lab/mock-tls-bad/Dockerfile:1` | CORREGIDA | Ídem. |
| 76 | PinnedDependenciesID | `docker/savia-test/Dockerfile:13` | PENDIENTE | Instalación de NodeSource por tubería desde curl; sustituir exige elegir instalador verificado (patrón `scripts/lib/verified-installer.sh`). |
| 78 | PinnedDependenciesID | `tests/pentest-lab/mock-servers/Dockerfile:4` | PENDIENTE | `pip install -r requirements.txt` con versiones fijas pero sin hashes; falta lock con hashes. |
| 101, 102 | PinnedDependenciesID | `.github/workflows/evals-ci.yaml:60,62` | DESCARTE PROPUESTO | Excepciones (1) y (2) ya registradas en SE-442 S5 (DeepEval opcional, fallo tolerado a propósito). |
| 103 | PinnedDependenciesID | `.github/workflows/install-smoke.yml:40` | PENDIENTE | No analizada en este slice. |
| 134, 135 | PinnedDependenciesID | `install.sh:177,178` | PENDIENTE | `npm install -g` con versión exacta pero sin lock; Scorecard pide lock. |
| 82 | PinnedDependenciesID | `projects/savia-monitor/scripts/build-linux.sh:118` | PENDIENTE | No analizada en este slice. |
| 86, 87, 88 | PinnedDependenciesID | `scripts/examples/http-query/client-curl.sh:18,26,53` | PENDIENTE | Ejemplo de documentación; probable descarte, sin confirmar. |
| 92 | PinnedDependenciesID | `scripts/savia-orchestrator.sh:113` | PENDIENTE | No analizada en este slice. |
| 136 | PinnedDependenciesID | `scripts/savia-travel-ops.sh:107` | PENDIENTE | `npm install -g` con versión exacta, sin lock. |
| 96 | PinnedDependenciesID | `scripts/setup-savia-web.sh:31` | PENDIENTE | No analizada en este slice. |
| 97 | PinnedDependenciesID | `scripts/skill-quality-eval.sh:126` | PENDIENTE | No analizada en este slice. |
| 2 | js/shell-command-injection-from-environment | `projects/savia-vaults/src/files/setup.ts:435` | PENDIENTE | `/bin/sh -c` recibe la ruta de `freshclam` como argumento posicional (`"$0"`), no interpolada en la cadena; falta confirmar de dónde sale `c.freshclam`. |
| 119 | js/stack-trace-exposure | `projects/soul-continuity/test/adapters/mock-apis.ts:119` | DESCARTE PROPUESTO | Servidor simulado de pruebas; el cuerpo es un objeto de test, no una traza real. |
| 61 | FuzzingID | proyecto | PENDIENTE | Pide un arnés de fuzzing; trabajo nuevo. |
| 64 | CIIBestPracticesID (baja) | proyecto | PENDIENTE | Insignia OpenSSF: trámite de la operadora (cuenta externa). |

## Resumen

- 6 corregidas (#13, #72, #73, #74, #75, #77); 19 descartes propuestos (#132, #20, #126, #23, #24, #48, #106-#113, #128, #63, #101, #102, #119); 18 pendientes.
- No se ha cerrado ninguna alerta en GitHub.
- Límite: no se ha podido ejecutar CodeQL ni Scorecard en local; «corregida» significa cambio con test local, no confirmación del reanálisis.
