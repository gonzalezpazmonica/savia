#!/usr/bin/env bats
# SE-562 — coherencia de la spec del relevo generalizado (hallazgos de la revisión independiente, ronda 1):
# frontmatter frente a texto (puerta de comprensión), AC de compatibilidad de estado que sostiene la
# migración y la reversión, cifras medidas, claves documentadas, mecanismo único de ejecución en seco,
# ejecutor por proceso con su AC y redacción neutra (sin estado operativo de una instalación).
# Aviso: son comprobaciones de texto; fijan que la spec no se desdiga a sí misma, no que las cifras del
# árbol local sigan siendo ciertas. Cada comprobación se ejecuta también sobre una copia mutada y debe fallar.

set -o pipefail

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SPEC="$REPO_ROOT/docs/propuestas/SE-562-relevo-de-orquestacion-generalizado.md"

priv_re() {  # lo que prohíbe AC-47: rutas de usuario, nombre de persona, correos, credenciales (armado por trozos)
  printf '%s' "m[oó]""nica|mac""book|accen""ture|[A-Za-z0-9._-]+@[A-Za-z0-9-]+\\.[a-z]{2,}" \
    "|/ho""me/[a-z]|gh""p_[A-Za-z0-9]{20,}|s""k-[A-Za-z0-9]{20,}"
}

ausente() {  # ausente <args de grep>: 0 si grep no encuentra (1); un error de grep (>=2) falla, nunca equivale a «ausente»
  grep "$@" >/dev/null; case $? in 0) return 1;; 1) return 0;; *) echo "grep falló: $*"; return 1;; esac
}

check() {  # check <fichero>: 0 si la spec es coherente consigo misma
  local f="$1"
  [ -s "$f" ] || { echo "spec vacía o inexistente"; return 1; }
  grep -q '^status: PROPOSED$' "$f" || { echo "status != PROPOSED"; return 1; }
  # P1-1: human_surface true exige escenas y prototipo, y el texto no puede negarlo.
  if grep -q '^human_surface: true$' "$f"; then
    grep -q '^## Lo que he entendido$' "$f" || { echo "falta Lo que he entendido"; return 1; }
    grep -q '^## Slice S0 — Prototipo navegable$' "$f" || { echo "falta prototipo S0"; return 1; }
    ausente -q 'No toca a una persona como destinataria' "$f" || { echo "texto contradice human_surface"; return 1; }
    ausente -q 'respuesta: «' "$f" || { echo "confirmación inventada"; return 1; }
  else
    grep -q '^human_surface: false$' "$f" || { echo "human_surface ausente"; return 1; }
    grep -q '^human_surface_exempt: .' "$f" || { echo "falta human_surface_exempt"; return 1; }
  fi
  # P1-2: AC de compatibilidad de estado existe en S2 y lo citan la migración y la reversión.
  sed -n '/^### S2 — /,/^### S3 — /p' "$f" | grep -qE '^- \*\*AC-51\.\*\*.*byte' || { echo "falta AC-51 en S2"; return 1; }
  ausente -q 'AC de compatibilidad en S2' "$f" || { echo "cita a AC inexistente (migración)"; return 1; }
  [ "$(grep -c 'AC-51' "$f")" -ge 3 ] || { echo "AC-51 no citado por migración y reversión"; return 1; }
  grep -q 'relevo-s2-compat.bats' "$f" || { echo "falta el test de AC-51"; return 1; }
  # P2-1: cifras medidas (33 casos) y tamaños sin invertir.
  ausente -qE '\b34 (casos|del origen)|origen tiene 34' "$f" || { echo "cifra 34 frente a 33 medidos"; return 1; }
  [ "$(grep -c '33 casos' "$f")" -ge 3 ] || { echo "falta la cifra 33 casos"; return 1; }
  grep -q 'S1 y S2 son los mayores (≈90 y ≈290' "$f" || { echo "tamaños S1/S2 invertidos"; return 1; }
  # P2-2: toda clave RELEVO_* usada está en la tabla de P2 (AC-4), con el comodín RELEVO_EXT_*.
  local tabla k claves crudas
  tabla=$(sed -n '/^### P2\. /,/^\*\*Local, nunca versionado/p' "$f") || { echo "no se pudo extraer la tabla de P2"; return 1; }
  # Cierre ante error: extraer en pasos comprobados; un fallo de grep/sort nunca equivale a «sin claves».
  crudas=$(grep -oE 'RELEVO_[A-Z0-9_]+' "$f") || { echo "no se pudo extraer las claves RELEVO_*"; return 1; }
  claves=$(printf '%s\n' "$crudas" | sort -u) || { echo "no se pudo extraer las claves RELEVO_* (sort)"; return 1; }
  [ -n "$claves" ] || { echo "no se pudo extraer claves RELEVO_*: lista vacía"; return 1; }
  for k in $claves; do
    case "$k" in RELEVO_EXT_*) k=RELEVO_EXT_;; RELEVO_) continue;; esac
    grep -qF "$k" <<<"$tabla" || { echo "clave sin documentar en P2: $k"; return 1; }
  done
  # Un solo mecanismo de ejecución en seco: la opción es sinónimo de la variable.
  grep -qE '^- \*\*AC-18\.\*\*.*RELEVO_DRY=1.*--seco' "$f" || { echo "ejecución en seco sin unificar"; return 1; }
  # Ejecutor por proceso: sin garantía de supervivencia dicha y con AC.
  grep -qE '^- \*\*AC-52\.\*\*.*RELEVO_EJECUTOR=proceso.*sin garantía de supervivencia' "$f" || { echo "falta AC-52 del ejecutor por proceso"; return 1; }
  # P2-3: redacción neutra, sin estado operativo de una instalación.
  ausente -qE 'decisión local del 2026-12-10|la persona lo lanza a mano|decisión de la persona, 2026-12-10|por decisión local' "$f" \
    || { echo "estado operativo en redacción pública"; return 1; }
  # Repo público: nada privado.
  ausente -inE "$(priv_re)" "$f" || { echo "dato privado en la spec"; return 1; }
}

