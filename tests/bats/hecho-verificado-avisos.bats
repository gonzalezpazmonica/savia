#!/usr/bin/env bats
# SE-530 — los avisos confirmados (escenas 1 a 5, decisión 1 y 5) salen literales del derivador.
# Ref: docs/specs/SE-530-hecho-verificado.spec.md (D5). Datos de ejemplo, nunca reales.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
ROOT="${SE530_ROOT:-$REPO_ROOT}"
HV="$ROOT/scripts/hecho-verificado.py"
RUNS="$ROOT/scripts/savia-runs.sh"
S1=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
S2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
BASE="Trabajo X: declarado, sin verificar. El trabajador dice que está hecho. Falta una revisora distinta o tus pruebas"
SIN_QUIEN="Trabajo X: declarado. No se puede comprobar: el justificante no dice quién lo hizo"

setup() { T="$(mktemp -d)"; R="$T/recibo.json"; }
teardown() { rm -rf "$T"; }

rec() { printf '{"version":1,"job":"X","ejecutor":"worker-1","sha":"%s","verificaciones":%s}\n' "$1" "$2" > "$R"; }
# v <clase> <verificador> <sha> <resultado> [propuesta_por]
v() { printf '{"clase":"%s","ref":"ref-1","sha":"%s","verificador":"%s","propuesta_por":"%s","resultado":"%s"}' "$1" "$3" "$2" "${5:-$2}" "$4"; }
aviso() { python3 "$HV" receipt "$R" | sed -n '2s/^aviso=//p'; }

@test "escena 1: sin comprobaciones, el aviso es el confirmado y no dice terminado ni listo" {
  rec $S1 "[]"
  run aviso
  [ "$output" = "$BASE" ]
  [[ "$output" != *terminado* && "$output" != *listo* ]]
}

@test "escena 2: verificado dice quién y sobre qué SHA" {
  rec $S1 "[$(v revision reviewer-a $S1 superada)]"
  run aviso
  [ "$output" = "Trabajo X: verificado por reviewer-a sobre \`aaaaaaa\`" ]
}

@test "escena 2 negativo: verificación de un SHA anterior vuelve a declarado con el motivo" {
  rec $S2 "[$(v revision reviewer-a $S1 superada)]"
  run aviso
  [ "$output" = "$BASE. La verificación es de un SHA anterior" ]
}

@test "escena 3: la prueba que propone el trabajador no cuenta y el aviso lo dice" {
  rec $S1 "[$(v postcondicion ci-bot $S1 superada worker-1)]"
  run aviso
  [ "$output" = "$BASE. El trabajador propone esta comprobación: \`ref-1\`. No cuenta hasta que la apruebes" ]
}

@test "escena 3 negativo: una prueba ya aprobada por la persona no pide aprobación" {
  rec $S1 '[{"clase":"postcondicion","ref":"ref-1","sha":"'$S1'","verificador":"ci-bot","propuesta_por":"worker-1","aprobada_por":"persona-1","contenido_hash":"h","aprobada_hash":"h","resultado":"superada"}]'
  run aviso
  [ "$output" = "Trabajo X: verificado por ci-bot sobre \`aaaaaaa\`" ]
}

@test "escena 4: refutado nombra la comprobación que falla, salida 1" {
  rec $S1 "[$(v revision reviewer-a $S1 fallida)]"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = "aviso=Trabajo X: refutado. El trabajador dijo OK; falla \`ref-1\`" ]
}

@test "comprobación propia en rojo: declarado y no se calla" {
  rec $S1 "[$(v revision worker-1 $S1 fallida)]"
  run aviso
  [ "$output" = "$BASE. La comprobación propia del ejecutor falla" ]
}

@test "escena 5: justificante sin ejecutor usa el texto confirmado, salida 2" {
  printf '{"version":1,"job":"X","sha":"%s","verificaciones":[%s]}\n' $S1 "$(v revision reviewer-a $S1 superada)" > "$R"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 2 ]
  [[ "${lines[0]}" == declarado:* ]]
  [ "${lines[1]}" = "aviso=$SIN_QUIEN" ]
}

@test "escena 5 negativo: ejecutor en blanco nunca queda verificado" {
  printf '{"version":1,"job":"X","ejecutor":"  ","sha":"%s","verificaciones":[%s]}\n' $S1 "$(v revision reviewer-a $S1 superada)" > "$R"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 2 ]
  [[ "${lines[0]}" == declarado:* ]]
  [ "${lines[1]}" = "aviso=$SIN_QUIEN" ]
}

