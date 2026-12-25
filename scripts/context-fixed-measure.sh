#!/usr/bin/env bash
# context-fixed-measure.sh — SE-511 S1: mide el contexto fijo que viaja en cada turno.
#
# Modos (uno por ejecución):
#   --versioned   CLAUDE.md + @imports recursivos versionados. Idéntico en CI y en cualquier máquina.
#   --hooks       additionalContext/stdout de TODOS los hooks de SessionStart y UserPromptSubmit,
#                 ejecutados con la fixture tests/fixtures/context-fixed/turn.json, HOME vacío y
#                 entorno mínimo, en un worktree desechable de HEAD (detached) más los cambios
#                 versionables sin commit. Así la cifra no depende de la rama ni de ficheros locales
#                 y los efectos de los hooks no tocan la raíz. Cada hook corre en su grupo de procesos
#                 y se espera a sus procesos en segundo plano. Se corre dos veces; si difiere, error.
#                 El reloj NO se fija: un hook que dependa de la fecha puede cambiar de un día a otro.
#   --local       versionado + ficheros locales gitignored (perfil activo, memoria externa).
#                 Solo cifras por pieza: ni rutas ni contenido. Aviso (sin gate) por encima de 6000.
#   --frontends   los dos frontends en una ejecución (Claude Code: CLAUDE.md; OpenCode: instructions de
#                 opencode.json), con desglose por fichero, subtotal versionado y TOTAL por frontend.
#                 Suma lo local con etiqueta (perfil-activo, memoria-externa) y lo de usuario fuera del
#                 repo: claude-md-usuario y memoria-frontend (las 200 primeras líneas del MEMORY.md de
#                 la memoria auto de Claude Code) en claude; en claude también `.claude/rules/**/*.md`
#                 (los que declaran `paths:` son condicionales: no cuentan y se declaran) y CLAUDE.local.md; agents-md-usuario en opencode. Dos métodos:
#                 caracteres / 4 y el proxy calibrado caracteres / 2,2 (error −3,0 %..+5,1 % frente al
#                 proveedor). Sin gate: la parte local cambia por máquina.
#   --first-turn  tokens reales del primer turno de las últimas sesiones de Claude Code (contadores de
#                 uso), por modelo y por componente. Solo lee transcripciones locales: ni contenido, ni
#                 rutas, ni identificadores. `--last N` (40), `--all-projects`, `--json`.
#                 El reparto por pieza es orientativo y puede desviarse casi el doble: para decidir un recorte,
#                 medir el total con y sin él. Separa además, para la memoria externa, aprobación del
#                 @import, prueba de carga en la transcripción y «sin dato».
#                 Método en scripts/lib/context_first_turn.py. Sin gate.
# Opciones:
#   --entry claude|opencode   punto de entrada. Por defecto claude. opencode mide los ficheros de
#                 `instructions` de opencode.json (lo que OpenCode carga) con sus @imports como cota
#                 superior; un glob en la lista es error (fail-closed).
#   --check       compara con .ci-baseline/context-fixed-*.count; falla (exit 1) si la cifra sube.
#                 Solo con --versioned (entry claude) o --hooks; en otra combinación sale con 2.
#   --json        salida JSON pura en stdout (veredicto del trinquete y avisos en el JSON y en stderr).
#
# Imports: `@ruta` se resuelve relativo a la RAÍZ (no al fichero importador), igual en todos los
# niveles; es la convención del repo. `~` no se expande. Una ruta absoluta o con `..` que salga de la
# raíz es error. --versioned no lee ni recorre ficheros gitignored: la cifra no depende de la máquina.
#
# Método de tokens: caracteres / 4 (el de scripts/token-estimator.sh), entero hacia abajo, sobre el total.
# Fail-closed: un @import inexistente (y no gitignored), un ciclo, un fichero ilegible, un hook que
# sale con código != 0 o un hook no determinista salen con exit 1; nunca se imprime un total parcial.
# --hooks exige git y un commit en la raíz; registra el worktree temporal y lo retira al terminar.
#
# Env: CONTEXT_FIXED_ROOT (raíz a medir), CI_BASELINE_DIR (baselines), CONTEXT_FIXED_FIXTURE.
# Exit: 0 OK · 1 fallo de medición o regresión del trinquete · 2 uso.
set -uo pipefail

