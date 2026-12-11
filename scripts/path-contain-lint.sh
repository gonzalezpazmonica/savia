#!/usr/bin/env bash
# scripts/path-contain-lint.sh — L13: lint de borrados recursivos con variable.
#
# Límites conocidos de la detección por variable (no se detectan): `cmd=$(command -v rm)`,
# arrays (`RM=(rm -rf); "${RM[@]}" "$x"`) y `eval`. Solo se sigue `var=rm` literal.
#
# Regla sintáctica única, sin análisis de flujo: un borrado recursivo (`rm -r`, `-rf`,
# `-fr`, `-R`, `--recursive`…) cuyo argumento contiene una expansión (`$x`, `${x}`,
# `$(…)` o comillas inversas) es un hallazgo. La única forma admitida de borrar
# recursivamente una ruta con variable es `safe_rm_rf ROOT RUTA`
# (scripts/lib/path-contain.sh), que comprueba la contención al ejecutarse; su propio
# cuerpo, en esa librería, es la única excepción. Los borrados con rutas literales
# (`rm -rf /tmp/fijo`) no llevan expansión y no se marcan. No se intenta demostrar que
# una comprobación previa «llega» al borrado: eso nunca será completo.
#
# Lista base congelada scripts/path-contain.baseline (líneas `fichero<TAB>VAR`, con VAR
# = primera expansión del argumento):
#   - un par nuevo, fuera de la lista base        → FALLO (exit 1)
#   - una entrada de la lista base que ya no casa → AVISO (exit 0)
# La lista base solo puede encoger: un borrado nuevo se escribe con safe_rm_rf, no se
# añade a la lista. Con --base-ref REF (p. ej. origin/main) se exige: una entrada que no
# estuviera ya en la lista base de REF → FALLO; una REF ilegible → FALLO (falla cerrado).
# Una REF válida sin lista base (arranque) se acepta con aviso. Consumidor: la fila
# «contención de rm -rf» de validate-ci-local.sh (--fresh-only en CI) pasa --base-ref origin/main.
#
# Uso: path-contain-lint.sh [--root DIR] [--print-current] [--base-ref REF]
set -uo pipefail
# sort y comm deben ordenar igual: en es_ES/en_US discrepan con el tabulador y
# comm compara mal. Orden de bytes siempre.
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRINT=0
BASE_REF=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="$2"; shift 2 ;;
    --print-current) PRINT=1; shift ;;
    --base-ref) BASE_REF="${2:?--base-ref necesita una referencia}"; shift 2 ;;
    *) echo "uso: $0 [--root DIR] [--print-current] [--base-ref REF]" >&2; exit 2 ;;
  esac
done

BASELINE="${ROOT}/scripts/path-contain.baseline"

current="$(python3 -I - "$ROOT" <<'PY'
import os, re, shlex, sys
root = sys.argv[1]
LIB = "scripts/lib/path-contain.sh"
heredoc_re = re.compile(r'(?<!<)<<(-?)\s*(["\']?)([A-Za-z_][A-Za-z0-9_]*)\2')
def mask(s):
    # Quita el comentario y vacía el contenido de las comillas (mismas posiciones):
    # lo que queda es solo la estructura de la orden.
    out, q, i, keep = [], None, 0, False
    while i < len(s):
        c = s[i]
        if q:
            if c == "\\" and q == '"' and i + 1 < len(s):
                out.append("  "); i += 2; continue
            # El delimitador de un heredoc entre comillas (<<'EOF') se conserva.
            out.append(c if (c == q or keep) else " ")
            if c == q:
                q = None; keep = False
        elif c in "'\"":
            q = c; out.append(c)
            keep = re.search(r'<<-?\s*$', "".join(out[:-1])) is not None
        elif c == "#" and (i == 0 or s[i-1].isspace()):
            break
        else:
            out.append(c)
        i += 1
    return "".join(out)
