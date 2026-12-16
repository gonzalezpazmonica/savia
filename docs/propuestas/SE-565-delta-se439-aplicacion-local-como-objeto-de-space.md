---
id: SE-565
title: "SE-565 — Delta a SE-439: la aplicación local como objeto de Space, con un primer caso acotado (SARA, sin runtime universal)"
status: PROPOSED
priority: P2
developer_type: agent-team
created: 2026-12-14
author: Savia
phase: B
risk: L4
human_surface: true
related_specs: [SE-439, SE-432, SE-434, SE-435, SE-436, SE-446, SE-428, SE-429]
origin: "Informe SARA (Sovereign Application Runtime Architecture) de la operadora, 2026-12-10, contrastado por el AS-IS de Space y el inventario de SE-439 de Codex (2026-12-11/12). Decisión previa de la operadora: sin spec nueva salvo que haga falta; primero deltas a SE-439 y un caso de aplicación local. Esta spec es ese delta, no una arquitectura nueva. Solo spec, sin implementar."
timeline:
  - from: "2026-12-14"
    learned: "2026-12-14"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-565 — Delta a SE-439: la aplicación local como objeto de Space

> **Estado: PROPOSED. No implementada. No sustituye ni modifica SE-439** (APPROVED); la precisa para el caso de una aplicación local concreta. L4 y frontera de datos: la implementación exige decisión humana explícita.

## Problema

SARA propuso un runtime de aplicaciones heterogéneas (Linux, VM, Wine, RemoteApp, nodos, macOS). El contraste con el código y las specs deja tres hechos:

1. **Space ya tiene** escritorio web, proyectos, cúpulas, mediación del motor, sandbox del motor, doctor/setup e interop (REST/MCP/A2A cerrada para ejecución). **No tiene** sesión gráfica Linux, compositor, portal propio ni ventanas nativas como objetos, ni F0 (`--kiosk`); no se acredita ninguno de los 21 AC de SE-439.
2. El catálogo de Space es de assets del motor (comandos, agentes, skills, hooks), no de aplicaciones. El `SandboxBackend` aísla el proceso bash del motor, no una aplicación gráfica. «Adapter» existe como proveedor de inferencia y como backend de sandbox; ninguno es un adaptador de runtime de aplicaciones.
3. SE-439 ya diseña la base. Lo que falta es el **recorrido de una aplicación** que la conecte con proyecto, datos, autoridad y recibos: catálogo → lanzamiento autorizado → instancia → superficie → objeto y proyecto → interacción mediada → artefactos y recibos → cierre o recuperación.

Hay una dependencia de seguridad abierta: la prueba S0 de SE-446 registró dos vías de autoaprobación en modo interactivo (`pair.sock` y `engine.sock`) con montaje degradado; el modo mediado quedó sin medir. Hasta cerrarla, no se concede a un agente ninguna operación sobre una aplicación.

## Objetivo

Fijar, como deltas pequeños sobre specs existentes, lo mínimo para que **una** aplicación local (caso elegido por la operadora) sea un objeto de Space sin abrir un runtime universal ni remoto, y dejar claro qué no se presupone disponible.

## Alcance: deltas propuestos

