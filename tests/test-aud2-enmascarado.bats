#!/usr/bin/env bats
# test-aud2-enmascarado.bats — auditoría externa 2026-12-11 (enmascarado/anonimizado)
# Todo offline: demonio falso, datos sintéticos, directorios temporales, sin ~/.savia real.

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  T="$(mktemp -d)"
  export HOME="$T/home"
  mkdir -p "$HOME/.savia"
  echo "tok-sintetico" > "$HOME/.savia/shield-token"
}

teardown() {
  [[ -n "${FAKE_PID:-}" ]] && kill "$FAKE_PID" 2>/dev/null || true
  rm -r "$T"
}

# Demonio Shield falso: /mask devuelve el texto tal cual (nada reconocido);
# /scan devuelve el veredicto indicado en $1 (PII_DETECTED|CLEAN).
start_fake() {
  local verdict="$1"
  cat > "$T/fake.py" <<PY
import http.server, json, sys
V = "$verdict"
class H(http.server.BaseHTTPRequestHandler):
    def _r(self, d):
        b = json.dumps(d).encode(); self.send_response(200)
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self._r({"status": "ok"})
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0)); d = json.loads(self.rfile.read(n))
        if self.path == "/mask": self._r({"masked": d["text"], "changed": False})
        elif self.path == "/scan":
            self._r({"verdict": V, "entities": [{"type": "PERSON", "text": "x", "action": "BLOCK"}] if V != "CLEAN" else []})
        else: self._r({})
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
PY
  python3 "$T/fake.py" > "$T/port" &
  FAKE_PID=$!
  for _ in $(seq 50); do [[ -s "$T/port" ]] && break; sleep 0.1; done
  export SHIELD_URL="http://127.0.0.1:$(cat "$T/port")"
}

# --- P1-1: changed=false no es evidencia de seguridad ---

@test "masked-digest bloquea si el texto enmascarado aún tiene datos sensibles" {
  start_fake PII_DETECTED
  run bash -c "printf 'Maria Lopez maria.lopez@example.invalid' | bash '$REPO_ROOT/scripts/masked-digest.sh'"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Maria Lopez"* ]]
  [[ "$output" != *"maria.lopez@example.invalid"* ]]
}

@test "masked-digest entrega el texto si el escaneo posterior está limpio" {
  start_fake CLEAN
  run bash -c "printf 'sprint 25 cerrado' | bash '$REPO_ROOT/scripts/masked-digest.sh'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sprint 25 cerrado"* ]]
}

@test "daemon mask marca residuos sensibles (email) que no estaban en el mapa" {
  run python3 -I - "$REPO_ROOT/scripts/savia-shield-daemon.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("d", sys.argv[1]); d = importlib.util.module_from_spec(spec); spec.loader.exec_module(d)
d.mmap = {}; d.rmap = {}; d.ner = None
r = d.mask("escribe a maria.lopez@example.invalid hoy")
assert r["changed"] is False
assert r.get("safe") is False, r
PY
  [ "$status" -eq 0 ]
}

@test "daemon mask no es seguro si no puede verificar (sin NER)" {
  run python3 -I - "$REPO_ROOT/scripts/savia-shield-daemon.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("d", sys.argv[1]); d = importlib.util.module_from_spec(spec); spec.loader.exec_module(d)
d.mmap = {}; d.rmap = {}; d.ner = None
r = d.mask("texto cualquiera")
assert r.get("safe") is False, r
PY
  [ "$status" -eq 0 ]
}

# --- P1-2: unmask sin mapa no emite la entrada ---

@test "sovereignty-mask unmask sin mapa no escribe la entrada en stdout" {
  run bash -c "printf 'Texto Sintetico Secreto' | python3 '$REPO_ROOT/scripts/sovereignty-mask.py' unmask --map '$T/no-existe.json' 2>/dev/null"
  [ "$status" -eq 1 ]
  [[ "$output" != *"Texto Sintetico Secreto"* ]]
}

