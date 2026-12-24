---
id: SE-560
title: "SE-560 — Golden set de revisoras: hallazgos P0/P1 congelados como casos y un harness que mide cada cambio de modelo o de prompt"
status: APPROVED
priority: P1
developer_type: agent-single
created: 2026-12-08
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-362, SE-476, SE-477]
origin: "Adoptada por la operadora el 2026-12-08 a partir de la lectura del método de ingeniería de despliegue de agentes que Anthropic publicó el 2026-12-07 (conjunto de evaluación congelado, conjunto de control, evaluadores ponderados por el coste del error). Solo spec, sin implementar."
timeline:
  - from: "2026-12-08"
    learned: "2026-12-08"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-08"
  - from: "2026-12-09"
    learned: "2026-12-09"
    value: "APPROVED"
    source: "operadora, decisión por pregunta interactiva a la orquestadora, 2026-12-09"
---
# SE-560 — Golden set de revisoras

> **Estado: APPROVED (2026-12-09). Implementación en curso: S1 (formato, validador y conjunto inicial, ver «Evidencia por criterio»). S2 (harness `scripts/reviewer-golden.sh`, probado solo con revisoras dobles). S3 pendiente.** Convierte cada hallazgo grave ya confirmado de una revisora en un caso que se puede volver a ejecutar. Hoy cada ronda de revisión inventa sus casos; no hay forma de saber si cambiar el modelo o el prompt de una revisora la mejora o la degrada.

## Problema

Las revisoras (Codex y la revisora Claude) deciden qué PR se fusionan y cuáles vuelven a ronda. Se cambian de modelo y de prompt con cierta frecuencia (actualizaciones de modelo, ajuste de instrucciones, cambio de proveedor). Hoy:

1. **No hay un conjunto fijo contra el que medirlas.** Cada cambio se juzga por la impresión de las últimas PR. Una revisora puede dejar de ver una clase de fallo y nadie lo nota hasta que el fallo llega a main.
2. **Los hallazgos confirmados se pierden.** Un P0 o P1 que una revisora encontró (y que una persona o una prueba confirmó) vive en el hilo de una PR. No queda como caso reutilizable.
3. **Sin control, el conjunto se acaba usando para afinar.** Si los mismos casos sirven para ajustar el prompt y para medir el resultado, la medida deja de valer: la revisora aprende los casos, no la clase.
4. **Los dos errores no cuestan igual.** Una revisora que deja pasar un P0 (falso negativo) hace un daño que una falsa alarma (una ronda de más) no hace. Un porcentaje de acierto plano esconde esa diferencia.

## Lo que se propone (resumen)

Un conjunto versionado de casos congelados, con un subconjunto de control reservado, y una orden que ejecuta una revisora contra el conjunto y da recall por clase de fallo y tasa de falsas alarmas, ponderados por el coste del error. Se ejecuta antes de cambiar el modelo o el prompt de una revisora.

## Diseño propuesto

### D1. Qué es un caso

Un caso se crea cuando un hallazgo P0 o P1 de una revisora queda **confirmado** (por una persona, o por una prueba que reproduce el fallo). Cada caso lleva:

| Campo | Contenido |
|---|---|
| `id` | Identificador estable del caso, `GS-NNNN`. |
| `input` | El diff o la entrada exacta que vio la revisora, tal como la vio (congelada, no una referencia a una rama que se puede mover). |
| `expected` | Veredicto esperado: `HOLD` (hay que parar) o `PASS` (no hay defecto en lo que se pregunta). |
| `expected_severity` | `P0` o `P1` en los casos `HOLD`; vacío en `PASS`. |
| `reasoning` | Por qué el veredicto es ese. Se guarda el razonamiento, no solo la etiqueta. |
| `failure_class` | Clase de fallo, de una lista cerrada versionada (por ejemplo: evasión de un guard, falta de caso negativo, gate que no cierra en fallo, fuga de dato privado, condición de carrera). |
| `origin_pr` | PR de origen (número). |
| `date` | Fecha de confirmación, AAAA-MM-DD. |
| `reviewer_source` | Quién lo encontró: `codex` o `claude`. |
| `split` | `tuning` o `control` (ver D3). |

También hay **casos negativos**: entradas sanas (diffs que una revisora rechazó sin motivo, o que se aprobaron y siguen siendo correctos) con `expected: PASS`. Sin ellos, solo se puede medir recall y la revisora que bloquea todo saldría perfecta. La proporción de negativos se fija en la spec de implementación y se mantiene.

### D2. Formato y ubicación

