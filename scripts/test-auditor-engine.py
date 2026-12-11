#!/usr/bin/env python3
"""test-auditor-engine.py — Deterministic 9-criteria scorer for BATS tests.
SPEC-055: regex/pattern matching only, zero LLM calls.
Usage: python3 test-auditor-engine.py <test-file.bats> <project-root>
"""
import hashlib, json, os, re, sys
from datetime import date

def read_file(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read()
    except FileNotFoundError:
        return ""

def find_target(test_file, root):
    content = read_file(test_file)
    m = re.search(r'(?:SCRIPT|HOOK)\s*=\s*["\']([^"\']+)["\']', content)
    if m:
        c = os.path.join(root, m.group(1))
        if os.path.isfile(c): return c
    base = os.path.basename(test_file).replace("test-","").replace("test_","").replace(".bats",".sh")
    for d in ["scripts", ".claude/hooks"]:
        c = os.path.join(root, d, base)
        if os.path.isfile(c): return c
    return None

def get_tests(content):
    return re.findall(r'@test\s+"([^"]*)"', content)

NEG_PAT = r'(error|fail|missing|invalid|bad|block|reject|skip|disabled|no.arg|graceful|empty)'
EDGE_PAT = [r'empty', r'nonexistent', r'large', r'boundary', r'max.*depth',
    r'cap.*at', r'overflow', r'zero', r'null', r'no.*arg', r'timeout']

def c1_exists(f):
    pts = 5 if os.path.isfile(f) else 0
    if read_file(f).startswith("#!/"): pts += 3
    if os.access(f, os.X_OK): pts += 2
    return min(pts, 10)

def c2_safety(c):
    if re.search(r'set -[eu]*o pipefail|grep.*set.*pipefail|head.*grep.*pipefail', c): return 10
    if re.search(r'grep.*set -\[?[euo]', c): return 10
    if re.search(r'set -uo pipefail', c): return 8
    return 0

def c3_positive(c):
    tests = get_tests(c)
    pos = [t for t in tests if not re.search(NEG_PAT, t, re.I)]
    n = len(pos)
    return 15 if n >= 5 else 10 if n >= 3 else 5 if n >= 1 else 0

def c4_negative(c):
    tests = get_tests(c)
    neg = [t for t in tests if re.search(NEG_PAT, t, re.I)]
    ne = len(re.findall(r'\[\s*"\$status"\s*-ne\s*0\s*\]', c))
    n = max(len(neg), ne)
    return 15 if n >= 4 else 10 if n >= 2 else 5 if n >= 1 else 0

def c5_edge(c):
    tests = get_tests(c)
    n = sum(1 for t in tests if any(re.search(p, t, re.I) for p in EDGE_PAT))
    return 10 if n >= 3 else 5 if n >= 1 else 0

def c6_isolation(c):
    pts = 0
    if re.search(r'setup\s*\(\)', c): pts += 4
    if re.search(r'teardown\s*\(\)', c): pts += 3
    if re.search(r'mktemp|TMPDIR|tmp_dir', c, re.I): pts += 3
    return min(pts, 10)

def c7_coverage(c, target):
    if not target: return 3
    tc = read_file(target)
    funcs = set(re.findall(r'(?:^|\s)(\w+)\s*\(\)\s*\{', tc))
    funcs |= set(re.findall(r'^def\s+(\w+)', tc, re.MULTILINE))
    if not funcs: return 5
    tested = sum(1 for fn in funcs if fn in c)
    r = tested / len(funcs)
    return 10 if r >= 0.8 else 7 if r >= 0.6 else 4 if r >= 0.3 else 2

def c8_spec(c):
    if re.search(r'SPEC-\d+', c): return 10
    if re.search(r'docs/propuestas/', c): return 10
    if re.search(r'#\s*[Rr]ef:', c): return 8
    if re.search(r'\docs/rules/', c): return 8
    if re.search(r'\.opencode/skills/', c): return 7
    return 5 if re.search(r'\[\s*-f.*\.md.*\]', c) else 0

def c9_assertions(c):
    pts = 0
    if re.search(r'\[\[.*\$output.*\]\]', c): pts += 3
    if re.search(r'\[\[.*\*.*\*', c): pts += 2
    if re.search(r'python3.*json\.load', c): pts += 3
    if re.search(r'grep -q', c): pts += 2
    if re.search(r'assert\s+', c): pts += 3
    if re.search(r'\[\s*"\$\w+".*-(?:gt|lt|ge|le|eq|ne)\s', c): pts += 2
    if re.search(r'\[\s*"\$status"', c): pts += 2
    return min(pts, 10)

# SE-456: tests que no pueden fallar. V1 = aserción anulada con `|| true`/`|| :`;
# V2 = `run` sin ninguna aserción detrás (ni $status, ni $output, ni nada que pueda fallar);
# V3 = `run` cuyo estado se ignora pero con otras aserciones detrás: débil, no vacío.
ASSERT_LINE = re.compile(r'(?:^|;\s*)(?:\[\[?\s|test\s|(?:assert|refute)_\w+|grep\s+(?:-\S+\s+)*(?:-\w*q\w*|--quiet)\b)')
NEUTRALIZED = re.compile(r'\|\|\s*(?:true|:|(?:/\S+/)?true|exit\s+0|return\s+0|echo\b[^|&;()\[\]]*)\s*;?\s*(?:#.*)?$')
RUN_LINE = re.compile(r'^run(\s|$)')
RUN_SELF_CHECKED = re.compile(r'^run\s+(-\d+|!)\s')
# Líneas que no pueden hacer fallar el test por sí mismas.
NON_ASSERT = re.compile(r'^(run\s|true|:|local\s|export\s|echo\s|printf\s|[A-Za-z_]\w*=(?!.*\$\()|cd\s|\}|\)|\'|")')
RESULT_CHECK = re.compile(r'\$status\b|\$\{status|\$output\b|\$\{output|\$\{lines|\$lines\b|\blines\[|assert_|refute_')
# Mencionar el resultado no basta (`echo "$output"` no falla): tiene que estar dentro de algo que pueda fallar.
CAN_FAIL = re.compile(r'\[\[?\s|\bgrep\b|\btest\s|assert_|refute_|\bdiff\b|\bcmp\b|\bpython3?\b|\bjq\b')
# `if <aserción>; then :; fi`: la aserción no puede hacer fallar el test.
IF_NOOP = re.compile(r'^if\s.*;\s*then\s+(?::|true)\s*;\s*(?:else\s+(?::|true)\s*;\s*)?fi\b')

# `previo="$status"`: captura el resultado para compararlo después (límite conocido: no se verifica la comparación).
CAPTURE = re.compile(r'^(?:local\s+)?\w+="?\$\{?(?:status|output)\}?"?$')

def result_checked(x):
    if CAPTURE.match(x):
        return True
    return bool(RESULT_CHECK.search(x) and CAN_FAIL.search(x) and not NEUTRALIZED.search(x))

def only_assertions(s):
    """`[ a ] && [ b ] || true` anula aserciones; `[ a ] && accion || true` es preparación condicional."""
    return all(ASSERT_LINE.search(seg.strip()) for seg in s.split("&&"))

HEREDOC_TAG = re.compile(r'-?[ \t]*([\'"]?)(\w+)\1')
BLOCK_START = re.compile(r'^(?:@test\s|(?:setup|setup_file|teardown|teardown_file)\s*\(\))')

def heredoc_tag(t):
    """Terminador del heredoc que abre la línea, o None.

    Solo cuenta `<<` fuera de comillas, que no sea `<<<` ni esté dentro de `$((…))`/`((…))`.
    """
    quote, arith, k = None, 0, 0
    while k < len(t):
        ch = t[k]
        if quote:
            if ch == "\\" and quote == '"':
                k += 2
                continue
            if ch == quote:
                quote = None
        elif ch == "\\":
            k += 2
            continue
        elif ch in "'\"":
            quote = ch
        elif t.startswith("((", k):
            arith += 1
            k += 2
            continue
        elif arith and t.startswith("))", k):
            arith -= 1
            k += 2
            continue
        elif ch == "#" and (k == 0 or t[k - 1] in " \t;"):
            return None
        elif not arith and t.startswith("<<", k):
            if t.startswith("<<<", k):
                k += 3
                continue
            m = HEREDOC_TAG.match(t, k + 2)
            return m.group(2) if m else None
        k += 1
    return None

def heredoc_closes(lines, j, tag):
    """El heredoc tiene terminador. Un @test o setup() dentro del cuerpo (una suite generada
    por el propio setup) no lo impide; sin terminador en todo el fichero no es heredoc."""
    return any(x.strip() == tag for x in lines[j + 1:])

TEST_HEAD = re.compile(r'^@test\s+')
COMPOUND = re.compile(r'^(?:if|then|elif|else|fi|for|while|until|do|done|case|esac)\b|;;')

def test_head(line):
    """(nombre, resto tras la `{`) si la línea abre un @test como lo reconoce bats, o None.

    El nombre es una palabra de shell (admite comillas internas: `"genera "$F""`); acaba en la
    primera `{` fuera de comillas que empieza palabra.
    """
    h = TEST_HEAD.match(line)
    if not h:
        return None
    start = k = h.end()
    quote, closed_quote = None, False
    while k < len(line):
        ch = line[k]
        if quote:
            if ch == "\\" and quote == '"':
                k += 2
                continue
            if ch == quote:
                quote, closed_quote = None, True
                k += 1
                continue
        elif ch == "\\":
            k += 2
            continue
        elif ch in "'\"":
            quote = ch
        elif ch == "{" and k > start and (line[k - 1] in " \t" or closed_quote):
            raw = line[start:k].strip()
            m = re.fullmatch(r'"((?:[^"\\]|\\.)*)"|\'([^\']*)\'', raw)
            name = (m.group(1) if m.group(1) is not None else m.group(2)) if m else raw
            return name, line[k + 1:]
        closed_quote = False
        k += 1
    return None

def oneline_body(rest):
    """Cuerpo escrito en la línea del @test: (cerrado, [sentencias]).

    Recorre `rest` (lo que sigue a la `{`) respetando comillas, `${…}`, `$(…)` y grupos `{ …; }`,
    de modo que una llave dentro de una cadena no cierra el cuerpo. Parte en `;` de primer nivel
    para que cada sentencia se analice como una línea del cuerpo multilínea; si hay compuestos
    (`if … fi`, `for … done`, `case`), deja el cuerpo entero en una sola sentencia.
    """
    stack, quote, paren, k, seg_start = ["g"], None, 0, 0, 0
    segs = []
    end = None
    while k < len(rest):
        ch = rest[k]
        prev = rest[k - 1] if k else " "
        if quote:
            if ch == "\\" and quote == '"':
                k += 2
                continue
            if ch == quote:
                quote = None
        elif ch == "\\":
            k += 2
            continue
        elif ch in "'\"":
            quote = ch
        elif ch == "#" and prev in " \t;":
            break  # comentario: el resto de la línea no es código
        elif rest.startswith("${", k):
            stack.append("p")
            k += 2
            continue
        elif rest.startswith("$(", k):
            paren += 1  # `$(` abre un solo nivel: saltar también su `(`
            k += 2
            continue
        elif ch == "(":
            paren += 1
        elif ch == ")" and paren:
            paren -= 1
        elif ch == "{" and prev in " \t;" and rest[k + 1:k + 2] in (" ", "\t"):
            stack.append("g")
        elif ch == "}" and stack and (stack[-1] == "p" or prev in " \t;"):
            stack.pop()
            if not stack:
                end = k
                break
        elif ch == ";" and not paren and stack == ["g"]:
            segs.append(rest[seg_start:k])
            seg_start = k + 1
        k += 1
    body = rest[:end if end is not None else k]
    segs.append(body[seg_start:])
    segs = [s.strip() for s in segs if s.strip()]
    if any(COMPOUND.search(s) for s in segs):
        segs = [body.strip().rstrip(";").strip()] if body.strip() else []
    return end is not None, segs

def _blocks(c):
    """(tipo, nombre, [(nº de línea, línea sin espacios)]) por cada @test (tipo "test") y setup (tipo "hook")."""
    lines = c.splitlines()
    i = 0
    while i < len(lines):
        m = test_head(lines[i])
        hook = re.match(r'^(setup|setup_file)\s*\(\)\s*\{\s*(?:#.*)?$', lines[i])
        if hook:
            # RESTO-456-a: las aserciones anuladas de setup() también cuentan (solo V1)
            j, body, tag = i + 1, [], None
            while j < len(lines) and (tag or lines[j].rstrip() != "}"):
                t = lines[j].strip()
                if tag:  # cuerpo de un heredoc (p. ej. un script simulado): no es aserción de setup
                    if t == tag:
                        tag = None
                elif t and not t.startswith("#"):
                    body.append((j + 1, t))
                    tag = heredoc_tag(t)
                    # sin terminador antes del siguiente bloque no es heredoc: se analiza como código
                    if tag and not heredoc_closes(lines, j, tag):
                        tag = None
                j += 1
            yield "hook", hook.group(1) + "()", body
            i = j + 1
            continue
        if not m:
            i += 1
            continue
        name, rest = m
        closed, segs = oneline_body(rest)
        body = [(i + 1, s) for s in segs]
        if closed:  # @test "x" { …; }: el cuerpo entero está en la línea
            yield "test", name, body
            i += 1
            continue
        j = i + 1
        while j < len(lines) and lines[j].rstrip() != "}":
            s = lines[j].strip()
            if s and not s.startswith("#"):
                body.append((j + 1, s))
            j += 1
        yield "test", name, body
        i = j + 1

def test_blocks(c):
    """(nombre, [(nº de línea, línea sin espacios)]) por cada @test y setup()/setup_file()."""
    for _, name, body in _blocks(c):
        yield name, body

def units_analyzed(c):
    """Número de @test que el motor analiza (L8: comparable con `grep -c '^@test '`)."""
    return sum(1 for kind, _, _ in _blocks(c) if kind == "test")

def vacuity_all(c):
    found = []
    for kind, name, body in _blocks(c):
        for idx, (n, s) in enumerate(body):
            if (ASSERT_LINE.search(s) and NEUTRALIZED.search(s) and only_assertions(s)) or IF_NOOP.match(s):
                found.append({"test": name, "line": n, "kind": "V1", "text": s[:120]})
            elif kind == "hook":
                continue  # en setup() solo se busca V1; un run sin comprobar es preparación
            elif RUN_LINE.match(s) and not RUN_SELF_CHECKED.match(s):
                same_line = re.split(r';\s*|\s&&\s', s, maxsplit=1)[1:]
                rest = body[idx + 1:]
                stop = next((k for k, (_, x) in enumerate(rest) if RUN_LINE.match(x)), len(rest))
                # el run siguiente (con su argumento multilínea) cuenta si consume $output del anterior
                nxt = next((k for k, (_, x) in enumerate(rest[stop + 1:], stop + 1) if RUN_LINE.match(x)), len(rest))
                consumed = any("$output" in x or "${output" in x for _, x in rest[stop:nxt])
                checked = [x for _, x in rest[:stop + 1]] + same_line
                if not consumed and not any(result_checked(x) for x in checked):
                    can_fail = any(not NON_ASSERT.match(x) for x in checked)
                    kind = "V3" if can_fail else "V2"
                    found.append({"test": name, "line": n, "kind": kind, "text": s[:120]})
    return found

def vacuity(c):
    """Solo lo que no puede fallar (V1, V2); V3 es débil y se informa aparte."""
    return [v for v in vacuity_all(c) if v["kind"] != "V3"]

def weak(c):
    return [v for v in vacuity_all(c) if v["kind"] == "V3"]

def vacuity_scan(root):
    findings = []
    if not os.path.isdir(os.path.join(root, "tests")):
        raise FileNotFoundError(f"sin directorio tests/ en {root}")
    for dirpath, _, files in os.walk(os.path.join(root, "tests")):
        for f in sorted(files):
            if f.endswith(".bats"):
                p = os.path.join(dirpath, f)
                for v in vacuity(read_file(p)):
                    findings.append({"file": os.path.relpath(p, root), **v})
    findings.sort(key=lambda v: (v["file"], v["line"]))
    return {"count": len(findings), "findings": findings}

# SE-468 AC5: vacuidad de gates de workflow. El paso decisivo de un gate registrado en
# scripts/lib/workflow-gates.tsv (workflow, gate, paso, comprobador) debe existir, no estar
# enmascarado (|| true, continue-on-error, if: false) y su comprobador debe tener un .bats.
_RUN_MASK = re.compile(r"\|\|\s*(true|:|echo\b|exit\s+0)")

def _expr(v):
    """Devuelve (es_expresion, interior en minúsculas) de un valor escalar YAML ya parseado."""
    if isinstance(v, str):
        t = v.strip()
        m = re.fullmatch(r"\$\{\{(.*)\}\}", t, re.S)
        if m:
            return True, m.group(1).strip().lower()
        return False, t.lower()
    return False, v

def _coe_masked(v):
    """continue-on-error enmascara si su VALOR YAML es verdadero (bool, "true" en cualquier
    caja) o una expresión no resoluble estáticamente a falso (falla cerrado)."""
    if v is None:
        return False
    if isinstance(v, bool):
        return v
    isx, t = _expr(v)
    if isx:
        return t not in ("false", "!true", "0")
    return t == "true"

def _if_masked(v):
    """if enmascara si su VALOR YAML es falso (bool False, "false" en cualquier caja, ${{ false }})."""
    if v is None:
        return False
    if isinstance(v, bool):
        return v is False
    _, t = _expr(v)
    return t in ("false", "!true")

def _wf_load(text):
    """Parsea el workflow como YAML; devuelve (jobs, error). Un YAML ilegible falla cerrado."""
    try:
        import yaml
    except ImportError:
        return None, "PyYAML no disponible: no se puede analizar el workflow"
    try:
        doc = yaml.safe_load(text)
    except Exception as e:
        return None, f"workflow no parseable como YAML: {str(e).splitlines()[0] if str(e) else e}"
    jobs = doc.get("jobs") if isinstance(doc, dict) else None
    if not isinstance(jobs, dict):
        return None, "workflow sin jobs"
    return jobs, None

def _wf_steps(jobs, step_name):
    """[(job, step)] de los pasos cuyo name coincide."""
    out = []
    for job in jobs.values():
        if isinstance(job, dict) and isinstance(job.get("steps"), list):
            out += [(job, st) for st in job["steps"] if isinstance(st, dict) and str(st.get("name", "")).strip() == step_name]
    return out

def workflow_gates_scan(root, registry=None):
    reg = registry or os.path.join(root, "scripts", "lib", "workflow-gates.tsv")
    covered, findings = [], []
    # Fallo cerrado: un registro ausente o sin entradas no es cobertura correcta.
    # Ausente, ilegible o vacío son tres formas de «nada que comprobar»: todas son hallazgo W0.
    entries, why = [], "registro de gates sin entradas"
    if not os.path.isfile(reg):
        why = "registro de gates ausente"
    else:
        try:
            entries = [l for l in read_file(reg).splitlines() if l.strip() and not l.startswith("#")]
        except OSError as e:
            why = f"registro de gates ilegible ({e.strerror or type(e).__name__})"
    if not entries:
        findings.append({"workflow": "", "gate": "", "kind": "W0", "reason": f"{why}: {os.path.relpath(reg, root)}"})
        return {"covered": covered, "findings": findings}
    bats = ""
    for dp, _, fs in os.walk(os.path.join(root, "tests")):
        for f in fs:
            if f.endswith(".bats"):
                # Las líneas de comentario no ejercitan nada: no cuentan como mención.
                bats += "\n".join(l for l in read_file(os.path.join(dp, f)).splitlines()
                                  if not l.lstrip().startswith("#")) + "\n"
    for raw in read_file(reg).splitlines():
        if not raw.strip() or raw.startswith("#"):
            continue
        wf, gate, step, checker = (raw.split("\t") + [""] * 4)[:4]
        def bad(kind, why):
            findings.append({"workflow": wf, "gate": gate, "kind": kind, "reason": why})
        path = os.path.join(root, wf)
        if not os.path.isfile(path):
            bad("W1", "workflow inexistente"); continue
        text = read_file(path)
        m = re.search(r"^name:\s*(.+?)\s*$", text, re.M)
        if not m or m.group(1).strip("'\"") != gate:
            bad("W1", "el name: del workflow no es el gate registrado"); continue
        jobs, err = _wf_load(text)
        if err:
            bad("W1", err); continue
        match = _wf_steps(jobs, step)
        if len(match) != 1:
            bad("W1", f"paso decisivo «{step}» no encontrado una vez"); continue
        job, st = match[0]
        body = "\n".join(l for l in str(st.get("run", "")).splitlines() if not l.lstrip().startswith("#"))
        if _RUN_MASK.search(body) or _coe_masked(st.get("continue-on-error")) or _if_masked(st.get("if")):
            bad("W2", f"paso decisivo «{step}» enmascarado (|| true, continue-on-error o if: false)"); continue
        if _coe_masked(job.get("continue-on-error")) or _if_masked(job.get("if")):
            bad("W2", f"el job del paso decisivo «{step}» está enmascarado (continue-on-error o if: false a nivel de job)"); continue
        if checker not in body:
            bad("W2", f"paso decisivo «{step}» no invoca {checker}"); continue
        if not os.path.isfile(os.path.join(root, checker)):
            bad("W3", f"comprobador {checker} inexistente"); continue
        if os.path.basename(checker) not in bats:
            bad("W3", f"ningún .bats ejercita {checker}"); continue
        covered.append({"workflow": wf, "gate": gate})
    return {"covered": covered, "findings": findings}

def audit(test_file, root):
    c = read_file(test_file)
    target = find_target(test_file, root)
    today = date.today().isoformat()
    criteria = {
        "exists_executable": c1_exists(test_file), "safety_verification": c2_safety(c),
        "positive_cases": c3_positive(c), "negative_cases": c4_negative(c),
        "edge_cases": c5_edge(c), "isolation": c6_isolation(c),
        "coverage_breadth": c7_coverage(c, target), "spec_reference": c8_spec(c),
        "assertion_quality": c9_assertions(c),
    }
    total = sum(criteria.values())
    vac = vacuity(c)
    h = hashlib.sha256(f"{os.path.basename(test_file)}{total}{today}".encode()).hexdigest()[:8]
    return {
        "file": os.path.relpath(test_file, root),
        "target": os.path.relpath(target, root) if target else None,
        "test_count": len(get_tests(c)), "units_analyzed": units_analyzed(c), "criteria": criteria,
        "total": total, "certified": total >= 80 and not vac, "vacuity": vac, "weak": weak(c),
        "hash": h, "date": today,
    }

if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--vacuity-scan":
        try:
            print(json.dumps(vacuity_scan(sys.argv[2]), indent=2, ensure_ascii=False))
        except FileNotFoundError as e:
            print(json.dumps({"error": str(e)}))
            sys.exit(2)
        sys.exit(0)
    if len(sys.argv) in (3, 4) and sys.argv[1] == "--workflow-gates":
        res = workflow_gates_scan(sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else None)
        print(json.dumps(res, indent=2, ensure_ascii=False))
        sys.exit(3 if any(f["kind"] == "W0" for f in res["findings"]) else 0)
    if len(sys.argv) < 3:
        print(json.dumps({"error": "Usage: test-auditor-engine.py <file> <root>"}))
        sys.exit(1)
    print(json.dumps(audit(sys.argv[1], sys.argv[2]), indent=2))