@test "sovereignty-mask pipe-unmask sin mapa no expone la entrada" {
  run bash -c "cd '$T' && printf 'Texto Sintetico Secreto' | CLAUDE_PROJECT_DIR='$T' bash '$REPO_ROOT/scripts/sovereignty-mask.sh' pipe-unmask 2>/dev/null"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Texto Sintetico Secreto"* ]]
}

# --- P1-3: escritura del mapa sin seguir symlinks ---

@test "mask-reversible no escribe el mapa a través de un symlink preplantado" {
  : > "$T/objetivo.txt"
  ln -s "$T/objetivo.txt" "$T/map.json.tmp"
  run bash -c "printf 'host 203.0.113.7 caido' | python3 '$REPO_ROOT/scripts/mask-reversible.py' mask --map '$T/map.json'"
  [ ! -s "$T/objetivo.txt" ]
  [ -f "$T/map.json" ] && [ ! -L "$T/map.json" ]
  [ "$(stat -c %a "$T/map.json")" = "600" ]
}

@test "sovereignty-mask mask no escribe el mapa a través de un symlink preplantado" {
  : > "$T/objetivo.txt"
  ln -s "$T/objetivo.txt" "$T/map.json.tmp"
  printf '# G\n\n## Personas\n- Maria Lopez\n' > "$T/GLOSSARY.md"
  run bash -c "printf 'Maria Lopez dijo' | python3 '$REPO_ROOT/scripts/sovereignty-mask.py' mask --map '$T/map.json' --glossary '$T/GLOSSARY.md'"
  [ ! -s "$T/objetivo.txt" ]
}

# --- P2: anonimizadores ---

@test "twin-anonymize sustituye rutas de otro checkout con espacios" {
  mkdir -p "$T/root/projects/demo"
  cat > "$T/root/projects/demo/twin.md" <<'MD'
twin_id: "demo"
ref: /home/persona/Proyecto Secreto/docs/confidencial.md
MD
  run env TWIN_ROOT_DIR="$T/root" bash "$REPO_ROOT/scripts/twin-anonymize.sh" demo --out "$T/out.md"
  [ "$status" -eq 0 ]
  ! grep -q 'Proyecto Secreto' "$T/out.md"
  ! grep -q '/home/persona' "$T/out.md"
}

@test "code-twin-anonymize anonimiza json" {
  mkdir -p "$T/src"
  printf '{"project":"Acme","path":"/home/persona/acme/src/x.cs"}\n' > "$T/src/metadata.json"
  echo Acme > "$T/names.txt"
  run bash "$REPO_ROOT/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/names.txt"
  [ "$status" -eq 0 ]
  ! grep -qi 'acme' "$T/out/metadata.json"
  ! grep -q '/home/persona' "$T/out/metadata.json"
}

@test "code-twin-anonymize falla ante formatos no admitidos y no los copia" {
  mkdir -p "$T/src"
  printf '\x00\x01binario' > "$T/src/datos.bin"
  run bash "$REPO_ROOT/scripts/code-twin-anonymize.sh" "$T/src" "$T/out"
  [ "$status" -eq 2 ]
  [ ! -e "$T/out/datos.bin" ]
}

# --- Ronda 1 de revisión: P1-1 los sustitutos del propio mapa no son fuga ---

# NER simulado: marca PERSON 0,85 cada nombre de la lista, como haría spaCy.
ner_sim_py() {
  cat <<'PY'
import importlib.util, sys, types
spec = importlib.util.spec_from_file_location("d", sys.argv[1]); d = importlib.util.module_from_spec(spec); spec.loader.exec_module(d)
NAMES = ["Alice Chen", "Pedro Gomez"]
class R:
    def __init__(s, a, b): s.start, s.end, s.entity_type, s.score = a, b, "PERSON", 0.85
class FakeNer:
    def analyze(self, text, language, score_threshold):
        out = []
        for n in NAMES:
            i = text.find(n)
            if i >= 0: out.append(R(i, i + len(n)))
        return out
d.ner = FakeNer()
d.mmap = {"Maria Lopez": "Alice Chen"}; d.rmap = {"Alice Chen": "Maria Lopez"}
PY
}