- Un fichero JSONL por versión del conjunto, en el repo (ruta exacta a decidir en S1, bajo `tests/` o `docs/` según donde ya viva material de evaluación), con una línea por caso y un campo `schema_version`.
- Un manifiesto con la versión del conjunto, el recuento por clase y por `split`, y el hash de cada fichero. Un caso añadido o modificado cambia la versión; los resultados de una ejecución citan la versión.
- **Sin datos personales ni rutas privadas.** Antes de congelar un caso se pasa un saneado: nada de nombres de persona, correos, rutas de máquina ni contenido de niveles N3 o superiores. Si un caso no se puede sanear sin perder el fallo, se reescribe con una entrada sintética equivalente y se marca `synthetic: true` (los sintéticos son una excepción declarada, no la norma). Un control de confidencialidad en la CI recorre el fichero (AC-9).
- Los casos son de solo añadir. Corregir un caso (porque su verdad de referencia estaba mal) es una versión nueva con la razón anotada; nunca se edita en silencio.

### D3. Conjunto de control

- Una parte de los casos (por clase de fallo, no al azar global) queda marcada `control` y **no se usa para afinar prompts**: el que ajusta un prompt trabaja con los casos `tuning`, y el control solo se ejecuta para decidir si el cambio se acepta.
- El reparto se fija al crear cada caso (no se reasigna después para que un caso que molesta pase a `tuning`). Una clase con menos de un mínimo de casos (a fijar en S1) no tiene control todavía y el informe lo dice: no se declara mejora en esa clase.
- El harness no muestra el razonamiento esperado de los casos de control a la revisora que se mide.

### D4. Harness de una sola orden

`bash scripts/reviewer-golden.sh --reviewer {codex|claude} [--model M] [--prompt FICHERO] [--split {tuning|control|all}] [--runs N]`

- Ejecuta la revisora indicada contra cada caso del conjunto, N veces (por defecto varias, porque las revisoras no son deterministas), con el prompt y el modelo indicados.
- Salida legible y un JSON: recall **por clase de fallo** (casos `HOLD` detectados sobre los esperados), tasa de **falsas alarmas** (casos `PASS` marcados como `HOLD`), y la **puntuación ponderada** (D5). Incluye la versión del conjunto, el modelo, el hash del prompt y la fecha.
- Una ejecución que no puede completarse (cuota agotada, revisora no disponible, respuesta ilegible) **no cuenta como acierto ni como cero silencioso**: el caso queda `inconcluso` y el informe da el recuento (principio SE-557 y SE-558: lo que no se midió no se cuenta como cero).
- El harness no escribe fuera de su carpeta de resultados local y no toca ramas ni PR.

### D5. Ponderación por coste del error

- Un `HOLD` P0 no detectado pesa más que un P1 no detectado, y ambos pesan más que una falsa alarma. Los pesos son parámetros declarados en el manifiesto (valor inicial propuesto, a confirmar por la operadora: falso negativo P0 = 10, P1 = 5, falsa alarma = 1).
- El informe da **el recall por clase por separado** y la puntuación ponderada. Una media global nunca sustituye al recall por clase: una clase con recall bajo no se compensa con otra alta.
- Con pocos casos por clase, el informe da el recuento y el intervalo (criterio de SE-477), no un porcentaje sin contexto.

### D6. Cuándo se ejecuta

- **Antes** de cambiar el modelo o el prompt de una revisora: se ejecuta el conjunto con la configuración actual (línea base) y con la nueva, sobre el `split` de control, y el cambio solo se acepta si no empeora el recall de ninguna clase por encima de una tolerancia declarada y no sube la tasa de falsas alarmas por encima de otra.
- El resultado se adjunta a la PR que cambia la configuración de la revisora. La aceptación sigue siendo de una persona; el harness aporta la medida, no decide.
- Cuando se confirma un P0 o P1 nuevo, el caso entra en el conjunto en la misma PR que lo corrige o en una inmediata (S2), para que el conjunto crezca con la práctica.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Existe el formato JSONL con `schema_version`, el manifiesto con recuentos por clase y `split`, y un validador que rechaza un caso sin alguno de los campos de D1.
- **AC-2.** El conjunto inicial contiene al menos un caso por cada clase de la lista cerrada con hallazgos P0 o P1 ya confirmados, cada uno con su PR de origen, y casos negativos `PASS`.
- **AC-3.** Una sola orden (`reviewer-golden.sh`) ejecuta una revisora contra el conjunto y emite recall por clase, tasa de falsas alarmas y puntuación ponderada, con la versión del conjunto en el resultado.
- **AC-4.** Con una revisora de prueba que acierta todo, el recall es 100 % por clase y las falsas alarmas 0 %; con una que marca `HOLD` en todo, el recall es 100 % pero las falsas alarmas 100 %, y la puntuación lo refleja.
- **AC-5.** Con una revisora de prueba que no detecta una clase entera, el recall de esa clase es 0 % y la puntuación ponderada baja más que con un número igual de falsas alarmas.
- **AC-6.** Cada cambio de modelo o de prompt de una revisora lleva, en su PR, el resultado del harness sobre el control con línea base y con la configuración nueva.