| Spec existente | Delta | Cuándo hace falta |
|---|---|---|
| SE-439 | Separar **aplicación instalada, instancia y ventana**. Identidad observada: IDs estables de instancia y ventana, identidad de proceso resistente a reutilización de PID, cgroup, origen (persona, agente, Soul), sesión o run, y prueba de asociación a la superficie. El título, el app-id autodeclarado o el cwd no conceden lectura ni autoridad. Especificar cómo el servidor liga el token de activación al proyecto y al cliente observado, su consumo único y el rechazo de replay. Aplicaciones de instancia única y ventanas nuevas en un proceso preexistente: nunca reasignar todo el proceso al proyecto del último clic. Pruebas de suplantación y multiinstancia. | Común a cualquier caso. |
| SE-432 | Ventana en la ontología del plano, en su lista accesible, borde, LOD y estados desconocido/desconectado. La posición y los enlaces no cambian permisos. Un thumbnail o un enlace a una app externa no se declara ventana integrada. | Común; referencia breve a SE-439. |
| SE-434 | Perfil acotado de la aplicación o de su tarea estructurada: mounts RO/RW, perfil temporal, red, dispositivos, sockets gráficos, de portal y D-Bus, límites, cancelación y sondas. No se monta HOME ni el bus de sesión completos. Se evalúa el IPC. No es un framework universal de runtimes. | Solo la extensión que necesite ese perfil. |
| SE-436 | Relación proyecto–documento–ventana. Desconocido y N3+ no se rebajan a N1 al proyectarse en la UI. Si la app abre otro proyecto, un fichero sin clasificar, un diálogo o una segunda ventana, se recalcula o restringe, o se marca desconocido y se suspende la exposición a nube. Se clasifican título, miniatura, caché, portapapeles, logs y artefactos. Guardar un PNG o PDF no desclasifica el origen. Asignar un proyecto no certifica que todo el contenido previo sea N1 (endurece AC20 de SE-439). | Común a los artefactos del caso. |
| SE-435 | El doctor comprueba versión y perfil de la aplicación y las dependencias gráficas; diagnostica sin instalar. Soportar apps Flatpak no cambia la exclusión de empaquetar Space en Flatpak. | Para declarar compatibilidad. |
| SE-446 | Cierre documentado del canal de aprobación y regresión en el modo elegido, incluidas las vías que añade la app. | **Previo** a conceder operaciones a agentes. |
| SE-428 / SE-429 | Solo operaciones y scopes concretos si hace falta exponerlos al motor o a clientes externos. Una primera integración conducida por la UI no abre API de runtimes ni amplía interop. | Condicional. |

Además: lanzar, leer por vía estructurada, leer accesibilidad, capturar y enviar entrada son **permisos distintos**, vinculados a identidad, ventana, sesión, nivel, destino local o nube, operación, caducidad y revocación; se revalidan en cada uso y al cambiar de documento o proyecto. La caída del servidor o la pérdida de identidad revoca la autoridad del agente aunque las ventanas humanas sobrevivan. PARA detiene operaciones del agente; cerrar una app con cambios humanos requiere decisión de la persona.

### Divergencia documental a reconciliar al redactar el delta

La copia de diseño privada de la sesión agéntica dice «sin proyecto, con nivel N1»; SE-439 exige **nivel desconocido** con veto a nube. Se toma SE-439 como referencia de seguridad y se reconcilia la copia privada en Labs, sin tocar ahora ninguno de los dos documentos.

### Caso de aplicación local: decisión pendiente de la operadora

Se propone elegir **uno** entre:

- **A. LibreOffice Writer:** revisar y exportar un informe editable; el mayor valor si se priorizan entregables documentales.
- **B. Inkscape (recomendado por el inventario):** diagrama editable de una spec desde un SVG sintético N1 de tres componentes y dos fronteras de datos, sin enlaces ni recursos externos. Entrada acotada, resultado visible y editable, sin captura ni entrada sintética del agente al inicio.
- **C. Blender:** escena 3D y render local; solo si hay un trabajo 3D concreto que justifique el coste mayor.

Condiciones comunes: una máquina Linux de prueba, versión fijada de la aplicación instalada por la persona, datos sintéticos N1 en la primera aceptación, perfil separado y sin red. La persona abre y edita la ventana; el agente empieza solo con operaciones estructuradas acotadas. AT-SPI, captura y teclado sintético no se conceden por defecto. X11, Flatpak, macros, extensiones y GPU no se habilitan por analogía.

**Alternativa de alcance:** si se busca utilidad antes de invertir en la sesión gráfica, acotar solo la tarea de exportación por línea de órdenes y registrar su artefacto en Space. Necesita su propia estimación y puertas, y no se presenta como integración de ventana, F0 ni cierre de SE-439.

### Coste orientativo (baja confianza, no compromiso)

La base común que falta para cualquier caso como ventana integrada se estima en **50–104 días-persona** (decisiones y contrato de identidad, compositor mínimo y entrada humana, catálogo y lanzamiento acotados, recuperación y pruebas negativas, reserva para SE-446). El incremento del caso es de 6–10 (B), 8–15 (A) o 12–25 (C). Es una vertical experimental de SE-439, no F1 ni sustituye al escritorio habitual.

