---
id: SE-554
title: "SE-554 — Skills canónicas con manifiestos finos por cliente"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L2
human_surface: true
related_specs: [SE-362]
origin: "Idea tomada de spotify/portal-ai-plugins (Apache-2.0), citada en el encargo del operador del 2026-12-03: un único directorio canónico de skills y un manifiesto fino por cliente, en vez de copias por cliente que se desfasan. Esta semana el gate de estándares falló por un desfase. Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora; encargo integra-20261203-specs"
---
# SE-554 — Skills canónicas con manifiestos finos por cliente

> **Estado: PROPOSED. No implementada.** Propone que cada artefacto reutilizable (skill, comando, agente) tenga una sola fuente canónica y que cada cliente (Claude Code, OpenCode y otros) lo consuma mediante un manifiesto fino, no mediante una copia. Antes de decidir nada, esta spec separa lo que ya se sabe del repositorio de lo que no.

## Problema

El encargo describe «copias en `.opencode/` que se desfasan». Lo leído en el repositorio hoy, antes de proponer:

| artefacto | cómo llega a `.opencode/` hoy | fuente canónica |
|---|---|---|
| skills (`.opencode/skills`) | enlace simbólico a `../.claude/skills` (modo git 120000) | `.claude/skills/` |
| comandos (`.opencode/commands`) | enlace simbólico a `../.claude/commands` (modo git 120000) | `.claude/commands/` |
| agentes (`.opencode/agents/*.md`) | **copia convertida**, generada por `scripts/agents-opencode-convert.sh --apply` (esquema de Claude Code → esquema de OpenCode: `tools` lista → mapa, `color` con nombre → hex) | `.claude/agents/` |

Es decir: skills y comandos **no** son copias en este árbol; los agentes sí. El desfase que rompió el gate de estándares esta semana encaja con los agentes: el gate `agent-schema` de `scripts/standards-compliance-gate.sh` ejecuta `agents-opencode-convert.sh --check` y falla si la conversión produciría un contenido distinto del que hay en `.opencode/agents/`. Esta spec no afirma la causa concreta de ese fallo concreto: no se ha reproducido aquí.

Los problemas reales que la idea de Spotify intenta resolver, y que sí aplican:

1. **Copias generadas que alguien edita o que se olvidan de regenerar.** Hoy el único freno es el `--check` del gate, que avisa tarde (en la PR).
2. **Manifiesto implícito.** Qué skill ve cada cliente, con qué nombre y con qué límites no está declarado en un sitio; está repartido entre el convertidor, el instalador y las convenciones de carpeta.
3. **Un cliente nuevo cuesta un convertidor nuevo.** Cada cliente que se añada repetirá el patrón del convertidor de agentes.
4. **Los enlaces simbólicos no son universales.** Hay instalaciones en las que no se pueden crear (Windows sin las opciones adecuadas); la solución actual de skills y comandos depende de ellos.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 9:00, un agente añade una skill nueva en el directorio canónico. Ningún otro fichero cambia a mano: los manifiestos de cliente la recogen por patrón y el control de coherencia confirma que cada cliente la ve.
2. Son las 10:30, el operador añade un cliente nuevo. Escribe un manifiesto de unas pocas líneas (qué directorio canónico lee, qué campos renombra, qué excluye) en lugar de un convertidor. El control lo ejecuta contra todas las skills y falla si alguna no se puede representar.
3. Son las 12:00, una persona edita a mano un fichero generado para un cliente. El control de «generado = regenerable» falla en la PR con el nombre del fichero, antes de que el desfase llegue a main.
4. Son las 15:00, la instalación está en un sistema donde los enlaces simbólicos no funcionan. El manifiesto declara una estrategia alternativa (copia generada con huella) y el control comprueba la huella en lugar del enlace.
5. Son las 17:00, una skill usa una capacidad que un cliente no soporta. El manifiesto de ese cliente lo declara («no soportada») y el cliente no recibe la skill, en lugar de recibirla rota.

### Palabras de la persona

Pendiente. Se copiará la cita literal del operador, con fecha, tras la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

### Qué SÍ será

- Un inventario de qué artefactos se consumen por enlace, por copia generada o por lectura directa.
- Un esquema de manifiesto por cliente, pequeño y declarativo.
- Un control de coherencia: toda skill canónica es visible o está excluida con motivo en cada cliente.
- Una estrategia para instalaciones sin enlaces simbólicos.

### Qué NO será

- No elimina ni cambia el convertidor de agentes hasta que el manifiesto lo sustituya y esté probado.
- No cambia lo que dice ninguna skill.
- No importa código de Spotify ni añade dependencia: se toma el patrón (Apache-2.0), con la atribución que corresponda si se copia texto. Esta spec no ha leído el repositorio de origen; el patrón es el que describe el encargo.

## Lo que no se sabe todavía

Se declara para que nadie lo dé por resuelto:

