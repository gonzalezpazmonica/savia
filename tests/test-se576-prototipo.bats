#!/usr/bin/env bats
# SE-576: comportamiento del prototipo de S0, ejecutado con un DOM mínimo (sin red).
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PROTO="$REPO_ROOT/docs/specs/assets/SE-576-prototipo.html"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
}

teardown() {
  rm -rf "${BATS_TEST_TMPDIR:?}/home"
}

# Guarda un recuerdo, escribe cada argumento como mensaje e imprime lo que se añade a la
# conversación. Con --vista imprime dónde queda la vista al abrir.
charlar() {
  node - "$PROTO" "$@" <<'JS'
const fs = require("fs"), vm = require("vm");
const [, , ruta, ...mensajes] = process.argv;
function nodo(tag) {
  return {
    tag, children: [], _texto: "", className: "", value: "", scrollTop: 0, escuchas: {},
    set textContent(t) { this._texto = String(t); this.children = []; },
    get textContent() { return this._texto + this.children.map((c) => c.textContent).join(" "); },
    appendChild(h) { h.padre = this; this.children.push(h); return h; },
    addEventListener(n, f) { this.escuchas[n] = f; },
    get offsetTop() { return this.padre ? this.padre.children.indexOf(this) * 100 : 0; },
    focus() {},
  };
}
const ids = {};
for (const id of ["charla", "ayuda", "texto", "escribir"]) ids[id] = nodo(id);
const contexto = {
  document: { getElementById: (id) => ids[id], createElement: nodo }, Date, String, Number,
};
const html = fs.readFileSync(ruta, "utf8");
vm.runInNewContext(html.split("<script>")[1].split("</script>")[0], contexto);
const charla = ids.charla;
if (mensajes[0] === "--vista") {
  const i = charla.children.findIndex((c) => c.textContent.includes("¿Guardo esto?"));
  console.log(`pregunta=${i * 100} vista=${charla.scrollTop}`);
  process.exit(0);
}
function escribir(texto) {
  ids.texto.value = texto;
  ids.escribir.escuchas.submit({ preventDefault() {} });
}
escribir("guardar");
const desde = charla.children.length;
mensajes.forEach(escribir);
console.log(charla.children.slice(desde).map((c) => c.textContent).join("\n"));
JS
}

@test "P2-5: preguntar por un olvido no abre el olvido" {
  local frase
  for frase in "¿se te ha olvidado algo?" "me he olvidado las llaves" "¿qué pasa si olvidas algo?"; do
    run charlar "$frase"
    echo "$frase -> $output"
    [ "$status" -eq 0 ]
    [[ "$output" != *"¿Cuál? Dime el número."* ]]
    [[ "$output" != *"¿Olvido el recuerdo"* ]]
  done
}

@test "P2-5: pedir el olvido sigue abriéndolo, con número o sin él" {
  run charlar "olvida el 1"
  [[ "$output" == *"¿Olvido el recuerdo 1?"* ]]
  run charlar "por favor, olvida el 1"
  [[ "$output" == *"¿Olvido el recuerdo 1?"* ]]
  run charlar "Quiero olvidar uno"
  [[ "$output" == *"¿Cuál? Dime el número."* ]]
  run charlar "olvídalo"
  [[ "$output" == *"¿Cuál? Dime el número."* ]]
}

@test "P2-5 negativo: no olvides nada no borra ni pregunta" {
  run charlar "no olvides nada"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No olvido nada."* ]]
  [[ "$output" != *"¿Olvido el recuerdo"* ]]
}

@test "P2-5: al abrir, la primera pregunta queda a la vista" {
  run charlar --vista
  echo "$output"
  [ "$status" -eq 0 ]
  local pregunta="${output#pregunta=}"
  pregunta="${pregunta%% *}"
  local vista="${output##*vista=}"
  [ "$pregunta" -gt 0 ]
  [ "$vista" -ge $((pregunta - 16)) ]
  [ "$vista" -le "$pregunta" ]
}

@test "negativo boundary: olvidar un número que no existe no abre confirmación" {
  run charlar "olvida el 9"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No tengo ningún recuerdo con el número 9."* ]]
  [[ "$output" != *"¿Olvido el recuerdo"* ]]
}

@test "negativo empty: un mensaje vacío no añade nada a la conversación" {
  run charlar "   "
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "negativo: un sí suelto no olvida el recuerdo guardado" {
  run charlar "sí" "¿qué recuerdas?"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Olvidado."* ]]
  [[ "$output" == *"Las propuestas de cambio se agrupan"* ]]
}

@test "boundary large: tras la cuarta pregunta del día no hay quinta" {
  run charlar "guardar" "no guardar" "ahora no"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No tengo más preguntas por hoy."* ]]
  [[ "$output" != *"Los documentos empiezan con un resumen"* ]]
}
