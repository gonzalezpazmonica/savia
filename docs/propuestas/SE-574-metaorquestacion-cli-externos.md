---
id: SE-574
title: "SE-574 — Metaorquestación de CLI externos"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-19
author: Codex
phase: A
risk: L2
human_surface: false
related_specs: [SE-457, SE-461, SE-477, SE-495, SE-531, SE-557]
origin: "Decisión de la operadora por pregunta interactiva el 2026-12-19: excepción a la congelación del 2026-11-25, primero la spec y después la implementación por fases. Solo spec, sin implementar."
timeline:
  - from: "2026-12-19"
    learned: "2026-12-19"
    value: "PROPOSED"
    source: "operadora, decisión por pregunta interactiva, 2026-12-19"
---

# SE-574 — Metaorquestación de CLI externos

> **Priority:** P1 · **Estimate (human):** 20d · **Estimate (agent):** 20h · **Category:** complex · **Type:** capability

## Objective

Proponer una capacidad instalable por cualquier operador para encadenar CLI de distintos proveedores con revisión independiente, aislamiento, presupuestos y cola persistente. La decisión de la operadora del 2026-12-19 exceptúa esta spec de la congelación del 2026-11-25 (`docs/ROADMAP.md:34`); la excepción aún no consta en ese documento, cuya única excepción escrita es otra, y la persona la confirma al revisar. La implementación queda para fases posteriores y requiere aprobación. Las estimaciones son preliminares, sin medición.

## Principles affected

- #1 Soberanía: clasificación y aislamiento antes de cada llamada.
- #2 Independencia: adaptadores opcionales y perfiles locales intercambiables.
- #5 y regla 8: la persona conserva la autoridad; ningún veredicto aprueba PR ni fusiona.

## Design

### Overview

Reutilizar los contratos, preflight y ejecución existentes; no crear otro motor paralelo. Cada fase requiere evidencia y revisión antes de la siguiente. La comparación de proveedores se remite a `docs/specs/SE-495-pr-task-bench.spec.md:125` y `docs/specs/SE-477-comparison-statistics-minimum.spec.md:1`, sin métricas nuevas.

### Inventario y puntos de extensión

- `scripts/dual-cli/protocol.py:51` valida eventos v1 y en línea 59 solo admite codex y opencode: `agy` produce `INVALID_EVENT`. `scripts/model-capability-resolver.sh:84` y `:87` usan `unknown` sin metadatos reconocidos; no se presupone soporte para agy.
- `scripts/dual-cli/contracts.py:89` define solicitud y `:139` registro de adaptadores; `scripts/dual-cli/runtime.py:47` coordina ejecución. `scripts/dual-cli/codex_executor.py:164` implementa un adaptador; `scripts/dual-cli/codex_launch.py:27` su entrada y `scripts/dual-cli/codex_profile.py:98` comprueba aislamiento.
- `scripts/dual-cli/policy.py:18` interpreta decisiones; `scripts/dual-cli/gates.py:142` evalúa puertas; `scripts/dual-cli/preflight.py:16` valida precondiciones. Ninguna extensión elude estas puertas.
- Fichas existentes: `contracts/runtime/claude-code.yaml:3`, `contracts/runtime/codex.yaml:3`, `contracts/runtime/opencode.yaml:3`, `contracts/runtime/yema.yaml:3`; `scripts/harness_ficha.py:87` valida y `:248` consulta confinamiento. Lo no medido permanece no medido.
- Arquitectura y composición: `.claude/skills/harness-architecture/SKILL.md:1`, `docs/specs/SE-457-harness-architecture-skill.spec.md:58`, `docs/specs/SE-461-effect-composition-contracts.spec.md:53`. Autoridad y separación: `docs/rules/domain/autonomous-safety.md:13`, `docs/rules/domain/autonomous-safety-merge-sprint.md:12`, `docs/rules/domain/autonomous-safety-merge-grant.md:1` y `docs/rules/domain/maker-checker-protocol.md:20`.

### Components

| Componente | Tipo | Función |
|---|---|---|
| Cadena maker-checker | Extensión | Vincular revisión independiente a revisión exacta |
| Adaptador agy | Opcional | Ejecutar CLI oficial con confinamiento verificable |
| Presupuesto | Política | Reservar cuota por proveedor sin doble cómputo |
| Cola | Servicio local | Persistir y relevar trabajos con límites de concurrencia |

