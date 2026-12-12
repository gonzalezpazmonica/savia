#!/usr/bin/env bats
# Regression tests for external audit #2 of the SLM pipeline
# (confidentiality filter, injection, symlink escape, swallowed errors).
# Ref: SPEC-SE-027

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PREP="$REPO_ROOT/scripts/slm-data-prep.sh"
  DSPREP="$REPO_ROOT/scripts/slm-dataset-prep.sh"
  EXPORT="$REPO_ROOT/scripts/slm-export-gguf.sh"
  DEPLOY="$REPO_ROOT/scripts/slm-deploy.sh"
  T=$(mktemp -d)
  export CLAUDE_PROJECT_DIR="$T"
  export HOME_ORIG="$HOME"
  export HOME="$T/fakehome"
  mkdir -p "$HOME/.savia" "$T/projects/p"
  printf '# Public rules\n\nRN-001: users must authenticate before access to data. %s\n' "$(printf 'x%.0s' {1..80})" > "$T/projects/p/ok.md"
  printf -- '---\nconfidentiality: N4b\n---\n# Secret\n\nSALARY-TABLE-MARKER %s\n' "$(printf 'y%.0s' {1..80})" > "$T/projects/p/secret.md"
  printf -- '---\nconfidentiality: N3\n---\n# Private\n\nPRIVATE-N3-MARKER %s\n' "$(printf 'z%.0s' {1..80})" > "$T/projects/p/priv.md"
  printf -- '---\nconfidentiality: bogus\n---\n# Unknown\n\nUNKNOWN-LEVEL-MARKER %s\n' "$(printf 'w%.0s' {1..80})" > "$T/projects/p/unk.md"
}
teardown() {
  export HOME="$HOME_ORIG"
  rm -rf "$T"
}

@test "P1 collect excludes N3/N4/N4b and unknown-level docs" {
  run bash "$PREP" collect --project p
  [ "$status" -eq 0 ]
  run grep -rl "SALARY-TABLE-MARKER\|PRIVATE-N3-MARKER\|UNKNOWN-LEVEL-MARKER" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 1 ]
  run grep -rl "RN-001" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 0 ]
}

@test "P1 validate rejects dataset with confidential level" {
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[{"role":"user","content":"a"},{"role":"assistant","content":"b"}],"confidentiality":"N4b"}' \
    > "$HOME/.savia/slm-data/p/dataset-sft.jsonl"
  run bash "$PREP" validate --project p
  [ "$status" -ne 0 ]
}

@test "P1 dataset-prep drops records labelled N3+" {
  printf '%s\n' '{"prompt":"q1","response":"ok-answer"}' \
    '{"prompt":"q2","response":"LEAK-ME","confidentiality":"N4"}' > "$T/in.jsonl"
  run bash "$DSPREP" --input "$T/in.jsonl" --output "$T/out.jsonl"
  [ "$status" -eq 0 ]
  run grep -q "LEAK-ME" "$T/out.jsonl"
  [ "$status" -eq 1 ]
  run grep -q "ok-answer" "$T/out.jsonl"
  [ "$status" -eq 0 ]
}

@test "P1 format rejects code injection via --chunk-size/--stride/--method" {
  bash "$PREP" collect --project p >/dev/null
  run bash "$PREP" format --project p --chunk-size '2048; open("'"$T"'/pwn","w").write("x")'
  [ "$status" -ne 0 ]
  [ ! -e "$T/pwn" ]
  run bash "$PREP" format --project p --method 'sft"; open("'"$T"'/pwn2","w").write("x") #'
  [ "$status" -ne 0 ]
  [ ! -e "$T/pwn2" ]
}

@test "P1 export --adapter metacharacters are not executed" {
  out="$T/gguf"
  run bash "$EXPORT" --base b --adapter "x\$(touch $T/pwn3)y" --output-dir "$out"
  [ "$status" -eq 0 ]
  # Neutralise the heavy steps: only evaluate the variable assignments.
  grep -E '^(ADAPTER)=' "$out/export.sh" > "$T/assign.sh"
  bash "$T/assign.sh"
  [ ! -e "$T/pwn3" ]
}

@test "P2 export refuses symlinked output dir" {
  mkdir -p "$T/outside"
  ln -s "$T/outside" "$T/link"
  run bash "$EXPORT" --base b --adapter a --output-dir "$T/link"
  [ "$status" -ne 0 ]
  [ ! -e "$T/outside/export.sh" ]
}

@test "P2 collect aborts when sanitizer fails" {
  mkdir -p "$T/bin"
  REALPY=$(command -v python3)
  printf '#!/bin/sh\n[ "$1" = "-c" ] && exit 3\nexec %s "$@"\n' "$REALPY" > "$T/bin/python3"
  chmod +x "$T/bin/python3"
  PATH="$T/bin:$PATH" run bash "$PREP" collect --project p
  [ "$status" -ne 0 ]
}

@test "P2 deploy exits non-zero when export step fails" {
  proj="$T/proj"
  mkdir -p "$proj"
  run bash "$DEPLOY" --project "$proj" --adapter a --base b --version v1 --quantization BAD
  [ "$status" -ne 0 ]
  [[ "$output" != *"All 3 artifacts generated"* ]]
}
