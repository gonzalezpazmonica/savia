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
  printf -- '---\nconfidentiality: N2\n---\n# Public rules\n\nRN-001: users must authenticate before access to data. %s\n' "$(printf 'x%.0s' {1..80})" > "$T/projects/p/ok.md"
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
  printf '%s\n' '{"prompt":"q1","response":"ok-answer","confidentiality":"N1"}' \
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

@test "P2 collect excludes N4b/N4 labels behind a UTF-8 BOM or leading blank line" {
  printf '\xef\xbb\xbf---\nconfidentiality: N4b\n---\n# Bom\n\nBOM-LEAK-MARKER %s\n' "$(printf 'b%.0s' {1..80})" > "$T/projects/p/bom.md"
  printf '\n---\nconfidentiality: N4\n---\n# Blank\n\nBLANK-LEAK-MARKER %s\n' "$(printf 'c%.0s' {1..80})" > "$T/projects/p/blank.md"
  run bash "$PREP" collect --project p
  [ "$status" -eq 0 ]
  run grep -rl "BOM-LEAK-MARKER\|BLANK-LEAK-MARKER" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 1 ]
}

@test "P2 export manifest is valid JSON with a quote in --base" {
  out="$T/gguf"
  run bash "$EXPORT" --base 'b"x\y' --name n --adapter a --output-dir "$out"
  [ "$status" -eq 0 ]
  run python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["base"]=="b\"x\\y"' "$out/export-manifest.json"
  [ "$status" -eq 0 ]
}

# Fake repo root: real scripts linked, except the one named in $1, which fails.
_fake_root() {
  FR="$T/fakeroot"
  mkdir -p "$FR/scripts" "$T/proj"
  local s
  for s in slm-export-gguf.sh slm-modelfile-gen.sh slm-registry.sh; do
    if [[ "$s" == "$1" ]]; then
      printf '#!/bin/sh\necho boom >&2\nexit 7\n' > "$FR/scripts/$s"
      chmod +x "$FR/scripts/$s"
    else
      ln -s "$REPO_ROOT/scripts/$s" "$FR/scripts/$s"
    fi
  done
}

@test "P2 deploy exits non-zero when Modelfile step fails" {
  _fake_root slm-modelfile-gen.sh
  REPO_ROOT="$FR" run bash "$DEPLOY" --project "$T/proj" --adapter a --base b --version v1
  [ "$status" -ne 0 ]
  [[ "$output" != *"All 3 artifacts generated"* ]]
}

@test "P2 deploy exits non-zero when registry step fails" {
  _fake_root slm-registry.sh
  REPO_ROOT="$FR" run bash "$DEPLOY" --project "$T/proj" --adapter a --base b --version v1
  [ "$status" -ne 0 ]
  [[ "$output" != *"All 3 artifacts generated"* ]]
}

# ── Codex fusion49 P1: la puerta de confidencialidad es fail-closed ──────────

@test "P1 collect excluye ficheros sin etiqueta salvo --allow-unlabelled" {
  printf '# Sin etiqueta\n\nUNLABELLED-MARKER %s\n' "$(printf 'u%.0s' {1..80})" > "$T/projects/p/nolabel.md"
  printf -- '---\ntitle: x\n---\n# Front sin nivel\n\nNOLEVEL-MARKER %s\n' "$(printf 'v%.0s' {1..80})" > "$T/projects/p/nolevel.md"
  run bash "$PREP" collect --project p
  [ "$status" -eq 0 ]
  run grep -rl "UNLABELLED-MARKER\|NOLEVEL-MARKER" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 1 ]
  run bash "$PREP" collect --project p --allow-unlabelled
  [ "$status" -eq 0 ]
  run grep -rl "UNLABELLED-MARKER" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 0 ]
  # el opt-in nunca rescata un nivel explícito por encima de N2
  run grep -rl "SALARY-TABLE-MARKER\|PRIVATE-N3-MARKER" "$HOME/.savia/slm-data/p/raw"
  [ "$status" -eq 1 ]
}