### Contracts

**Fase 1 — maker-checker.** Entrada: identificador de trabajo, rama `agent/*`, SHA completo, proveedores y máximo positivo de rondas. Maker escribe solo en su rama; checker de proveedor distinto recibe instantánea de ese SHA en solo lectura. Resultado estructurado cerrado: `APPROVE` sin hallazgos bloqueantes o `HOLD` con hallazgos P0, P1 o P2, todos bloqueantes; campos desconocidos, veredicto malformado o SHA distinto producen bloqueo. Marca persistida incluye trabajo, ronda, SHA, proveedor y veredicto; el controlador la verifica contra resultado y estado del árbol antes de aceptarla. Un nuevo SHA invalida la marca. Agotar rondas deja trabajo bloqueado para una persona. El veredicto es evidencia interna, nunca aprobación de PR ni merge.

**Fase 2 — agy.** Añadir ficha `contracts/runtime/` y frontend al protocolo v1 manteniendo validación estricta. Antes de cada llamada verificar clasificación, disponibilidad, versión, aislamiento y `useG1Credits=false`; sin prueba, no ejecutar. `--mode plan` y ausencia de órdenes de terminal por defecto, con restricciones impuestas por el entorno, no solo el prompt. Si falla el sandbox propio, por ejemplo por restricciones de espacios de usuario, usar bubblewrap donde sea verificable: HOME tmpfs, únicamente directorio del caso y directorios necesarios del CLI, con permisos mínimos; probar acceso denegado fuera de ellos. Sin aislamiento verificable, bloquear. El CLI oficial se invoca como subagente; no se usa como intermediario de inferencia para otro programa ni se comparte cuota. La compatibilidad y condiciones vigentes del proveedor deben verificarse y documentarse antes de activar el adaptador. Validar stream-json: init identifica modelo solicitado, exactamente un result con `status=SUCCESS` y `structured_output` conforme al esquema acordado; duplicados, ausencia, error o modelo diferente bloquean. No inferir éxito por exit code. Observado en la ayuda de agy 1.6.1 (2026-12-22): existen `--mode plan`, `--sandbox`, `--output-format stream-json` y `--json-schema`; su efecto queda sin medir. Por confirmar, sin salida versionada que lo pruebe: la clave `useG1Credits` de la configuración local, la forma de los eventos `init` y `result` y los campos `status` y `structured_output`. La fase no se aprueba sin fijar versión y adjuntar una salida real saneada.

**Fase 3 — cuota.** Presupuesto diario configurable por CLI/proveedor y unidad explícita; reservas atómicas antes de lanzar, reconciliadas por identificador único de intento con el consumo observado. Cuota agotada o coste previsto superior al saldo reencola sin pérdida ni fallo; cuota o coste desconocidos bloquean el despacho hasta resolución, nunca se registran como cero. Límite diario y zona horaria explícitos; el sistema nunca activa facturación. Coste, consumo, reservas y procedencia visibles por proveedor, sin sumar dos veces un intento; sin conversión implícita entre unidades. El recibo de coste es el de SE-557 (`docs/propuestas/SE-557-coste-por-cadena-con-procedencia.md:43`, `scripts/csc-cadenas.py`): procedencia `estimado`, `contrastado` o `desconocido`, coste no medido nulo y nunca cero, y correcciones que referencian el original. SE-574 no crea otro recibo ni registro de coste. SE-557 descartó (`:35`) un servicio de economía, reservas y router adaptativo porque mide a posteriori; aquí las reservas hacen falta porque dos despachos simultáneos pueden ver el mismo saldo y superar el límite antes de que exista ningún recibo. Se limitan al control de admisión local en el backend de la cola, sin servicio de economía ni router, y reabrir ese descarte requiere aprobación de la persona.

**Fase 4 — cola y relevo.** Trabajo durable con ID estable, prioridad de dos cifras `00`–`99` (00 primero, FIFO en empate), clasificación, estado e intentos. Transiciones atómicas: pendiente → reservado → ejecutando → terminado/bloqueado o reencolado; recuperación tras caída distingue resultado incierto de trabajo pendiente y no relanza efectos inciertos automáticamente. Registro durable de inicio y fin por intento, sin contenidos sensibles. Límite configurable de concurrencia por proveedor con reserva atómica entre procesos. En Linux puede usarse `systemd-run --user` con supervivencia comprobada al cierre de sesión; macOS y Windows quedan no soportados en v1 hasta disponer de lanzador y pruebas equivalentes. Sin backend persistente verificado no se despacha.

