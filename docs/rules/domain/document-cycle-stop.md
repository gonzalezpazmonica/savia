---
context_tier: L2
token_budget: 700
---
# Parada de ciclos documentales — sin dato ni consumidor nuevo, no hay versión nueva

> Adoptada por la operadora el 2026-11-28 (práctica HT-LHR-09 generalizada). Origen: EDOA TC06/TC07 (documento privado de la operadora). Aviso: `scripts/document-cycle-check.sh` (advisory en `bash scripts/validate-ci-local.sh`, también en `--quick`). Sin hooks.

Es la cara documental de «conectar antes de construir» (la regla que retiró SE-513 y convirtió SE-535 en retirada): igual que no se construye código sin consumidor, no se redacta otra versión de un documento que nadie va a usar de otra manera. Un expediente que gira entre redactoras (personas, modelos o familias de modelos distintas) sin traer nada nuevo se reescribe a sí mismo: crece, parece maduro y no ha aprendido nada.

## Cuándo una versión nueva está justificada

Una versión nueva, enmienda o reescritura de un documento, informe o spec solo se redacta si trae **al menos uno** de estos motivos, y lo declara:

| Motivo | Qué cuenta | Qué no cuenta |
|---|---|---|
| `dato nuevo` | medición, experimento, reproducción, fallo observado o fuente que no estaba en la versión anterior, con ruta, commit o referencia | una relectura del mismo material, otra redacción de la misma idea |
| `consumidor nuevo` | un flujo, script, spec o persona concreta que va a usar el documento y hoy no puede; se nombra | «podría servir para…» |
| `decisión humana` | una decisión de la persona con autoridad que cambia lo decidido, con fecha | la recomendación de un agente |
| `errata` | corrección de un error de hecho o de una referencia rota | cambio de estilo |
| `seguridad` | un riesgo que el texto actual deja abierto | — |

## Cuándo se para

Se para el ciclo, sin redactar la versión, cuando se cumple cualquiera de estas condiciones:

1. La versión propuesta no puede declarar ninguno de los cinco motivos.
2. Dos versiones seguidas del mismo documento solo declaran cambios editoriales (consolidar, reordenar, fundir objeciones) sin dato nuevo.
3. La versión la pide otra redactora (otro modelo u otra sesión) y su único argumento es la crítica de la versión anterior, sin evidencia que cambie una decisión.

Al parar, el documento queda en su última versión con una nota de cierre: qué faltaría (el dato o el consumidor) para reabrirlo y quién puede hacerlo.

## Quién decide

- **Parar** lo puede hacer cualquiera, y un agente **debe** hacerlo: ante la condición 1–3 no redacta, propone el cierre y la lista de lo que faltaría.
- **Reabrir** lo decide solo la persona con autoridad sobre el documento (en Savia, la operadora; en un proyecto, su responsable), con un motivo de la tabla. Una crítica entrante, por convincente que sea, no reabre por sí sola.
- Un agente no puede declarar `decisión humana` por su cuenta: la cita lleva fecha y texto literal de la persona.

## Cómo se declara y se comprueba

En toda versión nueva fechada de `docs/specs/` desde el 2026-11-28 —sección `## Enmienda <fecha> …` o `### Enmienda <fecha> …`, o sección añadida cuyo encabezado lleva `(añadida <fecha>)`—, una línea dentro de la propia sección:

```
**Motivo de la versión:** <dato nuevo|consumidor nuevo|decisión humana|errata|seguridad> — <detalle>
```

Con `decisión humana`, el detalle lleva la fecha y el texto literal de la persona entre comillas angulares («…»). `scripts/document-cycle-check.sh` avisa (WARN, nunca bloquea) de cada versión fechada sin esa línea, con un motivo fuera de la tabla o con `decisión humana` sin fecha ni cita; ignora los bloques de código cercados. El aviso no juzga si el motivo es verdadero: eso lo comprueba la revisión humana de la PR. Las enmiendas anteriores al 2026-11-28 no se reabren.

Fuera de `docs/specs/` (documentos de Labs, informes, expedientes) la regla aplica igual, sin aviso automático: la revisora pide el motivo antes de aceptar otra versión (Rule 27 de `critical-rules-extended.md`, que se lee al tocar docs).

## Relacionadas

`radical-honesty.md` (no presentar un cambio editorial como avance), `comprehension-gate.md` (confirmar con la persona antes de redactar), SE-536 (retirada por falta de consumo y su salvaguarda).