@test "daemon mask: el sustituto del mapa no cuenta como residuo y safe es True" {
  { ner_sim_py; cat <<'PY'
r = d.mask("Maria Lopez cerró el sprint")
assert r["masked"] == "Alice Chen cerró el sprint", r
assert r["changed"] is True
assert r["residual"] == [], r
assert r["safe"] is True, r
PY
  } > "$T/t1.py"
  run python3 -I "$T/t1.py" "$REPO_ROOT/scripts/savia-shield-daemon.py"
  [ "$status" -eq 0 ]
}

@test "daemon mask: un nombre real fuera del mapa sigue siendo residuo y safe es False" {
  { ner_sim_py; cat <<'PY'
r = d.mask("Maria Lopez habló con Pedro Gomez ayer")
assert "Pedro Gomez" in r["masked"], r
assert r["residual"] == ["PERSON"], r
assert r["safe"] is False, r
PY
  } > "$T/t2.py"
  run python3 -I "$T/t2.py" "$REPO_ROOT/scripts/savia-shield-daemon.py"
  [ "$status" -eq 0 ]
}

# --- Ronda 3 (rediseño): la exclusión es por igualdad exacta y solo para tipos del NER ---

@test "daemon mask: un nombre real que es parte de un sustituto (Alice) sigue siendo residuo" {
  { ner_sim_py; cat <<'PY'
NAMES[:] = ["Alice Chen", "Alice"]
r = d.mask("Maria Lopez y Alice firmaron")
assert r["masked"] == "Alice Chen y Alice firmaron", r
assert r["safe"] is False, r
assert r["residual"] == ["PERSON"], r
PY
  } > "$T/t3.py"
  run python3 -I "$T/t3.py" "$REPO_ROOT/scripts/savia-shield-daemon.py"
  [ "$status" -eq 0 ]
}

# El filtro -1 de scan() descarta tokens alfanuméricos de <=4 caracteres, así que
# "Chen" nunca llega como entidad; se prueba el mismo hueco con un apellido largo.
@test "daemon mask: un apellido real que es parte de un sustituto (Martinez) sigue siendo residuo" {
  { ner_sim_py; cat <<'PY'
NAMES[:] = ["Bob Martinez", "Martinez,"]
d.mmap = {"Pedro Gomez": "Bob Martinez"}; d.rmap = {"Bob Martinez": "Pedro Gomez"}
class N2:
    def analyze(self, text, language, score_threshold):
        i = text.find("con Martinez") + 4
        return [R(0, len("Bob Martinez")), R(i, i + len("Martinez"))]
d.ner = N2()
r = d.mask("Pedro Gomez habló con Martinez, el proveedor")
assert r["masked"] == "Bob Martinez habló con Martinez, el proveedor", r
assert r["safe"] is False, r
assert r["residual"] == ["PERSON"], r
PY
  } > "$T/t4.py"
  run python3 -I "$T/t4.py" "$REPO_ROOT/scripts/savia-shield-daemon.py"
  [ "$status" -eq 0 ]
}

@test "daemon mask: un hallazgo no NER cuyo texto coincide con un sustituto no se descarta" {
  { ner_sim_py; cat <<'PY'
d.scan = lambda text: {"entities": [
    {"type": "CREDENTIAL", "text": "Alice Chen", "action": "BLOCK"}]}
r = d.mask("Maria Lopez cerró el sprint")
assert r["safe"] is False, r
assert r["residual"] == ["CREDENTIAL"], r
PY
  } > "$T/t5.py"
  run python3 -I "$T/t5.py" "$REPO_ROOT/scripts/savia-shield-daemon.py"
  [ "$status" -eq 0 ]
}