Casos negativos:

- **AC-7.** Un caso sin `split`, o que cambia de `control` a `tuning` entre versiones, hace fallar la validación.
- **AC-8.** Los casos de `control` no aparecen en el prompt ni en los ejemplos de ninguna revisora (comprobación sobre los ficheros de prompt versionados).
- **AC-9.** Ningún fichero del conjunto contiene nombres de persona, correos, rutas de máquina ni contenido N3+ (control de confidencialidad sobre el conjunto y su manifiesto).
- **AC-10.** Una ejecución con la revisora no disponible deja los casos como `inconcluso` y el informe da el recuento; ninguna ejecución parcial se presenta como recall completo.
- **AC-11.** Una clase por debajo del mínimo de casos de control no declara mejora; el informe dice «sin control suficiente».
- **AC-12.** El harness no modifica el repo, las ramas ni las PR: tras una ejecución, `git status` está limpio y la única escritura es la carpeta de resultados local.

## Evidencia por criterio

Pruebas en `tests/bats/se560-reviewer-golden-validate.bats` (S1) y `tests/bats/se560-reviewer-golden-harness.bats` (S2); conjunto en `tests/golden/reviewer-golden/`; validador en `scripts/reviewer-golden-validate.py`; harness en `scripts/reviewer-golden.sh` y `reviewer-golden.py`. Las pruebas del harness miden con `bwrap` sustituido dentro del test; el límite real lo cubre el fichero de aislamiento.