### Configuration

Perfil local gitignored por operador, sin cuentas ni rutas personales incorporadas al repo: proveedores habilitados, clasificación, modelos, límites, zona horaria, concurrencia y rondas. Todo desactivado por defecto; adaptadores se detectan sin instalar dependencias automáticamente. Clasificación obligatoria, con lista cerrada de niveles que pueden salir a un proveedor cloud: N1, sin condición; N2, solo con autorización expresa de la persona operadora para ese trabajo y proveedor, registrada en un recibo local ligado al identificador del trabajo, al proveedor y al digest del contenido enviado; sin recibo válido bloquea. N3, N4, N4b y clasificación ausente, desconocida o inválida bloquean siempre: ni configuración ni autorización los habilitan (niveles en `docs/rules/domain/context-placement-confirmation.md`). Contenido de varios niveles toma el más restrictivo. La clasificación y el recibo se comprueban antes de cada llamada, incluidos checker y reintentos. Dos perfiles independientes no comparten estado, credenciales ni cuota.

## Acceptance criteria

1. Fase 1: pruebas con dos proveedores simulados verifican rama, aislamiento de lectura, SHA y marca; mismo proveedor, cambio de SHA, marca falsa, P2 o rondas agotadas bloquean sin merge ni aprobación.
2. Fase 2: pruebas de contrato y stream con CLI simulado aceptan init y result válidos; modelo distinto, result duplicado, esquema inválido, créditos habilitados o confinamiento ausente bloquean antes de aceptar resultado. Prueba de confinamiento verifica denegación de escritura fuera del caso y HOME temporal, incluida caída del sandbox propio.
3. Fase 3: pruebas concurrentes muestran reservas atómicas, reencolado por cuota y ausencia de doble cobro al repetir recibo; coste desconocido bloquea y nunca activa facturación. Probar exactamente el límite y una unidad por encima.
4. Fase 4: pruebas reinician el supervisor y cierran la sesión gráfica, comprueban persistencia, orden y registro; backend ausente bloquea y dos trabajadores no superan el límite. Un intento de efecto incierto no se relanza automáticamente.
5. En cada fase, pruebas multioperador verifican separación; N1 se despacha; N2 sin recibo, o con recibo de otro trabajo, proveedor o contenido, bloquea, y con recibo válido se despacha; N3, N4, N4b y clasificación ausente o desconocida nunca llegan a un proveedor cloud, tampoco presentando un recibo. La suite relevante y las regresiones de contratos existentes pasan.

## Out of scope

- Implementación, publicación, aprobación de PR o merge autónomos.
- Compartir cuotas, facturación automática, intermediación de inferencia y ejecución sin aislamiento probado.
- Soporte de lanzamiento persistente en macOS o Windows en v1; comparativas distintas de SE-495 y SE-477.

## Dependencies

Reutiliza infraestructura dual-cli y fichas SE-531; se coordina con SE-461 y SE-495. El orden de despliegue y dependencias efectivas se verificará antes de aprobar cada fase; no se afirma que esas specs estén implementadas. La decisión de la operadora sobre esta excepción no aprueba la implementación.

## Migration path

Instalaciones existentes permanecen desactivadas. Activación por perfil y por fase tras comprobaciones; desactivar impide nuevos despachos, conserva cola y evidencia, y requiere reconciliar intentos en curso antes de retirar el servicio.

## Impact statement

Una interfaz común permitiría revisar cambios entre proveedores y gestionar sus límites sin trasladar la decisión final. Su utilidad depende de confirmar aislamiento, condiciones de proveedor y recuperación de procesos en cada plataforma soportada.

## Decisiones abiertas

Fijar esquema exacto de marca y resultado, unidad y estimación de reserva por proveedor, backend durable y política de recuperación, mecanismos de aislamiento por plataforma y evidencia de condiciones del proveedor. Los valores predeterminados concretos requieren aprobación antes de implementar.
