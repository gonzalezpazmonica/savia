#!/usr/bin/env bats
# Barrido de seguridad TS/JS (2026-11-27): inyección de órdenes por execSync con cadena y RegExp
# construida con texto externo. Informe: docs/evidence/barridos/20261127-barrido-ts.md.
# Cada caso usa un centinela inocuo (crear un fichero en $BATS_TEST_TMPDIR) y comprueba que NO aparece.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e '1' >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
  [[ -n "$TS_RUNTIME" ]] || fail "sin runtime TS (bun o node con --experimental-strip-types)"
  T="$BATS_TEST_TMPDIR"
}

fail() { echo "$*" >&2; return 1; }

run_ts() { # $1 = fichero .ts
  # shellcheck disable=SC2086
  run $TS_RUNTIME "$1"
}

# ── savia-vaults: BackupManager (CLI `savia-vaults backup create|restore`) ──────────────────────────

@test "backup create: un directorio de cúpula con \$(…) en el nombre no ejecuta órdenes" {
  local vault="$T/v/x\$(touch PWNED_CREATE)"
  mkdir -p "$vault"
  echo hola > "$vault/nota.md"
  cat > "$T/r.ts" <<EOF
import { BackupManager } from "$REPO_ROOT/projects/savia-vaults/src/backup/index.ts";
const bm = new BackupManager(process.argv[2] ?? "$T/bk");
const e = bm.create(String.raw\`$vault\`, "n");
console.log("OK", e.size > 0);
EOF
  cd "$T"
  run_ts "$T/r.ts"
  [ ! -e "$T/PWNED_CREATE" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK true"* ]]
}

@test "backup restore: un destino con \$(…) no ejecuta órdenes y restaura el contenido" {
  local vault="$T/v/nota-dome"
  mkdir -p "$vault"
  echo hola > "$vault/nota.md"
  local target="$T/out\$(touch PWNED_RESTORE)"
  cat > "$T/r.ts" <<EOF
import { BackupManager } from "$REPO_ROOT/projects/savia-vaults/src/backup/index.ts";
const bm = new BackupManager("$T/bk");
const e = bm.create("$vault", "n");
bm.restore(e.id, String.raw\`$target\`);
console.log("OK");
EOF
  cd "$T"
  run_ts "$T/r.ts"
  [ ! -e "$T/PWNED_RESTORE" ]
  [ "$status" -eq 0 ]
  [ -f "$target/nota-dome/nota.md" ]
}

@test "backup restore: un id con \$(…) no ejecuta órdenes" {
  mkdir -p "$T/bk"
  cat > "$T/r.ts" <<EOF
import { BackupManager } from "$REPO_ROOT/projects/savia-vaults/src/backup/index.ts";
const bm = new BackupManager("$T/bk");
try { bm.restore(String.raw\`zz\$(touch PWNED_ID)\`, "$T/out"); } catch (e) { console.log("ERR", (e as Error).message); }
EOF
  cd "$T"
  run_ts "$T/r.ts"
  [ ! -e "$T/PWNED_ID" ]
}

# ── .opencode guard block-proposal-as-source (SE-235): la ruta sale del contenido que escribe el modelo ──

@test "block-proposal-as-source: una referencia «source: \$(…)» en el contenido no ejecuta órdenes" {
  git init -q -b main "$T/r"
  cat > "$T/p.ts" <<EOF
import { guard } from "$REPO_ROOT/.opencode/plugins/guards/block-proposal-as-source.ts";
console.log(JSON.stringify(guard({ tool: "Write", params: { filePath: "a.md", content: "source: \\\$(touch\\\${IFS}$T/PWNED_GUARD)" } })));
EOF
  cd "$T/r"
  run_ts "$T/p.ts"
  [ ! -e "$T/PWNED_GUARD" ]
  [ "$status" -eq 0 ]
}

@test "block-proposal-as-source: sigue detectando una ruta que solo existe en una rama agent/*" {
  local r="$T/r2"
  git init -q -b main "$r"
  git -C "$r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
  git -C "$r" checkout -q -b agent/demo
  echo x > "$r/prop.md"
  git -C "$r" add prop.md
  git -C "$r" -c user.email=t@t -c user.name=t commit -q -m prop
  git -C "$r" checkout -q main
  cat > "$T/p.ts" <<EOF
import { getProposalBranch } from "$REPO_ROOT/.opencode/plugins/guards/block-proposal-as-source.ts";
console.log("RES", getProposalBranch("prop.md"));
EOF
  cd "$r"
  run_ts "$T/p.ts"
  [ "$status" -eq 0 ]
  [[ "$output" == *"RES agent/demo"* ]]
}

@test "block-proposal-as-source: un fichero de main modificado después en una rama agent/* no es proposal" {
  # Revisión 2026-11-28: con `git log --all -1` el último commit de la ruta solo estaba en agent/x
  # y el guard declaraba proposal un fichero que existe en main.
  local r="$T/r3"
  git init -q -b main "$r"
  echo base > "$r/doc.md"
  git -C "$r" add doc.md
  git -C "$r" -c user.email=t@t -c user.name=t commit -q -m base
  git -C "$r" checkout -q -b agent/x
  echo cambio >> "$r/doc.md"
  git -C "$r" -c user.email=t@t -c user.name=t commit -q -am cambio
  git -C "$r" checkout -q main
  cat > "$T/p.ts" <<EOF
import { getProposalBranch } from "$REPO_ROOT/.opencode/plugins/guards/block-proposal-as-source.ts";
console.log("RES", getProposalBranch("doc.md"));
console.log("ABS", getProposalBranch("$r/doc.md"));
EOF
  cd "$r"
  run_ts "$T/p.ts"
  [ "$status" -eq 0 ]
  [[ "$output" == *"RES null"* ]]
  [[ "$output" == *"ABS null"* ]]
}

# ── .opencode guard tdd-gate: la extensión de la ruta se metía en una RegExp sin escapar ──

@test "tdd-gate: una ruta con metacaracteres de regex en la extensión no lanza SyntaxError" {
  cat > "$T/t.ts" <<EOF
import { tddGateForPath } from "$REPO_ROOT/.opencode/plugins/guards/tdd-gate.ts";
for (const p of ["src/a.ts(", "src/b.(x", "src/c.ts"]) console.log(p, JSON.stringify(tddGateForPath(p)));
EOF
  run_ts "$T/t.ts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'src/c.ts {"needsTest":true,"nameNoExt":"c","ext":"ts"}'* ]]
  [[ "$output" == *'src/a.ts( {"needsTest":false,"nameNoExt":"a","ext":"ts("}'* ]]
}