setup() { M="$BATS_TEST_TMPDIR/spec.md"; cp "$SPEC" "$M"; }

mutate() { python3 -I - "$M" "$1" "$2" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if old not in s:
    sys.exit("mutación sin efecto: " + old[:50])
open(p, "w", encoding="utf-8").write(s.replace(old, new))
PY
}

neg() {  # neg <mensaje>: la spec mutada falla por ese motivo y no por otro
  run check "$M"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$1"* ]]
}

@test "real: la spec es coherente consigo misma" {
  run check "$SPEC"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "negativo P1-1: human_surface true sin sección de escenas falla" {
  mutate '## Lo que he entendido' '## Otra cosa'
  neg "falta Lo que he entendido"
}

@test "negativo P1-1: human_surface true sin prototipo S0 falla" {
  mutate '## Slice S0 — Prototipo navegable' '## Slice S0 — Otra'
  neg "falta prototipo S0"
}

@test "negativo P1-1: reaparece el texto que niega la superficie humana" {
  printf '\n- No toca a una persona como destinataria.\n' >> "$M"
  neg "texto contradice human_surface"
}

@test "negativo P1-1: human_surface false sin motivo de exención falla" {
  mutate 'human_surface: true' 'human_surface: false'
  neg "falta human_surface_exempt"
}

@test "negativo P1-1: una confirmación inventada en una spec PROPOSED falla" {
  python3 -I - "$M" <<'PY'
import sys
p=sys.argv[1]; s=open(p,encoding="utf-8").read()
i=s.index("### Confirmación\n")
s=s[:i]+"### Confirmación\n\n- fecha: 2026-12-11\n- respuesta: «sí, es eso»\n"+s[i+len("### Confirmación\n"):]
open(p,"w",encoding="utf-8").write(s)
PY
  neg "confirmación inventada"
}

@test "negativo P1-2: sin AC-51 en S2 falla" {
  mutate '**AC-51.**' '**AC-5X.**'
  neg "falta AC-51 en S2"
}

@test "negativo P1-2: vuelve la cita a un AC inexistente en la migración" {
  mutate 'sin tocarla (AC-51)' 'sin tocarlos (AC de compatibilidad en S2)'
  neg "cita a AC inexistente"
}

@test "negativo P1-2: sin test nombrado para AC-51 falla" {
  mutate 'relevo-s2-compat.bats' 'relevo-s2-otro.bats'
  neg "falta el test de AC-51"
}

@test "negativo P2-1: reaparece la cifra de 34 casos" {
  mutate '33 casos' '34 casos'
  neg "cifra 34"
}

@test "negativo P2-1: tamaños de S1 y S2 invertidos fallan" {
  mutate '(≈90 y ≈290' '(≈290 y ≈90'
  neg "tamaños S1/S2 invertidos"
}

@test "negativo P2-2: una clave usada sin documentar en P2 falla" {
  printf '\nUsa `RELEVO_INVENTADA`.\n' >> "$M"
  neg "clave sin documentar en P2: RELEVO_INVENTADA"
}

@test "negativo P2-2: RELEVO_DRY fuera de la tabla de P2 falla" {
  python3 -I - "$M" <<'PY'
import sys
p=sys.argv[1]; L=open(p,encoding="utf-8").read().split("\n")
out=[l for l in L if not l.startswith("| `RELEVO_DRY`")]
assert len(out)==len(L)-1
open(p,"w",encoding="utf-8").write("\n".join(out))
PY
  neg "clave sin documentar en P2: RELEVO_DRY"
}

@test "negativo P2-2: RELEVO_EJECUTOR fuera de la tabla de P2 falla" {
  python3 -I - "$M" <<'PY'
import sys
p=sys.argv[1]; L=open(p,encoding="utf-8").read().split("\n")
out=[l for l in L if not l.startswith("| `RELEVO_EJECUTOR`")]
assert len(out)==len(L)-1
open(p,"w",encoding="utf-8").write("\n".join(out))
PY
  neg "clave sin documentar en P2: RELEVO_EJECUTOR"
}

@test "negativo P2-2: dos mecanismos de ejecución en seco sin unificar falla" {
  mutate 'RELEVO_DRY=1` o `relevo.sh --seco`, equivalentes' 'RELEVO_DRY=1`'
  neg "ejecución en seco sin unificar"
}

@test "negativo P2-2: sin AC del ejecutor por proceso falla" {
  mutate '**AC-52.**' '**AC-5Y.**'
  neg "falta AC-52"
}

@test "negativo P2-2: el AC-52 sin la advertencia de supervivencia falla" {
  mutate 'sin garantía de supervivencia' 'con garantía'
  neg "falta AC-52"
}

@test "negativo P2-3: reaparece la decisión local fechada" {
  printf '\nFusiona sin grant por decisión local del 2026-12-10.\n' >> "$M"
  neg "estado operativo"
}

@test "negativo P2-3: reaparece el hábito de la persona" {
  printf '\nSe deja así porque la persona lo lanza a mano.\n' >> "$M"
  neg "estado operativo"
}

@test "negativo: una ruta de usuario en la spec falla" {
  printf '\nSe lee %s\n' "$(printf '/ho''me/%s' 'alguien/x')" >> "$M"
  neg "dato privado"
}

@test "cierre ante error: si sort falla con una clave sin documentar, check no da PASS" {
  printf '\nUsa `RELEVO_NUEVA`.\n' >> "$M"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 2\n' > "$BATS_TEST_TMPDIR/bin/sort"
  chmod +x "$BATS_TEST_TMPDIR/bin/sort"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run check "$M"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no se pudo extraer"* ]]
}

@test "cierre ante error: si grep falla al extraer claves, check no da PASS" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # solo la extracción de claves usa -oE; el resto de comprobaciones previas necesita grep real
  # grep real resuelto antes de tocar PATH: portable (sin ruta escrita a mano)
  GREP_REAL="$(command -v grep)" falso_grep "-oE"
  GREP_REAL="$(command -v grep)" PATH="$BATS_TEST_TMPDIR/bin:$PATH" run check "$M"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no se pudo extraer"* ]]
}