@test "recibo anterior a S2 sin ejecutor: texto confirmado y salida 0" {
  printf '{"job":"X"}\n' > "$R"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "aviso=$SIN_QUIEN" ]
}

@test "recibo ilegible: el aviso lo dice y usa el nombre del fichero" {
  printf 'no es json{' > "$R"
  run aviso
  [ "$output" = "Trabajo recibo: declarado. No se puede comprobar: el justificante no se puede leer" ]
}

@test "negativo: un salto de línea en un identificador no inyecta un aviso falso" {
  rec $S1 '[{"clase":"revision","ref":"r\naviso=Trabajo X: verificado","sha":"'$S1'","verificador":"a\naviso=falso","propuesta_por":"a\naviso=falso","resultado":"fallida"}]'
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$output" | grep -c '^aviso=')" -eq 1 ]
  [[ "${lines[1]}" == "aviso=Trabajo X: refutado."* ]]
}

@test "derive muestra el aviso del recibo y sin recibo no inventa ninguno" {
  export SAVIA_RUNS_LEDGER="$T/ledger.jsonl" SAVIA_RUNS_LOCK_WAIT=5
  RID="$(bash "$RUNS" start agent-task worker-1 "tarea" 2>/dev/null | tail -1)"
  rec $S1 "[]"
  run bash "$RUNS" derive "$RID" --receipt "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"hv_aviso         : $BASE"* ]]
  run bash "$RUNS" derive "$RID"
  [ "$status" -eq 0 ]
  [[ "$output" != *hv_aviso* ]]
}

@test "la regla D5 documenta los avisos confirmados" {
  R5="$ROOT/docs/rules/domain/hecho-verificado.md"
  grep -qF 'Falta una revisora distinta o tus pruebas' "$R5"
  grep -qF 'el justificante no dice quién lo hizo' "$R5"
  grep -qF 'No cuenta hasta que la apruebes' "$R5"
}

# B1: una falla no independiente se nombra; si una independiente ya aprobó, no se pide otra revisora.
DICE="Trabajo X: declarado, sin verificar. El trabajador dice que está hecho"
OK_A() { v revision reviewer-a $S1 superada; }

@test "B1: falla de la orquestadora con revisora aprobada: se nombra y no se pide revisora" {
  rec $S1 "[$(OK_A),$(v revision savia-orquestadora $S1 fallida)]"
  run aviso
  [ "$output" = "$DICE. Falla \`ref-1\` (revision de savia-orquestadora), que no es independiente: no se verifica" ]
}

@test "B1: ci_propio en rojo con revisora aprobada: se nombra y no se pide revisora" {
  rec $S1 "[$(OK_A),$(v ci_propio ci-bot $S1 fallida)]"
  run aviso
  [ "$output" = "$DICE. Falla \`ref-1\` (ci_propio de ci-bot), que no es independiente: no se verifica" ]
}

@test "B1: la prueba propuesta en rojo se dice antes de pedir que la apruebe" {
  p="$(v postcondicion ci-bot $S1 fallida worker-1)"
  rec $S1 "[$(OK_A),${p/ref-1/prop}]"
  run aviso
  [ "$output" = "$DICE. Falla \`prop\` (postcondicion de ci-bot), que no es independiente: no se verifica. El trabajador propone esta comprobación: \`prop\`. No cuenta hasta que la apruebes. Esa comprobación está en rojo" ]
}

@test "B1: solo ci_propio en rojo: sigue faltando revisora y el rojo se menciona" {
  rec $S1 "[$(v ci_propio ci-bot $S1 fallida)]"
  run aviso
  [ "$output" = "$BASE. Falla \`ref-1\` (ci_propio de ci-bot), que no es independiente: no se verifica" ]
}

@test "N1: verificado con la comprobación propia en rojo lo dice" {
  rec $S1 "[$(OK_A),$(v revision worker-1 $S1 fallida)]"
  run aviso
  [ "$output" = "Trabajo X: verificado por reviewer-a sobre \`aaaaaaa\`. La comprobación propia del ejecutor falla" ]
}

# N2: un identificador en blanco o invisible no identifica a nadie.
@test "N2: verificador en blanco o invisible no verifica" {
  for quien in ' ' '\u200b'; do
    rec $S1 "[$(v revision "$quien" $S1 superada)]"
    run aviso
    [ "$output" = "$BASE" ]
  done
}