- **Qué otros clientes consumirán skills** y con qué formato. Hoy hay dos, y el segundo (OpenCode) las lee por enlace.
- **Cuántas skills usan campos que un cliente no entiende.** No se ha medido; es el primer dato de S0.
- **Si el enlace simbólico es el desfase real.** Puede que el gate de esta semana fallara solo por agentes. Hay que reproducirlo antes de mover nada.
- **Si el diseño de Spotify sirve tal cual.** No se ha leído su manifiesto; se decide con el esquema real delante.
- **Cómo se comportan las instalaciones sin enlaces.** No hay hoy una medición; se mide en una instalación real antes de elegir estrategia.
- **Por qué `.opencode/agents/` tiene más entradas que `.claude/agents/`.** Puede ser un subdirectorio o ficheros huérfanos; no se ha comprobado y no se asume.

## Diseño propuesto

### D1. Inventario (S0)

Un informe de solo lectura que, para skills, comandos, agentes y reglas, indica: fuente canónica, forma en que cada cliente la consume (enlace, copia generada, lectura directa), número de elementos por lado y diferencias. Sin cambiar nada. Responde a «qué se desfasa hoy» con datos.

### D2. Manifiesto fino por cliente

Un fichero por cliente, p. ej. `clients/<cliente>.manifest.json`, con: `canonical` (directorio de origen), `include`/`exclude` (patrones), `rename` (mapa de campos), `unsupported` (capacidades que el cliente no soporta y qué hacer: omitir o fallar), `strategy` (`symlink` | `generated` | `direct`) y `fingerprint` (para `generated`). Pequeño a propósito: si un manifiesto necesita código, es un convertidor, no un manifiesto.

### D3. Control de coherencia

`scripts/clients-manifest-check.py`: para cada cliente, aplica el manifiesto a la fuente canónica y comprueba que (a) todo lo canónico está incluido o excluido con motivo, (b) lo generado coincide con la huella, (c) no hay ficheros de cliente sin fuente canónica. Fail-closed: manifiesto ilegible o campo desconocido es fallo.

### D4. Camino de migración

No se rompe nada: primero D1 y D3 en modo informe; después el manifiesto de OpenCode describe lo que ya se hace (enlaces y convertidor de agentes) y el control comprueba que el manifiesto reproduce el estado actual; solo entonces se plantea sustituir el convertidor de agentes. Reversión: borrar los manifiestos y el control; el estado anterior no cambia.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El informe D1 se ejecuta sobre el repositorio, no modifica nada y lista, por artefacto y cliente, enlace/copia/lectura directa y diferencias.
- **AC-2.** El manifiesto de OpenCode, aplicado a la fuente canónica, reproduce byte a byte el contenido actual de `.opencode/agents/` (o explica cada diferencia).
- **AC-3.** Añadir una skill canónica de prueba la hace visible en cada cliente sin editar más ficheros.

Casos negativos:

- **AC-4.** Editar a mano un fichero generado para un cliente hace fallar el control, con el nombre del fichero.
- **AC-5.** Una skill que usa una capacidad declarada `unsupported` por un cliente con acción `fail` hace fallar el control; con acción `omit`, no llega al cliente.
- **AC-6.** Un fichero de cliente sin fuente canónica hace fallar el control.
- **AC-7.** Un manifiesto con un campo desconocido, ilegible o sin `canonical` falla; nunca se ignora.
- **AC-8.** En una instalación de prueba sin enlaces simbólicos, la estrategia `generated` produce el mismo contenido que el enlace y el control lo acepta; con la huella cambiada, falla.
- **AC-9.** El informe de D1 no inventa: un artefacto que no puede clasificar sale como «desconocido», no como «ok».

## Slice S0 — Prototipo navegable

prototipo: informe D1 sobre el repositorio, con la tabla artefacto × cliente × forma de consumo y la lista de diferencias entre `.claude/agents/` y `.opencode/agents/`.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Cambiar el contenido de skills, comandos o agentes.
- Soportar un tercer cliente concreto (la spec solo hace que añadirlo sea barato).
- Traducir nombres de modelos: se mantiene la regla de tiers por frontend y modelos solo en la definición local.
- Publicar las skills como paquete externo.

## Riesgos

- **Resolver el problema equivocado.** Si el desfase real son solo los agentes, un manifiesto para skills es trabajo de más. Mitigación: S0 mide antes de diseñar.
- **Manifiesto que crece hasta ser código.** Se limita D2 a campos declarativos.
- **Doble fuente durante la migración.** Mitigación: el manifiesto describe el estado actual antes de sustituir nada (D4).
- **Licencia.** Si se copia texto del repositorio de origen, atribución Apache-2.0; esta spec solo toma el patrón.

## Preguntas para la operadora

1. **¿Seguimos adelante con S0 (solo el informe de lo que se desfasa)?**
   - A. Sí, solo el informe (recomendada).
   - B. Ir directamente al manifiesto.
   - C. No: arreglar el desfase de agentes y dejar la idea archivada.
2. **¿Qué estrategia para instalaciones sin enlaces simbólicos?**
   - A. Copia generada con huella (recomendada).
   - B. Exigir enlaces y documentar el requisito.
3. **¿El manifiesto vive en este repositorio o en la instalación?**
   - A. En el repositorio, uno por cliente soportado (recomendada).
   - B. En la instalación, por operador.

## Dependencias y relación

- Parte de `scripts/agents-opencode-convert.sh` y del gate `agent-schema` de `scripts/standards-compliance-gate.sh`.
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
