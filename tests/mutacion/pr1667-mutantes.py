#!/usr/bin/env python3
"""Mutantes de la auditoría de #1667 (SE-497 S0) sobre scripts/learning-lifecycle.sh.

Cada mutante es una lista de sustituciones exactas (antes -> después); cada
«antes» tiene que aparecer exactamente una vez en el guion. Informe:
docs/evidence/mutacion/20261129-pr1667.md. M00 (control) no muta nada.

Uso:
  python3 tests/mutacion/pr1667-mutantes.py --list
  python3 tests/mutacion/pr1667-mutantes.py --check <guion>
  python3 tests/mutacion/pr1667-mutantes.py --apply <Mnn> <guion> <salida>
"""
import sys

# Desde #1758 la idempotencia vive en header_has_trailer (solo cabecera, comparación exacta).
IDEMP = 'header_has_trailer "$HUMAN_TRAILER"'
CMP = '( trailer_ok "$v" ) && [[ "$v" == "$want" ]] && return 0'
GUARD_LF = "  [[ \"$v\" != *$'\\n'* && \"$v\" != *$'\\r'* ]] || return 1\n"
RE_END = "{1,64})$'"
RE_LINE = "TRAILER_RE='^(sha:[0-9a-f]{40}|se488:[A-Za-z0-9._-]{1,64})$'"

MUTANTS = {
    "M01": [("TRAILER_RE='^(sha:", "TRAILER_RE='(sha:")],
    "M02": [(RE_END, "{1,64})'")],
    "M03": [(RE_LINE, RE_LINE.replace("{40}", "{40,}"))],
    "M04": [(RE_LINE, RE_LINE.replace("[A-Za-z0-9._-]", "[A-Za-z0-9._/&-]"))],
    "M05": [(RE_LINE, RE_LINE.replace("{1,64}", "{0,64}"))],
    "M06": [(RE_LINE, RE_LINE.replace("{1,64}", "{1,}"))],
    "M07": [(GUARD_LF, "")],
    "M08": [("  LC_ALL=C; [[ \"$v\" =~", "  [[ \"$v\" =~")],
    # Anclado en la línea TR=..., que comparten main y #1675 (esta reescribe el bloque de apply_state).
    "M09": [('TR=""; [[ "$TO" == "active" ]] && TR="$HUMAN_TRAILER"\n',
             'TR=""; [[ "$TO" == "active" ]] && TR="$HUMAN_TRAILER"\n'
             '[[ -n "$TR" ]] && sed -i "s/^human_trailer: .*/human_trailer: $TR/" "$FILE"\n')],
    "M10": [("    L[lo:hi] = [L[k] for k in keep]; hi = lo + len(keep)\n", "")],
    "M11": [('f.write(json.dumps(d, ensure_ascii=False, separators=(",", ":")) + "\\n")',
             'f.write("{" + ",".join(\'"%s":"%s"\' % (k, v) for k, v in d.items()) + "}\\n")')],
    "M12": [('open(led, "a", encoding="utf-8")', 'open(led, "w", encoding="utf-8")')],
    "M13": [(CMP, '( trailer_ok "$v" ) && [[ "$v" == "$want"* ]] && return 0')],
    "M14": [('[[ "$TO" != "active" ]] || ' + IDEMP, "true")],
    "M15": [('if [[ "$CURRENT" == "$TO" ]]; then', "if false; then")],
    "M16": [('"$METRIC_BEFORE" =~ $NUM_RE && "$METRIC_AFTER"',
             '"$METRIC_BEFORE" =~ $NUM_RE || "$METRIC_AFTER"')],
    "M17": [("NUM_RE='^-?[0-9]+(\\.[0-9]+)?$'", "NUM_RE='^-?[0-9]+(\\.[0-9]+)?'")],
    "M18": [("NUM_RE='^-?[0-9]+(\\.[0-9]+)?$'", "NUM_RE='-?[0-9]+(\\.[0-9]+)?$'")],
    "M19": [('    record active refused-invalid-trailer ""\n', "")],
    "M20": [('  if [[ -z "$HUMAN_TRAILER" ]]; then', "  if false; then")],
    "M21": [(RE_END, "{1,64})'"), (GUARD_LF, "")],
}


def mutate(src, mid):
    out = src
    for old, new in MUTANTS[mid]:
        n = out.count(old)
        if n != 1:
            raise ValueError("%s: «%s» aparece %d veces (se esperaba 1)" % (mid, old.strip(), n))
        out = out.replace(old, new)
    return out


def main(argv):
    if argv[:1] == ["--list"]:
        print("\n".join(MUTANTS))
        return 0
    if len(argv) == 2 and argv[0] == "--check":
        src = open(argv[1], encoding="utf-8").read()
        bad = []
        for mid in MUTANTS:
            try:
                if mutate(src, mid) == src:
                    bad.append("%s: no cambia nada" % mid)
            except ValueError as e:
                bad.append(str(e))
        print("\n".join(bad) if bad else "OK: %d mutantes aplicables" % len(MUTANTS))
        return 1 if bad else 0
    if len(argv) == 4 and argv[0] == "--apply":
        mid, src_path, dst = argv[1:]
        if mid not in MUTANTS:
            print("mutante desconocido: %s" % mid, file=sys.stderr)
            return 2
        try:
            out = mutate(open(src_path, encoding="utf-8").read(), mid)
        except ValueError as e:
            print(e, file=sys.stderr)
            return 1
        with open(dst, "w", encoding="utf-8") as f:
            f.write(out)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
