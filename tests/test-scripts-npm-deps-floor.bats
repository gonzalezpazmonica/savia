#!/usr/bin/env bats
# Ref: SE-466 (gate OSV de dependencias), decisión «Actualizar primero» del 2026-11-28.
# scripts/package-lock.json fijaba image-size 1.2.1 (GHSA-5p2g-fcmc-qvqq, GHSA-w3rx-r6r6-pgpr)
# y uuid 8.3.2 (GHSA-w5hq-g745-h8pq), ambos altos. Ningún padre (pptxgenjs 4.0.1, exceljs 4.4.0)
# los sube, así que se fuerzan con "overrides" y se comprueba que los informes siguen saliendo.

ROOT="$BATS_TEST_DIRNAME/.."
LOCK="$ROOT/scripts/package-lock.json"

lock_version() {
  node -e 'const l=require(process.argv[1]);const p=l.packages["node_modules/"+process.argv[2]];process.stdout.write(p?p.version:"")' "$LOCK" "$1"
}

ge() { # ge A B → A >= B (semver simple)
  node -e 'const a=process.argv[1].split(".").map(Number),b=process.argv[2].split(".").map(Number);for(let i=0;i<3;i++){if(a[i]>b[i])process.exit(0);if(a[i]<b[i])process.exit(1)}process.exit(0)' "$1" "$2"
}

setup() {
  command -v node >/dev/null || skip "node no disponible"
  T="$(mktemp -d)"
}

@test "lock: image-size >= 2.0.3 (GHSA-5p2g-fcmc-qvqq, GHSA-w3rx-r6r6-pgpr)" {
  v="$(lock_version image-size)"
  [ -n "$v" ]
  ge "$v" 2.0.3
}

@test "lock: uuid >= 11.1.1 (GHSA-w5hq-g745-h8pq)" {
  v="$(lock_version uuid)"
  [ -n "$v" ]
  ge "$v" 11.1.1
}

@test "lock: no queda ninguna copia anidada vulnerable de image-size ni de uuid" {
  run node -e '
    const l=require(process.argv[1]);
    const bad=Object.entries(l.packages).filter(([k,p])=>/node_modules\/(image-size|uuid)$/.test(k)&&
      ((k.endsWith("image-size")&&p.version.split(".")[0]<2)||(k.endsWith("uuid")&&p.version.split(".")[0]<11)));
    if(bad.length){console.log(bad.map(b=>b[0]+"@"+b[1].version).join("\n"));process.exit(1)}' "$LOCK"
  [ "$status" -eq 0 ]
}

@test "package.json fija los overrides y no añade dependencias directas" {
  run node -e '
    const p=require(process.argv[1]);
    const d=Object.keys(p.dependencies).sort().join(",");
    if(d!=="docx,exceljs,pptxgenjs,yargs")process.exit(1);
    if(!p.overrides||!p.overrides["image-size"]||!p.overrides.uuid)process.exit(2);' "$ROOT/scripts/package.json"
  [ "$status" -eq 0 ]
}

needs_modules() {
  [ -d "$ROOT/scripts/node_modules/exceljs" ] || skip "sin node_modules: npm ci --prefix scripts (la CI lo hace)"
}

@test "node_modules instalado coincide con el lock (uuid e image-size)" {
  needs_modules
  run node -p 'require(process.argv[1]+"/node_modules/uuid/package.json").version' "$ROOT/scripts"
  [ "$output" = "$(lock_version uuid)" ]
  run node -p 'require(process.argv[1]+"/node_modules/image-size/package.json").version' "$ROOT/scripts"
  [ "$output" = "$(lock_version image-size)" ]
}

@test "informe de horas xlsx se genera con exceljs y uuid forzado" {
  needs_modules
  printf '[{"fields":{"System.Title":"T1","System.AssignedTo":{"displayName":"Ana"},"Microsoft.VSTS.Scheduling.CompletedWork":3}}]' > "$T/items.json"
  # El generador solo escribe bajo output/ del directorio desde el que se lanza (#1836).
  mkdir -p "$T/output" && cd "$T"
  run node "$ROOT/scripts/report-generator.js" --type hours --input "$T/items.json" --output "$T/output/h.xlsx"
  [ "$status" -eq 0 ]
  [ -s "$T/output/h.xlsx" ]
  run bash -c "head -c2 '$T/output/h.xlsx'"
  [ "$output" = "PK" ]
}

@test "exceljs escribe formato condicional x14 (la ruta que llama a uuid v4)" {
  needs_modules
  run node -e '
    const ExcelJS=require(process.argv[1]+"/node_modules/exceljs");
    const wb=new ExcelJS.Workbook();const ws=wb.addWorksheet("s");
    ws.getCell("A1").value=1;ws.getCell("A2").value=5;
    ws.addConditionalFormatting({ref:"A1:A2",rules:[{type:"dataBar",cfvo:[{type:"min"},{type:"max"}],color:{argb:"FF638EC6"}}]});
    wb.xlsx.writeBuffer().then(b=>{if(b.length<100)process.exit(3);console.log("ok "+b.length)}).catch(e=>{console.error(e);process.exit(2)});' "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == ok* ]]
}

@test "informe ejecutivo pptx se genera con pptxgenjs e image-size forzado" {
  needs_modules
  # El generador solo escribe bajo output/ del directorio desde el que se lanza (#1836).
  mkdir -p "$T/output" && cd "$T"
  # El informe ejecutivo exige datos reales (#1836): sin --datos sale con error.
  printf '[{"nombre":"P1"}]' > "$T/proyectos.json"
  run node "$ROOT/scripts/report-generator.js" --type executive --format pptx --datos "$T/proyectos.json" --output "$T/output/e.pptx"
  [ "$status" -eq 0 ]
  [ -s "$T/output/e.pptx" ]
}