ROOT="${CONTEXT_FIXED_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
BASELINE_DIR="${CI_BASELINE_DIR:-$ROOT/.ci-baseline}"
FIXTURE="${CONTEXT_FIXED_FIXTURE:-$ROOT/tests/fixtures/context-fixed/turn.json}"

# --first-turn tiene sus propias opciones: se delega entero.
if [[ " $* " == *" --first-turn "* ]]; then
  args=()
  for a in "$@"; do [[ "$a" == --first-turn ]] || args+=("$a"); done
  command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 no disponible" >&2; exit 1; }
  exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/lib/context_first_turn.py" --root "$ROOT" "${args[@]}"
fi

MODE=""; ENTRY="claude"; ENTRY_SET=0; CHECK=0; JSON=0
usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --versioned|--hooks|--local|--gates|--frontends) [[ -n "$MODE" ]] && { echo "ERROR: un solo modo por ejecución" >&2; exit 2; }; MODE="${1#--}"; shift ;;
    --entry) ENTRY_SET=1; ENTRY="${2:-}"; [[ "$ENTRY" == claude || "$ENTRY" == opencode ]] || { echo "ERROR: --entry claude|opencode" >&2; exit 2; }; shift 2 ;;
    --check) CHECK=1; shift ;;
    --json) JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: opción desconocida: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$MODE" ]] || { echo "ERROR: falta modo (--versioned|--hooks|--local|--gates|--frontends)" >&2; usage >&2; exit 2; }
[[ "$MODE" == frontends && $ENTRY_SET -eq 1 ]] && { echo "ERROR: --frontends mide los dos puntos de entrada; sin --entry" >&2; exit 2; }
if [[ $CHECK -eq 1 ]] && ! [[ "$MODE" == hooks || ( "$MODE" == versioned && "$ENTRY" == claude ) ]]; then
  echo "ERROR: --check solo existe para --versioned (entry claude) y --hooks: no hay baseline para --$MODE --entry $ENTRY" >&2; exit 2
fi
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 no disponible" >&2; exit 1; }

export ROOT BASELINE_DIR FIXTURE MODE ENTRY CHECK JSON
exec python3 -I - <<'PY'
import json, os, re, shutil, signal, subprocess, sys, tempfile, time

ROOT = os.environ["ROOT"]; BASE = os.environ["BASELINE_DIR"]; FIX = os.environ["FIXTURE"]
MODE = os.environ["MODE"]; ENTRY = os.environ["ENTRY"]; CHECK = os.environ["CHECK"] == "1"
AS_JSON = os.environ["JSON"] == "1"
LOCAL_WARN = 6000

def die(msg):
    print("ERROR: " + msg, file=sys.stderr); sys.exit(1)

def tok(chars): return chars // 4