def logical_lines(raw_lines):
    # Une las continuaciones (barra final, o && || | al final) y marca los heredocs.
    res, i, here = [], 0, None
    while i < len(raw_lines):
        cur = raw_lines[i]; i += 1
        if here:
            res.append((cur, True))
            if (cur.lstrip("\t") if here[0] else cur).strip() == here[1]:
                here = None
            continue
        while i < len(raw_lines):
            m = mask(cur).rstrip()
            if m.endswith("\\"):
                cur = cur.rstrip()[:-1].rstrip() + " " + raw_lines[i]
            elif m.endswith(("&&", "||", "|")):
                cur = cur + " " + raw_lines[i]
            else:
                break
            i += 1
        hm = heredoc_re.search(mask(cur))
        if hm:
            here = (bool(hm.group(1)), hm.group(3))
        res.append((cur, False))
    return res
# La palabra `rm` (también `\rm` y `/bin/rm`), venga tras lo que venga: un envoltorio como
# `run rm -rf …`, sudo, xargs, -exec, o una cadena (`trap 'rm -rf "$x"' EXIT`, que se
# ejecutará luego). Fallar cerrado: solo se descarta si es el subcomando de otra orden
# (`git rm -r`) o el texto de un echo/printf.
rm_re = re.compile(r'(?<![\w.\-/$])(?:/(?:usr/)?bin/)?rm(?![\w.\-/=])')
not_rm_re = re.compile(r'(?:^|[\s;&|(){\'"!])(?:git|svn|hg|echo|printf|man|which|type|alias|apropos)\s+(?:-\S+\s+)*$')
exp_re = re.compile(r'(?<!\\)\$(?:\{#?([A-Za-z_]\w*)|([A-Za-z_]\w*)|[({@*?!#0-9])|(?<!\\)`')
def drop_single_quoted(s):
    """Vacía lo que va entre comillas simples (ahí `$x` es literal); respeta las dobles."""
    out, q = [], None
    for c in s:
        if q == "'":
            out.append(c if c == "'" else " ")
            if c == "'":
                q = None
        elif q == '"':
            out.append(c)
            if c == '"':
                q = None
        else:
            out.append(c)
            if c in "'\"":
                q = c
    return "".join(out)
def recursive(args):
    """Banderas recursivas tras separar los argumentos como lo haría el shell (shlex,
    sin comillas), de modo que una bandera entrecomillada o partida cuenta. Una línea que no se pueda tokenizar
    es un hallazgo en sí (falla cerrado; ver findings)."""
    # `$'…'` y `$"…"` (ANSI-C / locale de bash): shlex no los conoce y dejaría `$-rf`. Con
    # escapes dentro (`$'\x2drf'`) el valor real no se puede deducir: sin tokenizar (hallazgo).
    if re.search(r"\$'[^']*\\", args):
        raise ValueError("ANSI-C con escapes")
    toks = shlex.split(re.sub(r"\$(?=['\"])", "", args), posix=True)
    for t in toks:
        if t == "--":
            break
        if t == "--recursive" or re.fullmatch(r'-[A-Za-z]*[rR][A-Za-z]*', t):
            return True
    return False
def quote_at(line, pos):
    """(comilla abierta en `pos` o None, posición donde se abrió)."""
    q, o, i = None, -1, 0
    while i < pos:
        c = line[i]
        if c == "\\" and q != "'":
            i += 2; continue
        if q:
            if c == q:
                q = None
        elif c in "'\"":
            q, o = c, i
        i += 1
    return q, o
def arg_span(line, start, q0):
    """Argumentos de la orden que empieza en `start`: hasta `; & | )` fuera de comillas o,
    si la orden va dentro de una cadena (`q0`, p. ej. `trap '…' EXIT`), hasta la comilla que la cierra."""
    q, i = None, start
    while i < len(line):
        c = line[i]
        if c == "\\" and q != "'":
            i += 2; continue
        if q:
            if c == q:
                q = None
        elif q0 and c == q0:
            return line[start:i]
        elif c in ";&|)":
            return line[start:i]
        elif c in "'\"":
            q = c
        i += 1
    return line[start:]