@test "P1 dataset-prep descarta registros sin confidentiality salvo --allow-unlabelled" {
  printf '%s\n' '{"prompt":"q1","response":"labelled-ok","confidentiality":"N2"}' \
    '{"prompt":"q2","response":"UNLABELLED-LEAK"}' > "$T/in.jsonl"
  run bash "$DSPREP" --input "$T/in.jsonl" --output "$T/out.jsonl"
  [ "$status" -eq 0 ]
  run grep -q "UNLABELLED-LEAK" "$T/out.jsonl"
  [ "$status" -eq 1 ]
  run grep -q "labelled-ok" "$T/out.jsonl"
  [ "$status" -eq 0 ]
  run bash "$DSPREP" --input "$T/in.jsonl" --output "$T/out2.jsonl" --allow-unlabelled
  [ "$status" -eq 0 ]
  run grep -q "UNLABELLED-LEAK" "$T/out2.jsonl"
  [ "$status" -eq 0 ]
}

# ── Codex fusion50 P1: validate y train rechazan registros sin etiqueta ──────

@test "P1 validate rechaza registros sin confidentiality" {
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[{"role":"user","content":"a"},{"role":"assistant","content":"b"}]}' \
    > "$HOME/.savia/slm-data/p/dataset-sft.jsonl"
  run bash "$PREP" validate --project p
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing confidentiality"* ]]
}

@test "P1 validate acepta registro N2 y sin etiqueta solo con --allow-unlabelled" {
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[{"role":"user","content":"a"},{"role":"assistant","content":"b"}],"confidentiality":"N2"}' \
    > "$HOME/.savia/slm-data/p/dataset-sft.jsonl"
  run bash "$PREP" validate --project p
  [ "$status" -eq 0 ]
  printf '%s\n' '{"messages":[{"role":"user","content":"a"},{"role":"assistant","content":"b"}]}' \
    > "$HOME/.savia/slm-data/p/dataset-sft.jsonl"
  run bash "$PREP" validate --project p --allow-unlabelled
  [ "$status" -eq 0 ]
}

@test "P1 pipeline collect+format+validate+split conserva la etiqueta de origen" {
  bash "$PREP" collect --project p >/dev/null
  run bash "$PREP" format --project p
  [ "$status" -eq 0 ]
  run grep -c '"confidentiality": "N2"' "$HOME/.savia/slm-data/p/dataset-sft.jsonl"
  [ "$status" -eq 0 ]
  run bash "$PREP" validate --project p
  [ "$status" -eq 0 ]
}

@test "P1 slm-train sft rechaza train-sft.jsonl con registros sin etiqueta o N3+" {
  TRAIN="$REPO_ROOT/scripts/slm-train.sh"
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[{"role":"user","content":"a"},{"role":"assistant","content":"UNLAB-TRAIN"}]}' \
    > "$HOME/.savia/slm-data/p/train-sft.jsonl"
  run bash "$TRAIN" sft --project p --base-model x
  [ "$status" -ne 0 ]
  [[ "$output" == *"confidentiality"* ]]
  printf '%s\n' '{"messages":[],"confidentiality":"N4"}' > "$HOME/.savia/slm-data/p/train-sft.jsonl"
  run bash "$TRAIN" sft --project p --base-model x
  [ "$status" -ne 0 ]
  [[ "$output" == *"confidentiality"* ]]
}

@test "P2 slm-train sft entrena desde la instantanea validada, no reabre la ruta original" {
  TRAIN="$REPO_ROOT/scripts/slm-train.sh"
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[],"confidentiality":"N2"}' > "$HOME/.savia/slm-data/p/train-sft.jsonl"
  run bash "$TRAIN" sft --project p --base-model x
  snap=$(ls "$HOME"/.savia/slm-models/p/*/train-sft.snapshot.jsonl 2>/dev/null | head -1)
  [ -n "$snap" ]
  cmp "$snap" "$HOME/.savia/slm-data/p/train-sft.jsonl"
  run grep -c 'data_files="\$snapshot"' "$TRAIN"
  [ "$output" = "1" ]
  run grep -c 'data_files="\$train_file"' "$TRAIN"
  [ "$output" = "0" ]
}

@test "P2 slm-train sft con datos rechazados no deja directorio de run" {
  TRAIN="$REPO_ROOT/scripts/slm-train.sh"
  mkdir -p "$HOME/.savia/slm-data/p"
  printf '%s\n' '{"messages":[],"confidentiality":"N4"}' > "$HOME/.savia/slm-data/p/train-sft.jsonl"
  run bash "$TRAIN" sft --project p --base-model x
  [ "$status" -ne 0 ]
  [ -z "$(ls "$HOME"/.savia/slm-models/p/ 2>/dev/null)" ]
}
