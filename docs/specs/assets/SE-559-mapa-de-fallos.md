---
human_surface: false
---
# SE-559 P2 — Matriz de fallos contra pruebas existentes

Fecha: 2026-12-09. Alcance: `projects/pulse/tests/` (Pulse, SE-518), `tests/test-se498-*.bats`,
`tests/test-savia-control-*.bats` y `tests/test-se496-authority-kernel.bats` (kernel y plano de control), más los
criterios de aceptación de SE-498 y SE-518. La matriz externa no está en el repo; los cinco grupos son los que
agrupan sus diez casos nombrados en la spec. Las filas «existe» citan fichero y test; el hueco se ha reproducido a
mano antes de declararlo. Los ficheros `test-savia-control-*.bats` se citan por nombre de fichero y tema, sin
comprobar test a test: el revisor debe muestrearlos (riesgo «falsa cobertura» de la spec).

Leyenda: **existe** (con fichero o criterio), **no existe** (hueco), **no aplica** (con motivo).

## Grupo 1 — Caída y confirmación, disco lleno

| Caso | Estado | Evidencia |
|---|---|---|
| Caída antes de confirmar | existe | `test_pulse.py`: `test_senal_antes_de_lanzar_deja_fin_y_no_lanza`, `test_sin_inicio_registrado_no_se_lanza_la_orden`; `test-se498-f1-overnight-adapter.bats` («revoke mata la tarea en curso», «halt REVOKED no mata un PID ajeno») |
| Caída después de confirmar | existe | `test_pulse.py`: `test_fin_anotado_sin_peticion_se_repara_al_reintentar`, `test_peticiones_ilegible_no_deja_fin_huerfano_y_el_reintento_completa`, `test_run_sin_poder_anotar_el_fin_da_la_orden_de_reparacion`; `test-savia-control-reconcile.bats` |
| Disco lleno | existe (desde 2026-12-23) | `test_nocturna_aud3.py`, clase `H3EscrituraParcial`: `test_escritura_corta_se_completa`, `test_cola_incompleta_status_no_dice_bien_y_el_reintento_se_lee`. Ver H1 |

## Grupo 2 — Identidad, contenido y mensaje venenoso

| Caso | Estado | Evidencia |
|---|---|---|
| Mismo identificador, contenido distinto | existe | `test_pulse.py`: `test_primer_resultado_manda`, `test_reintento_exige_fin_previo_e_intento_mayor`, `test_beat_tras_fin_y_fin_sin_inicio_se_rechazan`; kernel: D09 y D09b (descriptor cambiado tras firmar → `CAPABILITY_MISMATCH`), `T-action` (`ACTION_MISMATCH`) |
| Mensaje venenoso | existe | `test_pulse.py`: `test_lineas_ilegibles_se_cuentan_no_se_ocultan`, `test_json_muy_anidado_es_fallida`, `test_inbox_no_pasa_secuencias_de_control_a_la_terminal`, `test_cli_deliver_sanea_el_texto_y_no_usa_shell`; `test-se498-ac10-overnight-description-injection.bats` (comillas, `$(…)`, saltos de línea, `\r`) |

## Grupo 3 — Tiempo

| Caso | Estado | Evidencia |
|---|---|---|
| Reloj desviado | existe | `test_pulse.py`: `test_fechas_imposibles_son_fallida_y_no_revientan`, `test_evento_con_fecha_imposible_se_rechaza_y_se_cuenta`, `test_presencia_escribible_por_otros_o_corrupta_o_futura_cuenta_como_vencida`; `test_nocturna.py`: `test_ejecucion_con_fecha_futura_no_es_verde`, límites 25 h 59 / 26 h 01 |
| Concesión caducada | existe | `test-se496-authority-kernel.bats`: D05 (caducada, límite `now == expires_at`, antes de `not_before`); `test_pulse.py`: `test_peticion_caducada_no_se_avisa`, `test_peticion_caducada_sale_de_la_instantanea` |

## Grupo 4 — Autoridad y parada

