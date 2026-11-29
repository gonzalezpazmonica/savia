---
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-11-29
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-530]
origin: "Adopción de open-ontologies para los glosarios de SaviaDomains, decidida por la operadora por pregunta interactiva el 2026-11-28 («Glosario SKOS en Domains»; registro de la orquestadora, no texto literal). El lint se construyó en la rama agent/feat-20261128-domain-glossary-lint antes de tener spec escrita; tres rondas de revisión independiente (r1-r3) lo dejaron en HOLD solo por eso. Esta spec documenta lo construido y propone el gate y la fuente de certificadoras. No se aprueba sola: la aprobación es de la operadora."
timeline:
  - from: "2026-11-29"
    learned: "2026-11-29"
    value: "PROPOSED"
    source: "worker autónomo; encargo de la orquestadora tras la revisión r3"
---

# SE-545 — Lint de glosarios de dominio (SKOS + SSSOM)

> **En una línea.** Un glosario de SaviaDomains solo pasa si su estructura es válida y ningún término figura como `certified` sin que lo haya certificado una persona de una lista positiva.

## Problema (verificado en origin/main 2fd251e46, 2026-11-29)

1. SaviaDomains (repo privado) va a publicar glosarios por dominio en formato SKOS con correspondencias SSSOM. El primer consumidor es el piloto del dominio SFT: PR #6 de `savia-domains` (borrador; cabeza `a0476689a` el 2026-11-29, dato que caduca en cuanto la PR avance; 14 términos en `draft`, correspondencias vacías). Su documentación de formato (`docs/domain-glossary-format.md` en esa PR) remite a este lint.
2. SaviaDomains no tiene CI propio: su repo no contiene `.github/workflows` (comprobado con la API de GitHub). Nada valida hoy un glosario antes de fusionarlo.
3. El riesgo principal es de autoridad, no de formato: un término `certified` dice a cualquier lector que una persona lo ha validado. Si un agente puede escribir `certified`, la certificación no vale nada.

## Qué decide esta spec

### D1. El lint (ya construido en la rama)

`scripts/domain-glossary-lint.py GLOSARIO CORRESPONDENCIAS [--certifier P]...`, con fallo cerrado (rc=1 y mensaje en cualquier duda):

- Lee solo los bloques `yaml` (glosario) y `tsv` (correspondencias) de primer nivel en ficheros `.md`; los de dentro de otras vallas son ejemplos y se ignoran.
- Glosario: claves obligatorias y cerradas (`id`, `prefLabel`, `altLabel`, `definition`, `broader`, `scopeNote`, `status{state,person,date}`), sin claves repetidas, `broader` existente y sin ciclos a cualquier profundidad.
- Correspondencias: cabecera `subject_id predicate_id object_id justification`, predicados `skos:exactMatch|closeMatch|broadMatch`, sin mapeos duplicados, un solo predicado por par `subject_id`–`object_id` (SKOS S46: `exactMatch` es disjunto de `broadMatch`; la regla es más estricta que SKOS a propósito) y `subject_id` presente en el glosario.
- `certified` solo si `status.person` está, con comparación exacta, en la lista `--certifier`. Sin lista, ningún término puede estar certificado.

El lint no detecta autoría de IA: confía en el `person` declarado. Por eso la lista de certificadoras es la pieza de autoridad (D3).

### D2. Gate propuesto (recomendación; decide la operadora)

**Recomendado:** la revisión de cada PR de `savia-domains` que toque un `glosario.md` o `correspondencias.md` ejecuta el lint sobre cada par de ficheros del dominio y adjunta la salida al veredicto. Un rc≠0 es HOLD. Es el único punto de paso que hoy existe en Domains (no tiene CI).

Alternativa: un workflow de GitHub Actions en `savia-domains`. Se descarta de momento porque el lint vive en Savia y el workflow tendría que traer este repo; queda abierta si Domains crece.

Fuera de esta spec: integrar el lint en `scripts/savia-domains-cupulas.py --check`. Esa herramienta abre cúpulas N1 y no conoce los glosarios; mezclarlas acopla dos ciclos de vida distintos.

### D3. Fuente de `--certifier` (recomendación; decide la operadora)

**Recomendado:** la lista vive en el repo privado `savia-domains`, en un fichero `docs/certificadoras.md` con un identificador por línea (alias, no nombre real), y se modifica solo por PR que fusiona la operadora. Hoy la lista está vacía, así que ningún término puede certificarse, lo que coincide con el piloto (todo en `draft`).

Un agente nunca figura en la lista. Añadir o quitar a alguien es una decisión de la operadora.

## Criterios de aceptación

- AC1. `python3 -m unittest tests/test_domain_glossary_lint.py` pasa y lo ejecuta CI a través de `tests/bats/test-domain-glossary-lint.bats`.
- AC2. Un `certified` sin `--certifier` da rc=1; con la persona exacta en la lista da rc=0; con mayúsculas distintas da rc=1.
- AC3. Sobre el piloto SFT de la PR #6 de `savia-domains` (todo `draft`), el lint da rc=0. Pendiente de medir: ninguna revisión ha podido ejecutarlo sobre esos ficheros (el guard de cúpulas impide leerlos desde la cadena) y no hay informe de medición; se citará aquí cuando exista.
- AC4. La pieza de autoridad (D1, último punto) tiene tests escritos por dos proveedores distintos y el código pasa ambos antes de fusionar.
- AC5. Las decisiones D2 y D3 constan como aceptadas por la operadora en el body de la PR o en el `timeline` de esta spec.

## Fuera de alcance

- Detectar si una definición la redactó una IA.
- Contrastar las definiciones con sus fuentes.
- Validar la forma CURIE de `object_id` y `justification`, o exigir el vocabulario `semapv:`. Se endurecerá si Domains lo pide.

## Riesgos

- Una persona de la lista certifica por error un término generado por IA. Mitigación: la lista es corta, se mantiene por PR y el lint no puede impedirlo; es una responsabilidad humana.
- El lint vive en Savia y Domains depende de él. Si cambia el formato, deben cambiar los dos en PRs coordinadas.

## Aprobación

Pendiente. La operadora aprueba o corrige D2 y D3; sin esa aprobación la rama no se fusiona (Rule 8).