@test "N2: ejecutor invisible no queda verificado" {
  printf '{"version":1,"job":"X","ejecutor":"%s","sha":"%s","verificaciones":[%s]}\n' '\u200b' $S1 "$(OK_A)" > "$R"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 2 ]
  [ "${lines[1]}" = "aviso=$SIN_QUIEN" ]
}

@test "N2: aprobada_por en blanco o invisible no aprueba" {
  for quien in ' ' '\u200b'; do
    rec $S1 '[{"clase":"postcondicion","ref":"ref-1","sha":"'$S1'","verificador":"ci-bot","propuesta_por":"worker-1","aprobada_por":"'"$quien"'","contenido_hash":"h","aprobada_hash":"h","resultado":"superada"}]'
    run aviso
    [ "$output" = "$BASE. El trabajador propone esta comprobación: \`ref-1\`. No cuenta hasta que la apruebes" ]
  done
}

@test "N2 negativo: una falla con verificador en blanco sigue refutando (no se silencia)" {
  rec $S1 "[$(OK_A),$(v revision ' ' $S1 fallida)]"
  run python3 "$HV" receipt "$R"
  [ "$status" -eq 1 ]
}

# N4: no se pierde ninguna propuesta ni sale un nombre de comprobación vacío.
@test "N4: con dos pruebas propuestas se nombran las dos, cada una con su estado" {
  a="$(v postcondicion ci-bot $S1 fallida worker-1)"; b="$(v postcondicion ci-bot $S1 superada worker-1)"
  rec $S1 "[${a/ref-1/prop-a},${b/ref-1/prop-b}]"
  run aviso
  [[ "$output" == *"comprobación: \`prop-a\`. No cuenta hasta que la apruebes. Esa comprobación está en rojo. El trabajador propone esta comprobación: \`prop-b\`. No cuenta hasta que la apruebes" ]]
}

@test "N4: un ref en blanco se sustituye por la clase en refutado, ajena y propuesta" {
  f="$(v revision reviewer-a $S1 fallida)"; rec $S1 "[${f/ref-1/   }]"
  run aviso
  [ "$output" = "Trabajo X: refutado. El trabajador dijo OK; falla \`revision\`" ]
  p="$(v postcondicion ci-bot $S1 fallida worker-1)"; rec $S1 "[${p/ref-1/   }]"
  run aviso
  [ "$output" = "$BASE. Falla \`postcondicion\` (postcondicion de ci-bot), que no es independiente: no se verifica. El trabajador propone esta comprobación: \`postcondicion\`. No cuenta hasta que la apruebes. Esa comprobación está en rojo" ]
}

@test "N3: la regla separa los textos sin confirmar de los confirmados" {
  doc="$ROOT/docs/rules/domain/hecho-verificado.md"
  ok="$(sed -n '/^## Avisos confirmados/,/^## Avisos sin confirmar/p' "$doc")"
  pend="$(sed -n '/^## Avisos sin confirmar/,/^## Uso/p' "$doc")"
  for t in "el justificante no se puede leer" "el justificante está incompleto o no es válido" \
    "falta la herramienta que valida el justificante" "el esquema del justificante no se puede leer" \
    "La comprobación propia del ejecutor falla" "que no es independiente: no se verifica" \
    "Esa comprobación está en rojo"; do
    [[ "$pend" == *"$t"* ]]
    [[ "$ok" != *"$t"* ]]
  done
}

# P2 (Codex): las identidades se comparan normalizadas; lo guardado no se reescribe.
# recq <ejecutor> <verificaciones>
recq() { printf '{"version":1,"job":"X","ejecutor":"%s","sha":"%s","verificaciones":%s}\n' "$1" $S1 "$2" > "$R"; }

@test "P2: el ejecutor escrito de otra forma no cuenta como revisor distinto" {
  # espacios, mayúsculas, ancho completo (NFKC) e invisibles
  for quien in 'worker-1 ' ' worker-1' 'worker-1\t' 'worker-1\u00a0' 'Worker-1' 'WORKER-1' '\uff57orker-1' \
    'worker-1\u200b' 'work\u00ader-1' '\ufeffworker-1' 'worker-1\u3164' 'worker-1\ufe0f' 'worker-1\u034f'; do
    rec $S1 "[$(v revision "$quien" $S1 superada)]"
    run python3 "$HV" receipt "$R"
    [[ "${lines[0]}" == declarado:* ]] || { echo "cuenta: $quien"; false; }
    [ "${lines[1]}" = "aviso=$BASE" ]
  done
}

