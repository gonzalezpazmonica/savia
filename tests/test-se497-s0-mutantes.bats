#!/usr/bin/env bats
# SE-497 S0 — tests de la auditoría de mutación de la PR #1667 (firma humana de lecciones).
# Cada test nombra el mutante que mata; la tabla está en docs/evidence/mutacion/20261129-pr1667.md.
# Ref: docs/specs/SE-497-code-linked-knowledge-drift-and-learning-without-self-authority.spec.md (S0-1..S0-7)
# Todo ocurre en $BATS_TEST_TMPDIR: nunca toca output/ ni docs/learning-proposals/.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="scripts/learning-lifecycle.sh"
  LC="$REPO_ROOT/$SCRIPT"
  T="$BATS_TEST_TMPDIR"
  F="$T/LP-M.md"; LED="$T/led/lifecycle.jsonl"
  SHA="sha:0123456789abcdef0123456789abcdef01234567"
  mk canary
}

mk() {  # mk <estado> [trailer]
  {
    printf -- '---\nid: LP-M\nlifecycle: %s\nprovenance: INFERRED\ncreated_utc: 2026-11-01T00:00:00Z\n' "$1"
    [[ -n "${2:-}" ]] && printf 'human_trailer: %s\n' "$2"
    printf -- '---\nCuerpo de la leccion.\n'
  } > "$F"
}
h() { sha256sum "$1" | cut -d' ' -f1; }
rows() { if [[ -f "$LED" ]]; then wc -l < "$LED"; else echo 0; fi; }
last() { python3 -c 'import json,sys; print(json.loads(open(sys.argv[1]).read().splitlines()[-1]).get(sys.argv[2], ""), end="")' "$LED" "$1"; }
act() { run bash "$LC" --file "$F" --to active --actor operadora --ledger "$LED" --metric-before 0.5 --metric-after 0.7 "$@"; }
rejected_intact() {  # rejected_intact <trailer>: salida 4 y lección byte a byte igual
  local before; before=$(h "$F")
  act --human-trailer "$1"
  [ "$status" -eq 4 ] || { echo "aceptado (status=$status): [${1:0:80}]"; return 1; }
  [ "$before" = "$(h "$F")" ] || { echo "lección modificada"; return 1; }
}

# ── trailer_ok: anclas y clase de caracteres ──
@test "M02/M04: trailer con barra / se rechaza y la lección no cambia" {
  rejected_intact 'se488:a/b'
}
@test "M04: trailer con ampersand & se rechaza y la lección no cambia" {
  rejected_intact 'se488:a&b'
}
@test "M21: trailer valido seguido de salto de linea y un campo se rechaza sin inyectar cabecera" {
  rejected_intact "$SHA"$'\nfoo: bar'
  ! grep -q '^foo: bar' "$F"
}
@test "M21: trailer con la orden e de GNU sed no ejecuta nada y se rechaza" {
  rejected_intact "$SHA"$'\ne touch '"$T/CENTINELA"
  [ ! -e "$T/CENTINELA" ]
  rejected_intact 'se488:x'$'\ne touch '"$T/CENTINELA"
  [ ! -e "$T/CENTINELA" ]
}
@test "M01: prefijo ajeno antes de un trailer valido se rechaza" {
  rejected_intact "x$SHA"
  rejected_intact "firma se488:abc"
}

# ── Vacío y longitud ──
@test "M20: trailer vacio (empty) sale con 4, no toca la leccion y registra refused-no-human" {
  rejected_intact ""
  [ "$(rows)" -eq 1 ]
  [ "$(last status)" = "refused-no-human" ]
}
@test "M05: se488 sin identificador se rechaza" {
  rejected_intact "se488:"
}
@test "M06: se488 de 10 000 caracteres (large, sobre el boundary de 64) se rechaza" {
  long=$(head -c 10000 /dev/zero | tr '\0' 'a')
  [ "${#long}" -eq 10000 ]
  rejected_intact "se488:$long"
}
@test "M03: sha de 10 000 hex (large) se rechaza" {
  long=$(head -c 10000 /dev/zero | tr '\0' 'a')
  rejected_intact "sha:$long"
}

# ── Locale: la clase [A-Za-z] no puede depender del idioma de quien llama ──
@test "M08: con un locale UTF-8 de idioma, letras no ASCII no pasan por [A-Za-z]" {
  loc=$(locale -a 2>/dev/null | grep -iE '^(es_ES|en_US|de_DE|fr_FR)\.utf-?8$' | head -1)
  [[ -n "$loc" ]] || skip "sin locale UTF-8 de idioma instalado: el mutante M08 no es observable aquí"
  for t in 'se488:recibó' 'se488:ÁBC' $'se488:ｅ'; do
    before=$(h "$F")
    LC_ALL="$loc" run bash "$LC" --file "$F" --to active --ledger "$LED" \
      --human-trailer "$t" --metric-before 0.5 --metric-after 0.7
    [ "$status" -eq 4 ] || { echo "aceptado con $loc: [$t]"; false; }
    [ "$before" = "$(h "$F")" ]
  done
}