def _check_ignore(rel):
    return subprocess.run(["git", "-C", ROOT, "check-ignore", "-q", "--", rel],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode

def is_ignored(rel):
    rc = _check_ignore(rel)
    if rc != 128: return rc == 0
    # 128: git no evalúa rutas «detrás de un enlace simbólico» (p. ej. .claude/external-memory/auto ->
    # ~/.savia-memory/auto). La ruta está ignorada si lo está alguno de sus directorios padre.
    parts = os.path.normpath(rel).split(os.sep)
    return any(_check_ignore(os.path.join(*parts[:i])) == 0 for i in range(1, len(parts)))

# `@ruta` fuera de bloques de código y de código en línea; exige `/` o extensión para no confundir
# con prosa como «@imports».
IMPORT = re.compile(r'(?:(?<=\s)|^)@([\w./~-]+)')
def imports_of(text):
    out, fence = [], False
    for line in text.splitlines():
        if line.lstrip().startswith("```"):
            fence = not fence; continue
        if fence: continue
        line = re.sub(r'`[^`]*`', '', line)
        for m in IMPORT.finditer(line):
            p = m.group(1).rstrip(".,;:")
            if "/" in p or re.search(r'\.\w{1,5}$', p): out.append(p)
    return out

def read(path, hidden=False):
    try:
        with open(path, "rb") as f: raw = f.read()
        return raw, raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as e:
        die("fichero ilegible: %s (%s)" % (LOCAL_LABEL if hidden else os.path.relpath(path, ROOT),
                                          type(e).__name__))

def inside_root(path):
    root = os.path.normpath(ROOT)
    return path == root or path.startswith(root + os.sep)

LOCAL_LABEL = "<fichero local>"
def resolve(entry_rel):
    """Devuelve (versionadas, locales_presentes, locales_ausentes). Ciclo o import roto -> die().
    En --versioned los ficheros gitignored no se leen ni se recorren. Los mensajes de error nunca
    nombran un fichero local ni lo que importa un fichero local."""
    versioned, local, absent, seen = [], [], 0, set()
    def name(rel, is_local): return LOCAL_LABEL if is_local else rel
    def walk(rel, stack, from_local):
        nonlocal absent
        path = os.path.normpath(os.path.join(ROOT, rel))
        if os.path.isabs(rel) or not inside_root(path):
            die("@import fuera de la raíz: " + name(rel, from_local))
        ignored = is_ignored(rel)
        hidden = from_local or ignored
        real = os.path.realpath(path)
        if not ignored and os.path.exists(path) and not inside_root(real):
            die("@import versionado que sale de la raíz (enlace): " + name(rel, from_local))
        if real in [r for r, _ in stack]:
            chain = [name(r, h) for _, (r, h) in stack] + [name(rel, hidden)]
            die("ciclo de @imports: " + " -> ".join(chain))
        if not os.path.exists(path):
            if ignored: absent += 1; return
            die("@import a fichero inexistente: " + name(rel, from_local))
        if ignored and MODE == "versioned": return
        if real in seen: return
        seen.add(real)
        raw, text = read(path, hidden)
        (local if ignored else versioned).append((rel, len(raw), len(text)))
        for imp in imports_of(text):
            walk(os.path.normpath(imp), stack + [(real, (rel, hidden))], hidden)
    walk(entry_rel, [], False)
    return versioned, local, absent

def entries(entry=None):
    if (entry or ENTRY) == "claude": return ["CLAUDE.md"]
    # OpenCode carga como instrucciones la lista `instructions` de opencode.json (no .opencode/CLAUDE.md).
    try:
        with open(os.path.join(ROOT, "opencode.json"), encoding="utf-8") as f: ins = json.load(f)["instructions"]
        if not isinstance(ins, list) or not all(isinstance(x, str) for x in ins): raise TypeError
    except (OSError, KeyError, ValueError, TypeError) as e:
        die("opencode.json sin lista `instructions` legible: " + type(e).__name__)
    if any(re.search(r'[*?\[{]', x) for x in ins): die("glob en instructions de opencode.json: no soportado")
    return [os.path.normpath(x) for x in ins]

def claude_extra_entries():
    """Lo que Claude Code carga en cada turno sin @import: todo .claude/rules/**/*.md (salvo los que declaran
    `paths:` en su frontmatter, que son condicionales) y CLAUDE.local.md. Devuelve (entradas, condicionales)."""
    out, cond = [], 0
    base = os.path.join(ROOT, ".claude", "rules")
    for dp, dn, fn in os.walk(base):
        dn.sort()
        for f in sorted(fn):
            if not f.endswith(".md"): continue
            path = os.path.join(dp, f)
            try:
                with open(path, encoding="utf-8") as fh: head = fh.read()
            except (OSError, UnicodeDecodeError): die("fichero ilegible: <fichero local>" if is_ignored(os.path.relpath(path, ROOT)) else "fichero ilegible: " + os.path.relpath(path, ROOT))
            m = re.match(r'---\r?\n(.*?)\r?\n---', head, re.S)
            if m and re.search(r'^paths\s*:', m.group(1), re.M): cond += 1; continue
            out.append(os.path.relpath(path, ROOT))
    if os.path.isfile(os.path.join(ROOT, "CLAUDE.local.md")): out.append("CLAUDE.local.md")
    return out, cond

def measure_files(entry=None, extra=()):
    v, l, a = [], [], 0
    seen = set()
    for e in list(entries(entry)) + list(extra):
        if not os.path.exists(os.path.join(ROOT, e)) and not is_ignored(e): die("entrada ausente: " + e)
        vv, ll, aa = resolve(e)
        for x in vv:
            if x[0] not in seen: seen.add(x[0]); v.append(x)
        for x in ll:
            if x[0] not in seen: seen.add(x[0]); l.append(x)
        a += aa
    return v, l, a

# --- frontends: piezas por frontend, también las de fuera del repo ------------
# Proxy calibrado: caracteres / 2,2, entero hacia arriba. Calibrado con los recuentos del proveedor
# (Haiku, claude -p, mediana − vacío) de tests/evals/se511-d4/results/tokcount-AC3-20261128.json:
# error −3,0 % a +5,1 % en 5 textos del repo; caracteres / 4 infra-cuenta un 44-47 %.
CAL_CHARS_PER_TOKEN = 2.2
def tokcal(chars): return -(-chars * 10 // 22)
LOCAL_LABELS = {".claude/profiles/active-user.md": "perfil-activo",
                ".claude/external-memory/auto/MEMORY.md": "memoria-externa",
                "CLAUDE.local.md": "claude-local", ".claude/rules/pm-config.local.md": "regla-local"}
CC_MEMORY_LINES = 200   # Claude Code carga las 200 primeras líneas de MEMORY.md

def project_root_for_memory():
    """Claude Code guarda la memoria auto por proyecto git: los worktrees comparten la del checkout
    principal (directorio padre del git common dir)."""
    r = subprocess.run(["git", "-C", ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                       capture_output=True, text=True)
    if r.returncode == 0 and r.stdout.strip():
        return os.path.realpath(os.path.dirname(r.stdout.strip()))
    return os.path.realpath(ROOT)

def user_piece(label, path, max_lines=None, no_imports=True):
    """Fichero de usuario fuera del repo: (label, bytes, chars) o None si no existe. Sin ruta en errores."""
    if not os.path.isfile(path): return None
    raw, text = read(path, hidden=True)
    if max_lines is not None:
        text = "".join(text.splitlines(keepends=True)[:max_lines]); raw = text.encode()
    if no_imports and imports_of(text):
        die("%s con @imports: no se resuelven y se infra-contaría; medición no válida" % label)
    return (label, len(raw), len(text))

def user_pieces(entry):
    home = os.environ.get("HOME", "")
    if not home: return []
    if entry == "claude":
        slug = re.sub(r'[^A-Za-z0-9]', '-', project_root_for_memory())
        got = [user_piece("claude-md-usuario", os.path.join(home, ".claude", "CLAUDE.md")),
               user_piece("memoria-frontend", os.path.join(home, ".claude", "projects", slug, "memory", "MEMORY.md"),
                          max_lines=CC_MEMORY_LINES, no_imports=False)]
    else:
        got = [user_piece("agents-md-usuario", os.path.join(home, ".config", "opencode", "AGENTS.md"))]
    return [g for g in got if g]

def measure_frontend(entry):
    extra, cond = claude_extra_entries() if entry == "claude" else ([], 0)
    v, l, absent = measure_files(entry, extra)
    pieces = [(rel, b, c, "versionado") for rel, b, c in v]
    pieces += [(LOCAL_LABELS.get(rel, "local-%d" % (i + 1)), b, c, "local") for i, (rel, b, c) in enumerate(l)]
    pieces += [(lab, b, c, "local") for lab, b, c in user_pieces(entry)]
    vc = sum(p[2] for p in pieces if p[3] == "versionado"); tc = sum(p[2] for p in pieces)
    return dict(pieces=[dict(name=p[0], bytes=p[1], chars=p[2], tokens=tok(p[2]), tokens_calibrated=tokcal(p[2]),
                             kind=p[3]) for p in pieces],
                bytes=sum(p[1] for p in pieces), chars=tc, tokens=tok(tc), tokens_calibrated=tokcal(tc),
                versioned_chars=vc, versioned_tokens=tok(vc), versioned_tokens_calibrated=tokcal(vc),
                local_absent=absent, conditional_rules=cond)

# --- hooks -----------------------------------------------------------------
# Todos los hooks registrados se miden (sin exclusiones): corren en una copia desechable, así que los
# que escriben en el repo no tocan ROOT.
def hook_commands():
    try:
        with open(os.path.join(ROOT, ".claude/settings.json"), encoding="utf-8") as f: s = json.load(f)
        res = []
        for ev in ("SessionStart", "UserPromptSubmit"):
            for g in s["hooks"][ev]:
                for h in g["hooks"]:
                    if h.get("type", "command") == "command": res.append((ev, h["command"], h.get("timeout")))
        return res
    except (OSError, KeyError, ValueError, TypeError) as e:
        die("no se pudo leer .claude/settings.json: " + type(e).__name__)

def git_z(*args):
    r = subprocess.run(["git", "-C", ROOT] + list(args), capture_output=True)
    if r.returncode: die("--hooks necesita que la raíz sea un repositorio git con al menos un commit")
    return [x for x in r.stdout.decode("utf-8", "surrogateescape").split("\0") if x]

def make_sandbox():
    """Copia desechable de la raíz: worktree de HEAD en modo detached más los cambios versionables
    sin commit (modificados, borrados y nuevos no ignorados). Sin ficheros gitignored ni rama: la cifra
    no depende de la máquina, de la rama ni del estado local, y los efectos de los hooks no tocan ROOT."""
    git_z("rev-parse", "-z", "--verify", "HEAD^{commit}")
    changed = git_z("diff", "-z", "--name-only", "HEAD") + git_z("ls-files", "-z", "--others", "--exclude-standard")
    tmp = tempfile.mkdtemp(prefix="context-fixed-")
    wt = os.path.join(tmp, "wt")   # el padre (tmp) está vacío: nada «hermano» del repo se cuela
    r = subprocess.run(["git", "-C", ROOT, "worktree", "add", "-q", "--detach", wt, "HEAD"], capture_output=True)
    if r.returncode:
        shutil.rmtree(tmp, ignore_errors=True); die("no se pudo crear el worktree desechable para --hooks")
    for rel in changed:
        src, dst = os.path.join(ROOT, rel), os.path.join(wt, rel)
        if os.path.islink(dst) or os.path.isfile(dst): os.unlink(dst)   # borrado o reemplazado
        if os.path.islink(src): os.symlink(os.readlink(src), dst)
        elif os.path.isfile(src):
            os.makedirs(os.path.dirname(dst), exist_ok=True); shutil.copy2(src, dst)
    return tmp, wt

def drop_sandbox(tmp, wt):
    subprocess.run(["git", "-C", ROOT, "worktree", "remove", "--force", wt], capture_output=True)
    shutil.rmtree(tmp, ignore_errors=True)
    subprocess.run(["git", "-C", ROOT, "worktree", "prune"], capture_output=True)

def wait_group(pgid, secs=10):
    """Espera a los procesos en segundo plano que deja el hook (mismo grupo); los mata al agotar el plazo."""
    end = time.time() + secs
    while time.time() < end:
        try: os.killpg(pgid, 0)
        except ProcessLookupError: return
        time.sleep(0.05)
    try: os.killpg(pgid, signal.SIGKILL)
    except ProcessLookupError: pass

def run_hooks_once(wt):
    try:
        with open(FIX, "rb") as f: stdin = f.read()
        json.loads(stdin)
    except (OSError, ValueError): die("fixture ausente o inválida: " + os.path.relpath(FIX, ROOT))
    rows = []
    for i, (ev, cmd, to) in enumerate(hook_commands()):
        with tempfile.TemporaryDirectory() as home:
            env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "TZ": "UTC",
                   "LC_ALL": "C.UTF-8", "CLAUDE_PROJECT_DIR": wt, "no_proxy": "*"}
            p = subprocess.Popen(["bash", "-c", cmd], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, env=env, cwd=wt, start_new_session=True)
            try:
                out_b, _ = p.communicate(stdin, timeout=min(30, max(5, (to or 10) if (to or 10) < 100 else 30)))
            except subprocess.TimeoutExpired:
                wait_group(p.pid, 0); p.communicate()
                die("hook sin respuesta a tiempo: #%d %s" % (i, ev))
            wait_group(p.pid)
        r = subprocess.CompletedProcess(p.args, p.returncode, out_b, b"")
        if r.returncode != 0:
            die("hook #%d %s salió con código %d: la medición no vale (corrige o excluye el hook con motivo)"
                % (i, ev, r.returncode))
        out = r.stdout.decode("utf-8", "replace")
        ctx = out
        try:
            j = json.loads(out)
            ctx = j.get("hookSpecificOutput", {}).get("additionalContext", "") if isinstance(j, dict) else out
        except ValueError: pass
        rows.append((i, ev, "medido", len(ctx.encode()), len(ctx)))
    return rows

# --- salida ----------------------------------------------------------------
def baseline(name):
    p = os.path.join(BASE, name)
    try:
        with open(p) as f: return int(f.read().strip())
    except (OSError, ValueError): die("baseline ausente o ilegible: " + name)

MSG_OUT = sys.stderr if AS_JSON else sys.stdout   # --json: stdout solo lleva el JSON
def ratchet(label, current, name):
    b = baseline(name)
    ok = current <= b
    msg = ("OK: %s %d tokens <= baseline %d%s" % (label, current, b, " (baseline holgado, bájalo)" if current < b else "")
           if ok else "FAIL: %s %d tokens > baseline %d (%s)" % (label, current, b, name))
    print(msg, file=MSG_OUT)
    result["check"] = {"baseline": b, "ok": ok, "message": msg}
    return ok

result = {"mode": MODE, "entry": ENTRY}
ok = True
if MODE in ("versioned", "local"):
    v, l, absent = measure_files()
    pieces = [(rel, b, c, "versionado") for rel, b, c in v]
    if MODE == "local":
        # Sin rutas ni contenido: etiqueta genérica por pieza.
        pieces += [("local-%d" % (i + 1), b, c, "local") for i, (rel, b, c) in enumerate(l)]
    tb = sum(p[1] for p in pieces); tc = sum(p[2] for p in pieces)
    result.update(pieces=[dict(name=p[0], bytes=p[1], chars=p[2], tokens=tok(p[2]), kind=p[3]) for p in pieces],
                  bytes=tb, chars=tc, tokens=tok(tc), local_absent=absent if MODE == "local" else None)
    if not AS_JSON:
        print("# context-fixed (%s, entry=%s)" % (MODE, ENTRY))
        print("%-52s %8s %8s %7s" % ("pieza", "bytes", "chars", "tokens"))
        for p in pieces: print("%-52s %8d %8d %7d" % (p[0], p[1], p[2], tok(p[2])))
        print("%-52s %8d %8d %7d" % ("TOTAL", tb, tc, tok(tc)))
        if MODE == "local" and absent: print("locales ausentes (gitignored, no cuentan): %d" % absent)
    if MODE == "local" and tok(tc) > LOCAL_WARN:
        result["warning"] = "AVISO: contexto local %d tokens > %d (sin gate)" % (tok(tc), LOCAL_WARN)
        print(result["warning"], file=MSG_OUT)
    if CHECK:   # la combinación ya se validó en bash (solo versioned + claude llega aquí)
        ok = ratchet("versionado", tok(tc), "context-fixed-tokens.count")
elif MODE == "frontends":
    fr = {e: measure_frontend(e) for e in ("claude", "opencode")}   # todo medido antes de imprimir nada
    result = {"mode": MODE, "frontends": fr, "tokenizer": {
        "default": "caracteres / 4, entero hacia abajo (scripts/token-estimator.sh)",
        "calibrated": {"chars_per_token": CAL_CHARS_PER_TOKEN, "rounding": "ceil",
                       "error_vs_provider_pct": [-3.0, 5.1],
                       "source": "tests/evals/se511-d4/results/tokcount-AC3-20261128.json"}}}
    if not AS_JSON:
        print("# context-fixed (frontends; tokens = caracteres/4 · cal = caracteres/%.1f, error -3,0 %%..+5,1 %%)"
              % CAL_CHARS_PER_TOKEN)
        for e, f in fr.items():
            print("## %s" % e)
            print("%-52s %-10s %8s %8s %7s %7s" % ("pieza", "tipo", "bytes", "chars", "tokens", "cal"))
            for p in f["pieces"]:
                print("%-52s %-10s %8d %8d %7d %7d" % (p["name"], p["kind"], p["bytes"], p["chars"], p["tokens"],
                                                       p["tokens_calibrated"]))
            print("%-52s %-10s %8s %8d %7d %7d" % ("versionado " + e, "", "", f["versioned_chars"],
                                                   f["versioned_tokens"], f["versioned_tokens_calibrated"]))
            print("%-52s %-10s %8d %8d %7d %7d" % ("TOTAL " + e, "", f["bytes"], f["chars"], f["tokens"],
                                                   f["tokens_calibrated"]))
            if f["conditional_rules"]: print("reglas condicionales (paths:), no cuentan: %d" % f["conditional_rules"])
            if f["local_absent"]: print("locales ausentes (gitignored, no cuentan): %d" % f["local_absent"])
elif MODE == "gates":
    table = os.path.join(ROOT, "docs/rules/domain/savia-core-gates.tsv")
    if not os.path.isfile(table): die("falta docs/rules/domain/savia-core-gates.tsv")
    rows = [l.rstrip("\n").split("\t") for l in open(table, encoding="utf-8")
            if l.strip() and not l.startswith("#")]
    if not rows: die("tabla de gates vacía: ninguna regla puede salir del texto fijo sin gate")
    try:
        settings = json.load(open(os.path.join(ROOT, ".claude/settings.json"), encoding="utf-8"))
    except Exception as e:
        die("settings.json ilegible: %s" % type(e).__name__)
    fails = []; out = []
    def covers(matcher, tool):
        """¿El matcher del registro alcanza a la herramienta? `*` en la tabla exige todas."""
        if matcher in (None, "", "*", ".*"): return True
        if tool == "*": return False
        try: return re.fullmatch(matcher, tool) is not None
        except (re.error, TypeError): return False
    for r in rows:
        if len(r) != 4: die("fila mal formada en savia-core-gates.tsv: %r" % "\t".join(r))
        rule, hook, event, tool = r
        path = os.path.join(ROOT, ".claude/hooks", hook)
        why = []
        if "/" in hook or not os.path.isfile(path): why.append("hook ausente")
        elif not os.access(path, os.X_OK): why.append("hook no ejecutable")
        regs = [(m.get("matcher"), h) for m in settings.get("hooks", {}).get(event, []) for h in m.get("hooks", [])
                if re.search(r"/hooks/%s\b" % re.escape(hook), h.get("command", ""))]
        # Basta un registro que de verdad bloquee; si ninguno vale, se dice por qué no vale cada uno.
        # La orden debe ser el hook y nada más: `|| true`, una tubería o `;` se comen el exit 2.
        plain = r'(?:bash\s+)?"?\$\{?CLAUDE_PROJECT_DIR\}?"?/\.(?:claude|opencode)/hooks/%s"?' % re.escape(hook)
        bad_regs = []
        for matcher, h in regs:
            bad_reg = []
            if not covers(matcher, tool): bad_reg.append("matcher %r no cubre %s" % (matcher, tool))
            if h.get("type", "command") != "command" or not re.fullmatch(plain, h.get("command", "").strip()):
                bad_reg.append("orden alterada")
            if h.get("async"): bad_reg.append("async (no puede bloquear)")
            if h.get("if"): bad_reg.append("condicional (if)")
            if not bad_reg: break
            bad_regs += bad_reg
        else:
            why += sorted(set(bad_regs)) or ["no registrado en %s" % event]
        if settings.get("disableAllHooks"): why.append("disableAllHooks")
        if os.path.isfile(path):
            tiers = re.findall(r'profile_gate\s+"?(\w+)', open(path, encoding="utf-8", errors="replace").read())
            bad = sorted(set(t for t in tiers if t != "security"))
            if bad: why.append("profile_gate %s: lo salta algún perfil" % ",".join(bad))
        out.append(dict(rule=rule, hook=hook, event=event, status="FAIL" if why else "OK", why=why))
        if why: fails.append(rule)
    result.update(gates=out)
    if not AS_JSON:
        print("# context-fixed (gates: reglas sostenidas por hook, SE-511 D5)")
        for g in out:
            print("%-4s %-28s %-28s %-12s %s" % (g["status"], g["rule"], g["hook"], g["event"], "; ".join(g["why"])))
    if fails:
        print("FAIL: %d regla(s) sin gate válido: %s" % (len(fails), ", ".join(fails)), file=sys.stderr); ok = False
    else:
        print("OK: %d gates con hook registrado que corre en todos los perfiles" % len(out), file=MSG_OUT)
elif MODE == "hooks":
    tmp, wt = make_sandbox()
    try:
        a = run_hooks_once(wt); b = run_hooks_once(wt)
    finally:
        drop_sandbox(tmp, wt)
    if [(x[2], x[3], x[4]) for x in a] != [(x[2], x[3], x[4]) for x in b]:
        die("--hooks no determinista: dos ejecuciones difieren (%s vs %s caracteres); corrige o excluye el hook con motivo"
            % (sum(x[4] for x in a), sum(x[4] for x in b)))
    tb = sum(x[3] for x in a); tc = sum(x[4] for x in a)
    result.update(hooks=[dict(index=x[0], event=x[1], status=x[2], bytes=x[3], chars=x[4], tokens=tok(x[4])) for x in a],
                  bytes=tb, chars=tc, tokens=tok(tc))
    if not AS_JSON:
        print("# context-fixed (hooks, fixture fija, 2 ejecuciones idénticas)")
        print("%-4s %-18s %-9s %8s %8s" % ("#", "evento", "estado", "bytes", "chars"))
        for x in a: print("%-4d %-18s %-9s %8d %8d" % (x[0], x[1], x[2], x[3], x[4]))
        print("TOTAL bytes=%d chars=%d tokens=%d" % (tb, tc, tok(tc)))
    if CHECK:
        ok = ratchet("hooks", tok(tc), "context-fixed-hooks-tokens.count")
if AS_JSON: print(json.dumps(result, ensure_ascii=False, indent=1))
sys.exit(0 if ok else 1)
PY