## Fuera de alcance

- Una spec o arquitectura transversal SARA: el contraste no justifica una hoy.
- VM, Wine, RemoteApp, nodos remotos, waypipe, Xpra, macOS o Windows como sesión, Darling o XNU Linux. SARA S3–S6 y R1 quedan sin spec; cualquier frontera L4 nueva exige decisión separada.
- Activar capturas continuas o la política de SE-447 (aplazada).
- Fijar licencias y versiones de las referencias externas: no verificadas en el contraste; se hace por candidato antes de cualquier PoC.
- Cambiar el estado de SE-439 o de otras specs.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Cada delta de la tabla queda como cambio aprobado en su spec de destino (o rechazado con motivo) antes de implementar nada; esta spec no los aplica por sí misma.
- **AC-2.** La operadora elige el caso (A, B o C) o la alternativa de exportación, y la elección queda registrada.
- **AC-3.** Para el caso elegido existe un prerregistro con fixtures sintéticos N1, versión fijada y criterios de entrada, salida y rechazo, antes de cualquier ejecución.
- **AC-4.** El contrato de identidad demuestra, con pruebas, que título, app-id y cwd autodeclarados no conceden lectura ni autoridad, y que el token de activación es de un solo uso.

Casos negativos:

- **AC-5.** Una ventana sin proyecto queda con nivel **desconocido** y sin exposición a nube; abrir un segundo documento o proyecto en la misma instancia recalcula o restringe.
- **AC-6.** Un PID reutilizado o una ventana cerrada no hereda ningún grant; la caída del servidor revoca la autoridad del agente.
- **AC-7.** Ninguna operación de agente sobre una aplicación se concede mientras el canal de aprobación de SE-446 no esté cerrado y verificado en el modo elegido.
- **AC-8.** Una app ausente o incompatible figura como no disponible: sin instalación automática ni *fallback* silencioso.
- **AC-9.** Una demo exclusivamente humana no se acepta como prueba del canal de autoridad del agente.
- **AC-10.** Un thumbnail o un enlace a una aplicación externa no se declara ventana integrada.

## Slices

- **S0.** Decisión de la operadora: caso A/B/C o exportación; confirmar si se busca ventana integrada o solo flujo de artefactos.
- **S1.** Deltas documentales a SE-439, SE-432, SE-434, SE-436 y SE-435 (una PR por spec de destino o un solo paquete, a decidir), con la dependencia de SE-446 explícita.
- **S2.** Cierre y verificación del canal de aprobación (SE-446) en el modo elegido.
- **S3.** Prerregistro del caso y fixtures N1.
- **S4.** Implementación, solo con spec de destino aprobada y decisión humana (L4).

## Esfuerzo

S1–S3: S/M documental. S4: el coste orientativo de arriba. Sin tocar código hasta S4.

## Dependencias y relación

- Depende de SE-439 (F0/F1 sin construir) y de **SE-446** (canal de aprobación) para cualquier operación de agente.
- SE-447 y SE-452 constan aplazadas; no se activan.
- La copia de diseño privada nace en Labs; esta spec es su derivación pública neutra.

## Riesgos

- **Tratar el diseño aprobado como capacidad existente.** Mitigación: el inventario fija que nada de SE-439 está construido; AC-10.
- **Confundir catálogos y backends.** Mitigación: dominio de aplicaciones separado del catálogo de assets; no reutilizar `SandboxBackend` como si fuera un adaptador de aplicaciones.
- **Fuga por contenido de ventana.** Mitigación: datos antes que permisos (SE-436), clasificación de título, caché y portapapeles, veto N3+ a nube.
- **Autoaprobación del agente.** Mitigación: dependencia explícita de SE-446 y AC-7.
- **Coste de la base común frente a utilidad inmediata.** Mitigación: alternativa de exportación y decisión de la operadora antes de invertir.

## Soberanía y autoridad

Todo local; N3+ nunca sale y N2 a nube solo con confirmación y recibo (SE-439). La IA propone, la persona dispone: ningún agente lanza, lee ni actúa sobre una aplicación sin permiso explícito por operación, indicador visible y recibo, y PARA lo corta todo.
