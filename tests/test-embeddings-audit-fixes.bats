#!/usr/bin/env bats
# Arreglos de la auditoría externa 2026-12-11 (embeddings/búsqueda).
# Todo en directorio temporal; sin red.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d -t emb.XXXXXX)"
}
teardown() { rm -rf "$T"; cd /; }

# P1: URL remota no debe recibir texto de notas
@test "hybrid-search: SAVIA_EMBED_URL no loopback se rechaza (sin egress)" {
  run python3 -I - <<PY
import importlib.util, os, sys
os.environ["SAVIA_EMBED_URL"] = "http://203.0.113.9:7331/embed"
spec = importlib.util.spec_from_file_location("hs", "scripts/hybrid-search.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import urllib.request
calls = []
def boom(*a, **k): calls.append(a); raise OSError("EGRESS")
urllib.request.urlopen = boom
r = m._embed("SENSITIVE_NOTE_TEXT")
assert r is None and not calls, calls
PY
  [ "$status" -eq 0 ]
}

@test "hybrid-search: host que parece loopback pero no lo es se rechaza" {
  run python3 -I - <<PY
import importlib.util, os
os.environ["SAVIA_EMBED_URL"] = "http://127.0.0.1.evil.example/embed"
spec = importlib.util.spec_from_file_location("hs", "scripts/hybrid-search.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import urllib.request
calls = []
def boom(*a, **k): calls.append(a); raise OSError("EGRESS")
urllib.request.urlopen = boom
assert m._embed("x") is None and not calls, calls
PY
  [ "$status" -eq 0 ]
}

# P1: rebuild con --store sin .jsonl no debe pisar el almacén
@test "memory-vector: rebuild con store sin .jsonl no sobrescribe la fuente" {
  printf '{"title":"a","content":"preserve me"}\n' > "$T/store"
  cp "$T/store" "$T/orig"
  run python3 -I - <<PY
import importlib.util, sys, types
spec = importlib.util.spec_from_file_location("mv", "scripts/memory-vector.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
np = types.SimpleNamespace(array=lambda x, dtype=None: x)
sys.modules["numpy"] = np
class FakeModel:
    def __init__(self, *a): pass
    def encode(self, t, **k): return [[1.0] * 384 for _ in t]
class FakeIdx:
    def __init__(self, d): pass
    def add(self, x): pass
m.LEVEL = 2; m.ANN_BACKEND = "faiss"
m.SentenceTransformer = FakeModel
m.faiss = types.SimpleNamespace(IndexFlatIP=FakeIdx, normalize_L2=lambda x: None,
    write_index=lambda i, p: open(p, "w").write("idx"))
try:
    m.cmd_rebuild("$T/store")
except SystemExit:
    pass
except FileNotFoundError:
    pass
PY
  cmp "$T/store" "$T/orig"
}

@test "memory-vector: rutas derivadas nunca coinciden con el almacén" {
  run python3 -I - <<PY
import importlib.util
spec = importlib.util.spec_from_file_location("mv", "scripts/memory-vector.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
s = "$T/a.jsonl"
for f in (m._index_path, m._map_path, m._npy_path):
    assert f(s) != s, f
# store con ".jsonl" en un directorio: solo cambia el sufijo final
d = "$T/x.jsonl.d"; import os; os.makedirs(d)
assert m._map_path(d + "/s.jsonl").startswith(d + "/s-index")
PY
  [ "$status" -eq 0 ]
}

# P2: enlaces simbólicos fuera del directorio
@test "hybrid-search: index no sigue enlaces a .md fuera del directorio" {
  mkdir "$T/notes"; echo "nota ok" > "$T/notes/ok.md"
  echo "SENTINEL_EXTERNO" > "$T/fuera.md"
  ln -s "$T/fuera.md" "$T/notes/linked.md"
  run python3 scripts/hybrid-search.py index --dir "$T/notes" --out "$T/i.json"
  [ "$status" -eq 0 ]
  run grep -q SENTINEL_EXTERNO "$T/i.json"
  [ "$status" -ne 0 ]
  grep -q "nota ok" "$T/i.json"
}

# P2: límite de cuerpo del servidor
@test "embedding-server: rechaza Content-Length excesivo" {
  run python3 -I - <<PY
import importlib.util, io, os, sys, types
sys.modules["sentence_transformers"] = types.SimpleNamespace()
spec = importlib.util.spec_from_file_location("es", "scripts/embedding-server.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
class H(m._Handler):
    def __init__(self, n):
        self.path = "/embed"; self.headers = {"Content-Length": str(n)}
        self.rfile = io.BytesIO(b"{}"); self.out = None
    def _send(self, code, data): self.out = code
h = H(10**9); h.do_POST()
assert h.out == 413, h.out
h = H(-5); h.do_POST()
assert h.out in (400, 413), h.out
h = H("abc"); h.do_POST()
assert h.out == 400, h.out
PY
  [ "$status" -eq 0 ]
}