| Criterio | Estado | Evidencia |
|---|---|---|
| AC-1 | cubierto | validador y pruebas `AC-1:*` |
| AC-2 | cubierto | versión 2: cinco casos `HOLD` P1 (uno por clase; PR #1288, #1432, #1566, #1783, #1786) y tres `PASS`; pruebas `AC-2:*` |
| AC-3 | cubierto con dobles | prueba `AC-3:*`; sin ejecutar contra revisoras reales |
| AC-4, AC-5 | cubierto | pruebas `AC-4:*`, `AC-5:*` |
| AC-6 | pendiente | S3; no hay ninguna línea base medida |
| AC-7, AC-9 | cubierto en el validador | los nombres de persona (AC-9) no se detectan de forma automática |
| AC-8 | pendiente | S3 |
| AC-10 | cubierto | pruebas `AC-10:*` (no disponible, ilegible, plazo vencido, fallo de un solo caso) |
| AC-11 | cubierto | pruebas `AC-11:*` del validador y del harness |
| AC-12 | cubierto | pruebas `AC-12:*` |

Decisiones de S2: un caso se marca por mayoría de sus `runs` y el empate va contra la revisora; una sola llamada sin medir deja el caso `inconcluso`; con algún inconcluso no hay puntuación, y la clase afectada no da recall; tres fallos seguidos cortan las llamadas. La puntuación es `100 × (1 − coste / coste máximo)`. El intervalo es de Wilson al 95 % sobre casos.

Límite de lectura (D3): cada revisora, `codex` y `claude`, corre dentro de `bwrap` con una lista blanca: sistema (`/usr` y ficheros de `/etc` para red y certificados), su ejecutable, su fichero de credenciales y un directorio de trabajo vacío; la entrada del caso llega por la entrada estándar. Ni el repo, ni el conjunto, ni el resto del directorio personal existen dentro. Antes de medir, una sonda intenta ver el conjunto y el repo desde dentro: si no hay `bwrap`, no puede aislar o la sonda los ve, no se ejecuta la revisora, no hay informe y la salida es 3. Pruebas `D3:*` y `fallo cerrado:*` en `tests/bats/se560-reviewer-golden-aislamiento.bats`. Límite de red (D3): la revisora corre sin red propia. Su única salida es un proxy CONNECT del harness (`scripts/lib/reviewer_egress.py`), que corre fuera y solo admite el puerto 443 de la API de esa revisora (y la `ANTHROPIC_BASE_URL` https declarada, para `claude`); un proxy del anfitrión se usa desde fuera y su credencial no cruza. La sonda comprueba además que desde dentro no se alcanza un puerto del anfitrión. Pruebas en `tests/bats/se560-reviewer-golden-red.bats`. El 2026-12-24 cada ejecutable real respondió a una petición trivial a través del proxy; no se ha medido ninguna revisora contra el conjunto.

Límites del harness: la credencial de la API entra en el aislamiento, porque la revisora la necesita, y el proxy filtra por nombre de destino sin inspeccionar el TLS; una revisora nueva o un cambio de dominios de su API exige ampliar la lista. `codex` va además sin búsqueda web, conectores ni plugins, y `claude` sin herramientas. Sin `bwrap` (por ejemplo en CI sin instalarlo) el harness no mide. El prompt por defecto es genérico: para medir una revisora concreta hay que pasar el suyo con `--prompt`. El consumo se da en llamadas y segundos, no en tokens.

Límites del conjunto inicial: ninguna clase alcanza `min_control_per_class` (2), así que ninguna permite declarar mejora todavía. No hay casos P0 ni `missed`. La proporción de negativos que exige la prueba (al menos un tercio) es provisional. Los pesos siguen sin confirmar (`confirmed_by_operator: false`).

## Esfuerzo

M. Formato, validador y conjunto inicial (S1); harness y ponderación (S2); enganche con el cambio de modelo o prompt y alta de casos nuevos (S3).

## Riesgos

- **Conjunto pequeño y por tanto ruidoso.** Con pocos casos por clase, un solo caso mueve el recall. Mitigación: el informe da recuentos e intervalos; no se declara mejora en una clase sin control suficiente (AC-11); se prefiere un conjunto pequeño y limpio a uno grande y dudoso.
- **Sobreajuste al conjunto.** Si se afina contra los casos de control, la medida se contamina. Mitigación: reparto fijado al crear el caso, control fuera de los prompts (AC-7, AC-8), y casos nuevos que renuevan el conjunto con la práctica.
- **Sesgo de selección.** Los casos salen de hallazgos que la revisora **sí encontró**. Un fallo que ninguna revisora vio no está en el conjunto, así que el recall medido sobreestima el real. Mitigación: se declara en el informe; los casos que se confirmen después (un P0 que se escapó y se vio en main) entran marcados `missed: true`, y son los más valiosos; se piden activamente tras cada incidente.
- **Etiqueta equivocada.** Una verdad de referencia errónea castiga a una revisora correcta. Mitigación: solo entran hallazgos confirmados por persona o por prueba; corregir un caso es una versión nueva con razón anotada.
- **Fuga de datos privados por los casos.** Un diff real puede arrastrar datos de la operadora. Mitigación: saneado previo, control en la CI (AC-9), casos sintéticos declarados cuando no se pueda sanear.
- **Coste de cuota.** Ejecutar varias revisoras N veces contra el conjunto consume cuota (Codex la quema en minutos). Mitigación: el harness corre solo antes de un cambio de configuración, con tope de ejecuciones y de paralelismo, y el informe da el consumo; no se ejecuta en cada PR.
- **Falsa seguridad.** Que el conjunto pase no prueba que la revisora sea buena fuera de él. Mitigación: es una red de regresión, no un certificado; el informe lo dice.
- **Ponderación arbitraria.** Los pesos mueven el ranking. Mitigación: pesos declarados en el manifiesto, confirmados por la operadora y estables entre versiones; el recall por clase se publica siempre sin ponderar.

## Fuera de alcance

- Cambiar el modelo o el prompt de ninguna revisora: la spec solo da la medida.
- Sustituir la revisión humana de las PR de tier 3 o 4 (SE-362): el harness no aprueba ni bloquea nada.
- Medir la deferencia o el acuerdo entre jueces (SE-476, SE-477): se reutilizan sus criterios de intervalo y de independencia, no se redefinen.
- Alimentar los casos con datos privados de proyectos de terceros.
- Un conjunto de datos para otras tareas distintas de la revisión (tribunales de verdad, jueces de recomendación): posible ampliación futura, no aquí.

## Dependencias y relación

- Reutiliza el criterio de intervalo y de comparación pareada de SE-477 y el trato del acuerdo de jueces de SE-476, sin depender de su implementación.
- Es la base medible que falta en la regla «agrupar antes de parchear»: cuando una clase de fallo se repite en varias rondas, su caso congelado permite comprobar que la corrección cierra la clase y no solo la variante última.
- Complementa a SE-561 (modo sombra para gates nuevos): SE-561 mide un gate en vivo con tráfico real; SE-560 mide una revisora contra casos congelados. No se solapan.
- No toca a una persona: no necesita escenas ni prototipo (SE-505).
