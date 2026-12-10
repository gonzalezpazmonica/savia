---
status: IMPLEMENTED
approved_at: 2026-10-20
approved_by: "operadora, AskUserQuestion 2026-10-20 (sprint nocturno de Savia)"
priority: P0
developer_type: agent-single
created: 2026-10-20
author: Savia
phase: A
risk: L2
related_specs: [SE-244, SE-425, SE-451]
origin: output/research/20261020-learnings-inditex.md (L2, L3, L7); output/research/20261020-learnings-zero-breach.md (A4, delta S5)
resource: https://github.com/InditexTech/gh-actions
---

# SE-442 — Cadena de suministro de la CI: acciones fijadas por SHA, Dependabot, CodeQL, Scorecard y divulgación coordinada

## Estado: IMPLEMENTED con resto

Graduada el 2026-11-21 (PR #1642) con tres condiciones de `docs/evidence/graduacion-s27/SE-442.md` que no se cumplieron; la revisión de seguridad de #1642 las marcó P1. El estado es IMPLEMENTED con resto, y el resto está en la cola S27 de `planning-state.json`:

- **RESTO-442-a** (S): enmendar AC5. Scorecard no corre en el PR: la acción publica solo desde la rama por defecto. Texto nuevo: «CodeQL en el PR; Scorecard en main (push y semanal)».
- **RESTO-442-b** (S): enmendar AC9. Quedan tres `pip install` sin hash: `evals-ci.yaml:60` y `:62`, y `templates/pr-agent-review.yml:96`. Registrarlos como excepción con motivo o fijarlos con hash.
- **RESTO-442-c** (decisión de la operadora): triaje de las alertas abiertas de code scanning (59 al corte: 1 crítica y 19 altas). Cada una, corregida con causa raíz o descartada con motivo. La spec lo exigía y no consta.

## Problema

La CI ejecuta código de terceros con el token del repositorio. Medido sobre `main` (a15eae38f):

- `.github/workflows/*.yml` contiene 51 referencias `uses:` externas. 31 están fijadas a un SHA de 40
  hex; **20 no**: `actions/checkout@v4` (6), `actions/github-script@v7` (7),
  `actions/upload-artifact@v4` (5), `actions/setup-python@v5` (1) y `gitleaks/gitleaks-action@v2` (1).
  Dos líneas ya llevan el comentario `# TODO: pin to SHA`: la deuda está reconocida y sin cerrar.
- No existe `.github/dependabot.yml`. SE-244 (`IMPLEMENTED`) cubre vulnerabilidades de dependencias
  (`dependency-audit.yml`: pip-audit y npm audit), pero excluye de forma explícita la actualización
  automática y no mira las acciones de GitHub.
- No hay workflow de CodeQL ni de OpenSSF Scorecard. El repo público tiene hooks de seguridad y
  agentes con permisos de escritura, y ninguna medición externa y reproducible de su postura.
- `SECURITY.md` indica cómo reportar (pestaña Security) pero no fija plazo de embargo, crédito ni
  marcado de las releases de seguridad.

## Valor y evidencia

- Una etiqueta móvil (`@v4`) permite que el autor de la acción, o quien comprometa su cuenta, cambie
  lo que se ejecuta con nuestros permisos sin que haya un cambio en este repo. Fijar el SHA convierte
  ese riesgo en un cambio revisable. Es el vector de cadena de suministro más barato de cerrar.
- Evidencia de práctica: el catálogo de acciones de Inditex Tech exige fijar todo a un SHA inmutable
  (`gh-actions/README.md`: «Consumers must pin every catalog reference to an immutable commit SHA») y
  sus workflows anotan la versión en un comentario. Scorecard y CodeQL aparecen como workflows
  estándar en sus repos `kumoss` y `cerbia` (solo se leyeron los nombres de fichero, no el contenido).
- Esfuerzo bajo, sin dependencias de otras specs, y protege a todos los PRs de la cola.

## Alcance

| Slice | Entrega |
|---|---|
| S1 | Fijar a SHA las 20 referencias, con comentario de versión (`# v4`). Test BATS `tests/test-ci-actions-pinned.bats` que falla si algún `uses:` externo en `.github/workflows/` y `.github/actions/` no termina en 40 hex. Sin script nuevo: el ratchet de entropía de capacidades (`capability-entropy.py --check`) lo desaconseja. |
| S2 | `.github/dependabot.yml` con ecosistema `github-actions`, frecuencia semanal, agrupado en un único PR por ciclo. |
| S3 | Workflows `codeql.yml` (JavaScript/TypeScript y Python) y `scorecard.yml`, con resultados a code scanning, `permissions` mínimos por job y acciones fijadas por SHA (S1). |
| S4 | `SECURITY.md`: plazo de embargo coordinado, crédito al autor del reporte y marcado de la release de seguridad. |
| S5 | **Requisitos de Python con hashes** (delta 2026-10-20). Lock con hashes de lo que instala `scripts/install-memory-deps.sh` (`scripts/requirements-memory.lock.txt`, generado con `pip-compile --generate-hashes`; `requirements-vector.txt` es un envoltorio de `scripts/requirements-memory.txt` y se actualiza solo si el envoltorio cambia), e instalación con `--require-hashes --only-binary=:all:`. Los `pip install` sin fijar de `ci.yml` (`pytest`) y `dependency-audit.yml` (`pip-audit`) pasan a un lock con hashes propio. Excepciones registradas de `pip install` sin hash en `.github/workflows/` (verificadas 2026-12-03, no se suben versiones): (1) `evals-ci.yaml` `pip install pytest pytest-json-report` y (2) `pip install deepeval`: sin versión fijada (se instala la última) y el fallo se tolera a propósito (`\|\| true`, DeepEval opcional); fijar con hash exigiría elegir versiones nuevas y resolver transitivas, y un lock roto abortaría el paso que hoy degrada con gracia. (3) `templates/pr-agent-review.yml` `pip install "pr-agent==${{ inputs.pr_agent_version }}"`: la versión es un input del consumidor y su valor por defecto `0.27` no existe en PyPI (consultado el JSON de `pr-agent`; las versiones publicadas van de `0.3.0` a `0.51.0` sin `0.27`), así que no hay hash que fijar sin cambiar de versión; además el hash no cabe en una plantilla parametrizada. Seguimiento: corregir el pin por defecto y generar un lock con hashes cuando se decida la versión (decisión de la persona). |

## Fuera de alcance

- Bajar umbrales o silenciar alertas para que pase CodeQL o Scorecard. Cada alerta se resuelve con
  causa raíz o se registra como excepción con motivo (`feedback_root_cause_always`).
- Análisis estático de bash (CodeQL no lo soporta): lo siguen cubriendo shellcheck y los BATS.
- Dependabot para npm y pip (ya hay lockfiles, SE-425): decisión D2.
- Scorecard como gate bloqueante: en esta spec solo mide y publica.
- Firmar o atestar los artefactos de release: ver el delta propuesto de SE-435 (D4); hoy las releases del repo central solo publican notas.

## Criterios de aceptación

| AC | Verificación |
|---|---|
| AC1 | `bats tests/test-ci-actions-pinned.bats` pasa sobre el árbol resultante. |
| AC2 | El mismo test tiene un caso negativo: con un workflow de fixture que contiene `uses: actions/checkout@v4` falla y nombra fichero y línea. Otro caso: `uses: ./.github/actions/x` (local) no falla. |
| AC3 | `grep -rE 'uses: [^./][^ ]*@' .github/workflows \| grep -vE '@[0-9a-f]{40}'` no devuelve líneas. |
| AC4 | `.github/dependabot.yml` es YAML válido (`python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))'`) y declara `package-ecosystem: github-actions` con `schedule.interval: weekly` y un `groups` que cubre `*`. |
| AC5 | `codeql.yml` y `scorecard.yml` existen, son YAML válido y cumplen AC1. CodeQL en el PR; Scorecard en main (push y semanal). Ambos jobs se ejecutan y suben resultados a code scanning (evidencia: enlace al run; no verificable en local). *Enmendado el 2026-12-10 (RESTO-442-a, graduación S27): Scorecard no corre en el PR porque la acción solo publica desde la rama por defecto; `scorecard.yml` dispara en `push` a main, `schedule` semanal y `workflow_dispatch`. Evidencia: `docs/evidence/graduacion-s27/SE-442.md` (`gh run list`: CodeQL `success` en PR y main; Scorecard `success` en main por push y cron). El criterio de fondo no cambia: ambos análisis se ejecutan y publican.* |
| AC6 | `SECURITY.md` contiene las secciones «Plazo de embargo», «Crédito» y «Releases de seguridad» (`grep -c` = 3). |
| AC7 | `bash scripts/validate-ci-local.sh --quick` termina en verde. |
| AC8 | (S5) `scripts/requirements-memory.lock.txt` existe, cada paquete que lista lleva al menos un `--hash=sha256:`, y `scripts/install-memory-deps.sh` instala con `--require-hashes --only-binary=:all:` (`grep -c -- '--require-hashes' scripts/install-memory-deps.sh` ≥ 1). |
| AC9 | (S5) Test BATS `tests/test-requirements-hashed.bats`: con una línea sin hash en el lock de un fixture, falla y nombra la línea; con el lock real, pasa; ningún `pip install` de `.github/workflows/` sin `--require-hashes` ni `-r` a un lock salvo las tres excepciones registradas en S5: las dos de `evals-ci.yaml` (`pytest pytest-json-report`, `deepeval`) y la de `templates/pr-agent-review.yml`. |

## Evidencia del delta S5 (zero-breach)

- zero-breach (Apache-2.0) instala su dependencia opcional con `--only-binary=:all:`, `--require-hashes`
  y los hashes de las wheels de cada plataforma (lectura de `requirements-patterns.txt`, sin ejecutar).
  Contra la sustitución de un paquete en el índice, `pip-audit` (SE-244) no protege: detecta CVE
  conocidas, no un artefacto cambiado.
- Medido sobre `main` (2c54b4f63): `scripts/requirements-memory.txt` fija tres paquetes directos
  (`sentence-transformers`, `faiss-cpu`, `numpy`) con versión y **0 hashes**; las transitivas no tienen
  versión ni hash; `torch==2.8.0` se instala por separado desde el índice CPU de PyTorch en
  `install-memory-deps.sh`. `install-smoke.yml` no usa `pip`.
- Riesgo propio de S5: no existe wheel de alguna dependencia para alguna plataforma. Entonces el lock
  declara la plataforma no soportada, no relaja `--only-binary` (`feedback_root_cause_always`).
- Decisión de la operadora **D4**: tratamiento de `torch` (su wheel CPU solo está en otro índice): el
  lock lo cubre con `--index-url` y hashes, o se declara excepción.

## Riesgos

- Los PRs de Dependabot consumen cuota de revisión. Mitigación: un único PR agrupado por semana.
- Fijar a SHA congela correcciones de seguridad de la acción hasta que Dependabot proponga el
  cambio. Es el comportamiento buscado; se revisa cada semana.
- Ruido inicial de alertas de CodeQL. Se triagea por lotes; la spec no promete cero alertas, promete
  que ninguna se oculta.
- Si el repo no cumple los requisitos de Scorecard (token, rama protegida), el job fallará de forma
  explícita y se documenta qué comprobaciones no aplican.

## Licencia de lo reutilizado

Solo se copia el patrón (fijar a SHA, Dependabot, workflows estándar, requisitos con hashes de zero-breach, Apache-2.0), no código. Las acciones
oficiales `ossf/scorecard-action` y `github/codeql-action` se usan como dependencia de CI, no se
redistribuyen. Su licencia no se verificó en el repositorio de cada una: comprobarla en S3 antes de
mergear (el informe de investigación las daba por Apache-2.0 sin contrastarlo). Compatible con la
licencia MIT de Savia en los dos casos habituales.

## Esfuerzo

S: una sesión corta. S1+S2 son mecánicos; S3 depende de que los jobs corran en la CI real. S5 es S, salvo que el lock de `torch` obligue a una excepción (D4).

## Decisiones pendientes de la operadora

- **D1**: plazo de embargo de divulgación: 30 días (valor de referencia observado) u otro.
- **D2**: ampliar Dependabot a npm y pip, agrupado, o dejarlo para una spec posterior.
- **D3**: lenguajes de CodeQL en la primera versión (propuesta: JavaScript/TypeScript y Python).
- **D4** (delta S5): `torch` en el lock con hashes: cubrirlo con el índice CPU y sus hashes o declarar excepción. Si se acepta D2 (Dependabot para pip), S5 es su prerrequisito: sin lock con hashes, Dependabot propone cambios que no se pueden verificar por hash.

## Referencias cruzadas

SE-244 (auditoría de dependencias, complementaria), SE-425 (lockfiles de npm, misma familia de riesgo),
SE-451 (gobernanza de contribuciones: comparte `SECURITY.md` y `.github/`).

## OpenCode Implementation Plan

### Bindings touched

Ninguno: workflows de GitHub, configuración de Dependabot y documentación. No toca hooks, agentes ni skills.

### Verification protocol

- [ ] `bats tests/test-ci-actions-pinned.bats` en verde y con su caso negativo.
- [ ] Sin cambios de comportamiento en Claude Code ni en OpenCode.

### Portability classification

- [x] **PURE_BASH**