falso_grep() {  # falso_grep <texto>: grep que sale con 2 si algún argumento es exactamente <texto>; si no, el real
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = %s ] && exit 2; done\nexec "$GREP_REAL" "$@"\n' "'$1'" \
    > "$BATS_TEST_TMPDIR/bin/grep"
  chmod +x "$BATS_TEST_TMPDIR/bin/grep"
}

@test "cierre ante error: si grep falla en la guarda de privacidad, check no da PASS con un dato privado dentro" {
  printf '\nContacto %s\n' "$(printf 'a@b''.com')" >> "$M"
  GREP_REAL="$(command -v grep)" falso_grep "-inE"
  GREP_REAL="$(command -v grep)" PATH="$BATS_TEST_TMPDIR/bin:$PATH" run check "$M"
  [ "$status" -ne 0 ]
  [[ "$output" == *"grep falló"* ]]
}

@test "cierre ante error: un grep roto en cada comprobación negada nunca da PASS" {
  local pat
  # se rompe el grep cuyo patrón es exactamente ese texto (una negación por vez)
  for pat in 'No toca a una persona como destinataria' 'respuesta: «' 'AC de compatibilidad en S2' \
             '\b34 (casos|del origen)|origen tiene 34' \
             'decisión local del 2026-12-10|la persona lo lanza a mano|decisión de la persona, 2026-12-10|por decisión local'; do
    GREP_REAL="$(command -v grep)" falso_grep "$pat"
    GREP_REAL="$(command -v grep)" PATH="$BATS_TEST_TMPDIR/bin:$PATH" run check "$M"
    [ "$status" -ne 0 ] || { echo "PASS con grep roto en: $pat"; return 1; }
    [[ "$output" == *"grep falló"* ]] || { echo "mensaje inesperado para $pat: $output"; return 1; }
  done
}

@test "edge: spec vacía falla" {
  : > "$M"
  neg "spec vacía"
}

@test "edge: spec inexistente falla" {
  run check "$BATS_TEST_TMPDIR/no-existe.md"
  [ "$status" -ne 0 ]
}