# ── record: registro de los rechazos ──
@test "M19: un trailer con formato invalido deja una fila refused-invalid-trailer" {
  rejected_intact 'firma-libre'
  [ "$(rows)" -eq 1 ]
  [ "$(last status)" = "refused-invalid-trailer" ]
  [ "$(last to)" = "active" ]
}

# ── Idempotencia y apply_state ──
@test "M15: doble registro identico: la segunda activacion no añade fila ni cambia el fichero" {
  act --human-trailer "$SHA"
  [ "$status" -eq 0 ]
  [ "$(rows)" -eq 1 ]
  before=$(h "$F")
  act --human-trailer "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SIN CAMBIO"* ]]
  [ "$(rows)" -eq 1 ]
  [ "$before" = "$(h "$F")" ]
}
@test "M13/M14: reactivar con un trailer que es prefijo del anterior lo sustituye y registra" {
  mk active "se488:recibo-largo"
  act --human-trailer "se488:recibo"
  [ "$status" -eq 0 ]
  [[ "$output" != *"SIN CAMBIO"* ]]
  [ "$(grep -c '^human_trailer:' "$F")" -eq 1 ]
  grep -qx 'human_trailer: se488:recibo' "$F"
  [ "$(rows)" -eq 1 ]
  [ "$(last from)" = "active" ]
}

# ── Métricas (cierre provisional del fail-open) ──
@test "M16: canary a active con una sola metrica numerica sale con 5 y sigue en canary" {
  before=$(h "$F")
  run bash "$LC" --file "$F" --to active --ledger "$LED" --human-trailer "$SHA" --metric-before 0.5 --metric-after x
  [ "$status" -eq 5 ]
  [ "$before" = "$(h "$F")" ]
  [ "$(last status)" = "refused-no-metrics" ]
}
@test "M17/M18: metricas con basura delante o detras salen con 5" {
  for pair in "0.5abc 0.7" "0.5 0.7abc" "abc0.5 0.7" "0.5 x0.7"; do
    set -- $pair
    before=$(h "$F")
    run bash "$LC" --file "$F" --to active --ledger "$LED" --human-trailer "$SHA" --metric-before "$1" --metric-after "$2"
    [ "$status" -eq 5 ] || { echo "aceptadas: [$pair] status=$status"; false; }
    [ "$before" = "$(h "$F")" ]
  done
}

# ── S0-7: ningún sed lleva una variable dentro de su expresión ──
# sed_vars <fichero>: lista las líneas que invocan sed con una variable de shell en su expresión.
sed_vars() {
  python3 - "$1" <<'PY'
import re, sys
VAR = re.compile(r"[A-Za-z0-9_{(@*#?!-]")

def segments(code):
    """Órdenes simples de una línea lógica: [[(palabra, lleva_$_expandible)]]."""
    segs, words, w, var, q, i = [], [], "", False, None, 0
    def cut():
        nonlocal w, var
        if w: words.append((w, var))
        w, var = "", False
    while i < len(code):
        c = code[i]
        if q == "'":
            if c == "'": q = None
            else: w += c
        elif c == "\\" and q != "'":
            w += code[i:i + 2]; i += 1
        elif c == "$" and i + 1 < len(code) and code[i + 1] == "'" and q is None:
            q = "'"; i += 1                       # $'...': comillas ANSI, no variable
        elif c == "$" and i + 1 < len(code) and VAR.match(code[i + 1]):
            var = True; w += c
        elif q == '"':
            if c == '"': q = None
            else: w += c
        elif c in "'\"":
            q = c
        elif c == "#" and not w:
            break                                 # comentario
        elif c in " \t\n":
            cut()
        elif c in "|;&()`":
            cut()
            if words: segs.append(words)
            words = []
        else:
            w += c
        i += 1
    cut()
    if words: segs.append(words)
    return segs

def expr_has_var(words):
    k = 0
    while k < len(words) and (re.match(r"^[A-Za-z_]\w*=", words[k][0]) or words[k][0] in ("command", "!", "then", "do", "else", "if", "while", "until", "time")):
        k += 1
    if k >= len(words) or not re.search(r"(^|/)sed$", words[k][0]):
        return False
    args, exprs, with_e, j = words[k + 1:], [], False, 0
    while j < len(args):
        a, v = args[j]
        if a in ("-e", "--expression") and j + 1 < len(args):
            exprs.append(args[j + 1]); with_e = True; j += 2; continue
        if a.startswith("--expression="):
            exprs.append(args[j]); with_e = True
        elif a in ("-f", "--file", "-l", "--line-length") and j + 1 < len(args):
            j += 1                                # opción con argumento propio
        j += 1
    if not with_e:
        rest = [x for x in args if not x[0].startswith("-")]
        exprs = rest[:1]
    return any(v for _, v in exprs)

bad = []
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
n = 0
while n < len(lines):
    start, code = n + 1, lines[n]
    while code.endswith("\\") and n + 1 < len(lines):  # une las órdenes partidas con barra
        n += 1; code = code[:-1] + " " + lines[n]
    n += 1
    if code.lstrip().startswith("#"):
        continue
    if any(expr_has_var(s) for s in segments(code)):
        bad.append("%d: %s" % (start, code.strip()))
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
}
@test "M09: ninguna expresion sed del guion contiene una variable de shell" {
  run sed_vars "$LC"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}