assign_re = re.compile(r'(?:^|[\s;&|({]|\b(?:local|declare|export|readonly|typeset)\s+(?:-\w+\s+)*)([A-Za-z_]\w*)\+?=(\S*)')
rm_val_re = re.compile(r'(?<![\w.])rm(?![\w.])')
def rm_vars(lines):
    """Variables del fichero a las que se asigna `rm` (`cmd=rm`, `RM=/bin/rm`, `RM=${RM:-rm}`):
    una orden `"$cmd" -rf …` es un borrado aunque el literal `rm` no aparezca en esa línea.
    Sin análisis de flujo: basta una asignación en cualquier punto del fichero (falla cerrado)."""
    names = set()
    for raw, _ in lines:
        for m in assign_re.finditer(raw):
            if rm_val_re.search(m.group(2)):
                names.add(m.group(1))
    return names
def var_rm_spans(line, names):
    """Posiciones donde una variable-que-vale-rm ocupa el lugar de la orden: al empezar la línea,
    tras `; & | ( { !` o tras then/do/else/sudo/command/exec/xargs/env/nice/time."""
    if not names:
        return []
    alt = "|".join(re.escape(n) for n in sorted(names))
    pat = re.compile(r'(?:^|[;&|({!]|\b(?:then|do|else|elif|sudo|command|exec|xargs|env|nice|time))\s*"?\$(?:\{(?:' + alt + r')\}|(?:' + alt + r')(?!\w))"?')
    return [m for m in pat.finditer(line)]
def findings(line, names=frozenset()):
    """Nombre (primera expansión) de cada borrado recursivo con expansión en la línea."""
    res = []
    spans = list(rm_re.finditer(line)) + var_rm_spans(line, names)
    for m in spans:
        q0, qo = quote_at(line, m.start())
        # `git rm -r`, o el texto de un echo/printf (con o sin comillas): no se ejecuta.
        if not_rm_re.search(line[:qo] if q0 else line[:m.start()]):
            continue
        args = arg_span(line, m.end(), q0)
        try:
            rec = recursive(args)
        except ValueError:
            res.append("<sin-tokenizar>")
            continue
        if not rec:
            continue
        e = exp_re.search(drop_single_quoted(args))
        if e:
            res.append(e.group(1) or e.group(2) or ("`…`" if e.group(0) == "`" else "$" + e.group(0)[1:]))
    return res
def die(msg):
    print(f"path-contain-lint: {msg}", file=sys.stderr)
    sys.exit(1)
def onerr(e):
    die(f"no se pudo recorrer {e.filename}: {e.strerror}")
def excepcion(tipo, valor, tb):
    die(f"el analizador falló: {tipo.__name__}: {valor}")
sys.excepthook = excepcion
pairs = set()
base = os.path.join(root, "scripts")
for dp, dns, fns in os.walk(base, onerror=onerr):
    dns[:] = sorted(d for d in dns if d not in ("node_modules", ".git", "__pycache__"))
    for fn in sorted(fns):
        full = os.path.join(dp, fn)
        rel = os.path.relpath(full, root)
        if rel == "scripts/path-contain.baseline" or os.path.islink(full):
            continue
        try:
            with open(full, encoding="utf-8", errors="replace") as fh:
                lines = logical_lines(fh.read().splitlines())
        except OSError as e:
            die(f"no se pudo leer {rel}: {e.strerror}")
        if not (fn.endswith((".sh", ".bash", ".bats")) or (lines and re.match(r"#!.*\b(?:ba|da|z)?sh\b", lines[0][0]))):
            continue
        names = rm_vars(lines)
        in_safe = False  # cuerpo de safe_rm_rf en la librería: la única excepción
        for raw, in_here in lines:
            if rel == LIB:
                if re.match(r'safe_rm_rf\s*\(\s*\)\s*\{', raw):
                    in_safe = True
                if in_safe:
                    if raw.startswith("}"):
                        in_safe = False
                    continue
            # Solo shell (extensión .sh/.bash/.bats o shebang de sh/bash): en otros lenguajes
            # el texto no es una orden de shell.
            line = raw if in_here else raw[:len(mask(raw))]
            if line.lstrip().startswith(("//", "*", "/*")):
                continue
            for name in findings(line, names):
                pairs.add((rel, name))
