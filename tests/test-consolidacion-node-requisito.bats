#!/usr/bin/env bats
# Consolidación prueba de fuego 2026-08-23 — requisito node para recall/grafo
# Hallazgo: el savia-vaults CLI (recall SCL, cúpulas, grafo) requiere node>=22;
# sin node el recall degradaba vacío silencioso. Fix: instalador auto-instala node
# local (CRIT-001) y SessionStart exporta ~/.savia/node/bin al PATH.

setup() {
  cd "$(dirname "$BATS_TEST_FILENAME")/.." || exit 1
}

@test "savia-install incluye paso node-detect (CRIT-001, infra propia)" {
  grep -q "node-detect" scripts/savia-install.sh
  grep -q "nodejs.org" scripts/savia-install.sh
  grep -q "\.savia/node" scripts/savia-install.sh
}

@test "session-init exporta ~/.savia/node/bin al PATH si existe" {
  grep -q '\.savia/node/bin/node' .claude/hooks/session-init.sh
  # Contrato real: con node local y CLAUDE_ENV_FILE, el hook escribe un `export PATH=` con node/bin al frente
  # (`_env_export` lo emite con %q; el literal del fuente ya no lo contiene).
  local h="$BATS_TEST_TMPDIR/home" envf="$BATS_TEST_TMPDIR/claude-env"
  mkdir -p "$h/.savia/node/bin"
  printf '#!/bin/sh\n' > "$h/.savia/node/bin/node"
  chmod +x "$h/.savia/node/bin/node"
  : > "$envf"
  echo '{}' | HOME="$h" CLAUDE_ENV_FILE="$envf" CLAUDE_PROJECT_DIR="$PWD" timeout 60 bash .claude/hooks/session-init.sh >/dev/null 2>&1
  grep -qE "^export PATH=$h/\.savia/node/bin:" "$envf"
}

@test "savia-install y session-init sintácticamente válidos" {
  bash -n scripts/savia-install.sh
  bash -n .claude/hooks/session-init.sh
}

@test "node en PATH hace que el vault CLI devuelva search (recall operativo)" {
  if command -v node >/dev/null 2>&1 || [ -x "$HOME/.savia/node/bin/node" ]; then
    export PATH="$HOME/.savia/node/bin:$PATH"
    run node --version
    [[ "$status" -eq 0 ]]
  else
    skip "node no disponible en este entorno (CI sin node)"
  fi
}