| Caso | Estado | Evidencia |
|---|---|---|
| Revocación concurrente con ejecución | existe (limitado) | `test-se496-authority-kernel.bats`: D04 y AC-5 (revocar entre `evaluate` y `recheck` deja el marcador sin crear), AC-5b (carrera de dos `recheck`, un solo ALLOW); `test-se498-f1-overnight-adapter.bats`: «pause con REVOKED en el motivo entre el check y el PID no mata la tarea». Limitado a lo implementado mientras el rediseño R7 de SE-498 siga aparcado |
| Retroceso a un componente retirado | existe | `test-savia-control-epoch.bats` (época monótona, AC-8 de SE-498); `test_pulse.py`: `test_formato_desconocido_falla_cerrado`, `test_version_mayor_distinta_rechazada_y_campos_nuevos_ignorados`; kernel D09 (versión distinta) |

## Grupo 5 — Dependencias ausentes

| Caso | Estado | Evidencia |
|---|---|---|
| Sin modelo | no aplica | Pulse no tiene modelo en el camino crítico (SE-518, sondeo determinista). Que Soul falte sí está cubierto: `test_sin_soul_pulse_funciona`, `test_sin_soul_avisa_una_vez_marcado_y_no_repite` (AC-18) |
| Sin red | existe | `test_pulse.py`: `test_el_codigo_no_tiene_red_ni_listener` (AC-16); `test_nocturna.py`: `test_sin_gh_en_el_path_hay_peticion_y_sale_con_0`; kernel D13 (sin la herramienta del forge, `origin/main`, `ssh-keygen` o `git` → `UNKNOWN_STATE`, nunca 0) |

## Huecos con riesgo real

### H1 — Escritura corta en el ledger de Pulse (disco lleno)

`append_jsonl` (`projects/pulse/pulse/store.py`) llama a `os.write` y no comprueba el número de bytes escritos. Con
el disco casi lleno, `write(2)` puede escribir menos bytes de los pedidos sin error. Reproducido a mano con un
`os.write` que escribe 5 bytes de la primera línea:

1. `job_beat` vuelve sin error (el lanzador cree que el latido está registrado) y deja un fragmento sin salto de
   línea al final del fichero.
2. El siguiente `job_beat` añade su línea completa pegada al fragmento. Resultado: una línea ilegible
   («línea 2: no es JSON válido») y **se pierde también el evento válido siguiente**.
3. Un `ENOSPC` explícito (`OSError`) sí se propaga bien; el fallo es solo la escritura corta, silenciosa.

Severidad: P2 en Pulse (pierde eventos de ledger; `read_ledger` lo declara; no hay efecto de autoridad). Afecta a
SE-518, no a SE-498. Test propuesto (no añadido): con `os.write` parcial en el primer intento, `job_beat` debe
fallar o completar la línea, y el siguiente `job_beat` debe quedar legible. Falla hoy; pasa con un bucle de
escritura completa o un truncado al estado previo.

**Decisión de slice:** la spec prohíbe código de producción en S0. Un test rojo sin su arreglo dejaría rojo el CI de
`main`, así que test y arreglo van juntos en un slice propio con revisión humana del PR concreto. Este mapa no los
añade.

### H1, estado a 2026-12-23: cerrado

El texto anterior describe el código del 2026-12-09. El arreglo entró en `main` con la auditoría externa de Pulse
(commit `09a24bf50`, PR #1836), no con un slice de SE-559:

- `projects/pulse/pulse/store.py`: `_escribir_todo` continúa las escrituras cortas y falla si no hay progreso;
  `append_jsonl` cierra con un salto una cola rota antes de añadir. `job_beat` escribe por `append_jsonl`.
- Pruebas: `H3EscrituraParcial` (4 casos, por la vía de `pulse nocturna`, que comparte `append_jsonl`). Comprobado
  contra el árbol anterior al arreglo (`09a24bf50~1`): los 4 fallan; con el actual, pasan. No hay un caso propio
  para `job_beat`: un test que ya pasa no se añade (AC-6).
- `test_nocturna_aud3.py` no lo ejecutaba ningún bats. Ahora lo ejecuta el `@test` de la batería nocturna de
  `tests/bats/se518-s1-pulse.bats`, sin test nuevo.

## Cuenta de tests nuevos

Este mapa no añadió tests (AC-6). El presupuesto de 3 lo consume P1 (`tests/bats/se559-latencia-pulse.bats`). No queda
ningún candidato: los casos de la matriz tienen prueba o no aplican.