@test "M09: el detector caza comillas concatenadas, variable sin comillas y ordenes partidas con barra" {
  fx="$T/fx.sh"
  cat > "$fx" <<'EOF'
sed 's/x/'"$v"'/' f
sed -e 's/'$v'/y/' f
sed -i \
  "s/a/$v/" f
sed 's/a/b/' f
echo "$v" | sed 's/a/b/'
sed 's/\$/x/' f
EOF
  run sed_vars "$fx"
  [ "$status" -eq 1 ]
  [[ "$output" == *"1: "* ]] || { echo "no caza la concatenacion: $output"; false; }
  [[ "$output" == *"2: "* ]] || { echo "no caza la variable sin comillas: $output"; false; }
  [[ "$output" == *"3: "* ]] || { echo "no caza la orden partida: $output"; false; }
  [[ "$output" != *"5: "* ]] || { echo "falso positivo en sed literal: $output"; false; }
  [[ "$output" != *"6: "* ]] || { echo "falso positivo, la variable va a echo y no a sed: $output"; false; }
  [[ "$output" != *"7: "* ]] || { echo "falso positivo, \$ entre comillas simples: $output"; false; }
}

# ── Modo estricto y usage ──
@test "safety: el guion objetivo mantiene set -uo pipefail" {
  grep -q '^set -uo pipefail$' "$REPO_ROOT/$SCRIPT"
}
@test "usage: sin --to (no arg) sale con 2, no toca la leccion ni crea registro" {
  before=$(h "$F")
  run bash "$LC" --file "$F" --ledger "$LED" --human-trailer "$SHA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage:"* ]]
  [ "$before" = "$(h "$F")" ]
  [ ! -e "$LED" ]
}

# ── El informe de evidencia vive en un repo público: sin rutas locales ni carriles internos ──
@test "informe: la evidencia no expone rutas absolutas locales ni el carril operativo" {
  rep="$REPO_ROOT/docs/evidence/mutacion/20261129-pr1667.md"
  [ -f "$rep" ]
  run grep -nE '/home/|/Users/|/tmp/|quema' "$rep"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

# ── Reproducibilidad: el aplicador de mutantes casa con el guion y con la tabla del informe ──
@test "apendice: cada mutante M01..M21 se aplica exactamente una vez sobre el guion actual" {
  MUT="$REPO_ROOT/tests/mutacion/pr1667-mutantes.py"
  [ -f "$MUT" ]
  run python3 "$MUT" --check "$LC"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # mismos ids que la tabla del informe (sin el control M00)
  ids_tabla=$(grep -oE '^\| M[0-9]{2} ' "$REPO_ROOT/docs/evidence/mutacion/20261129-pr1667.md" | tr -d '| ' | grep -v '^M00$' | sort | tr '\n' ' ')
  ids_mut=$(python3 "$MUT" --list | sort | tr '\n' ' ')
  [ -n "$ids_tabla" ]
  [ "$ids_tabla" = "$ids_mut" ]
}
@test "apendice: el mutante aplicado difiere del original y el original queda intacto" {
  MUT="$REPO_ROOT/tests/mutacion/pr1667-mutantes.py"
  before=$(h "$LC")
  run python3 "$MUT" --apply M13 "$LC" "$T/mutado.sh"
  [ "$status" -eq 0 ]
  [ "$before" = "$(h "$LC")" ]
  [ "$(h "$T/mutado.sh")" != "$before" ]
  grep -qF '[[ "$v" == "$want"* ]] && return 0' "$T/mutado.sh"
  run python3 "$MUT" --apply M99 "$LC" "$T/otro.sh"
  [ "$status" -ne 0 ]
  [ ! -e "$T/otro.sh" ]
}