for rel, v in sorted(pairs):
    print(f"{rel}\t{v}")
PY
)" || { echo "path-contain-lint: fallo al recorrer ${ROOT}/scripts" >&2; exit 1; }

if [[ "$PRINT" -eq 1 ]]; then
  [[ -n "$current" ]] && printf '%s\n' "$current"
  exit 0
fi

if [[ ! -f "$BASELINE" ]]; then
  echo "path-contain-lint: falta la lista base ${BASELINE} (falla cerrado)" >&2
  exit 1
fi

base_pairs="$(grep -vE '^[[:space:]]*(#|$)' "$BASELINE" | sort -u)"
cur_pairs="$(printf '%s\n' "$current" | grep -v '^$' | sort -u)"

new="$(comm -23 <(printf '%s\n' "$cur_pairs" | grep -v '^$') <(printf '%s\n' "$base_pairs" | grep -v '^$'))"
stale="$(comm -13 <(printf '%s\n' "$cur_pairs" | grep -v '^$') <(printf '%s\n' "$base_pairs" | grep -v '^$'))"

if [[ -n "$BASE_REF" ]]; then
  if ! git -C "$ROOT" rev-parse --verify --quiet "${BASE_REF}^{commit}" >/dev/null 2>&1; then
    echo "path-contain-lint: referencia ilegible ${BASE_REF} (falla cerrado)" >&2
    exit 1
  fi
  if ! git -C "$ROOT" cat-file -e "${BASE_REF}:scripts/path-contain.baseline" 2>/dev/null; then
    # Arranque: la referencia es válida pero aún no tiene lista base (la PR que la
    # introduce). Único caso aceptado sin comparar; con una referencia ilegible o un
    # fallo de lectura se sigue fallando cerrado.
    echo "AVISO: scripts/path-contain.baseline no existe en ${BASE_REF}; no hay con qué comparar (arranque de la lista)"
  else
    ref_list="$(git -C "$ROOT" show "${BASE_REF}:scripts/path-contain.baseline" 2>/dev/null)" || {
      echo "path-contain-lint: no se pudo leer scripts/path-contain.baseline en ${BASE_REF} (falla cerrado)" >&2
      exit 1
    }
    ref_pairs="$(printf '%s\n' "$ref_list" | grep -vE '^[[:space:]]*(#|$)' | sort -u)"
    grown="$(comm -23 <(printf '%s\n' "$base_pairs" | grep -v '^$') <(printf '%s\n' "$ref_pairs" | grep -v '^$'))"
    if [[ -n "$grown" ]]; then
      while IFS= read -r l; do
        echo "FALLO: la lista base crece respecto a ${BASE_REF} (solo puede encoger): ${l}"
      done <<<"$grown"
      exit 1
    fi
  fi
fi

if [[ -n "$stale" ]]; then
  while IFS= read -r l; do
    echo "AVISO: entrada de la lista base que ya no casa (quítala): ${l}"
  done <<<"$stale"
fi

if [[ -n "$new" ]]; then
  while IFS= read -r l; do
    echo "FALLO: borrado recursivo con variable fuera de safe_rm_rf (scripts/lib/path-contain.sh): ${l}"
  done <<<"$new"
  exit 1
fi
exit 0