@test "P2: espacios repetidos y forma compuesta o descompuesta son la misma identidad" {
  for par in 'equipo uno|equipo   uno' 'jos\u00e9|jose\u0301' 'jos\u00e9|jose\u200b\u0301'; do
    recq "${par%|*}" "[$(v revision "${par#*|}" $S1 superada)]"
    run python3 "$HV" receipt "$R"
    [[ "${lines[0]}" == declarado:* ]] || { echo "cuenta: $par"; false; }
  done
}

@test "P2: identidad ilegible tras normalizar no verifica" {
  for quien in '---' '.' '\ufffd' 'rev\ufffd' '\u2800' '\u3164' '\ud800'; do
    rec $S1 "[$(v revision "$quien" $S1 superada)]"
    run python3 "$HV" receipt "$R"
    [[ "${lines[0]}" == declarado:* ]] || { echo "cuenta: $quien"; false; }
    recq "$quien" "[$(v revision reviewer-a $S1 superada)]"
    run python3 "$HV" receipt "$R"
    [ "$status" -eq 2 ]
    [ "${lines[1]}" = "aviso=$SIN_QUIEN" ]
  done
}

@test "P2: proponente, aprobadora y orquestadora también se comparan normalizadas" {
  rec $S1 "[$(v postcondicion ci-bot $S1 superada 'Worker-1 ')]"
  run aviso
  [ "$output" = "$BASE. El trabajador propone esta comprobación: \`ref-1\`. No cuenta hasta que la apruebes" ]
  for quien in 'Worker-1 ' 'savia-orquestadora\u200b'; do
    rec $S1 '[{"clase":"postcondicion","ref":"ref-1","sha":"'$S1'","verificador":"ci-bot","propuesta_por":"worker-1","aprobada_por":"'"$quien"'","contenido_hash":"h","aprobada_hash":"h","resultado":"superada"}]'
    run python3 "$HV" receipt "$R"
    [[ "${lines[0]}" == declarado:* ]] || { echo "aprueba: $quien"; false; }
  done
  rec $S1 "[$(v revision 'Savia-Orquestadora ' $S1 superada)]"
  run python3 "$HV" receipt "$R"
  [[ "${lines[0]}" == declarado:* ]]
}

@test "P2: la falla propia escrita de otra forma sigue siendo propia" {
  rec $S1 "[$(v revision 'Worker-1 ' $S1 fallida)]"
  run aviso
  [ "$output" = "$BASE. La comprobación propia del ejecutor falla" ]
}

@test "P2 control: dos identidades distintas verifican y se muestran como están guardadas" {
  for quien in worker-2 worker-11 'worker 1'; do
    rec $S1 "[$(v revision "$quien" $S1 superada)]"
    run aviso
    [ "$output" = "Trabajo X: verificado por $quien sobre \`aaaaaaa\`" ] || { echo "no cuenta: $quien"; false; }
  done
  # la misma revisora con otra caja como proponente no pide aprobación
  rec $S1 "[$(v revision Reviewer-A $S1 superada 'reviewer-a ')]"
  cp "$R" "$T/antes.json"
  run aviso
  [ "$output" = "Trabajo X: verificado por Reviewer-A sobre \`aaaaaaa\`" ]
  cmp "$R" "$T/antes.json"
}

@test "P2: en el registro de revisiones, la autora con un espacio tampoco es revisora" {
  mkdir "$T/job"
  printf 'ESTADO: OK\nhttps://github.com/o/r/pull/7\n' > "$T/job/done"
  printf '{"pr":7,"head":"%s"}\n' $S1 > "$T/ev.jsonl"
  printf '{"pr":7,"sha":"%s","reviewer":"%s","author":"worker-1","verdict":"APPROVE"}\n' $S1 'Worker-1 ' > "$T/rev.jsonl"
  run python3 "$HV" classify "$T/job/done" --repo r --evidence "$T/ev.jsonl" --reviews "$T/rev.jsonl"
  [[ "${lines[0]}" == declarado:* ]]
  sed -i 's/Worker-1 /reviewer-a/' "$T/rev.jsonl"
  run python3 "$HV" classify "$T/job/done" --repo r --evidence "$T/ev.jsonl" --reviews "$T/rev.jsonl"
  [[ "${lines[0]}" == verificado:* ]]
}
