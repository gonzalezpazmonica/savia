#!/usr/bin/env bats
# Guard de cúpulas: destinos de escritura que no se pueden leer (`sort -o "$f"`, `tee "$f"`, `> "$f"`).
# Un programa conocido y no destructivo también escribe: con un destino ilegible, el guard pregunta, con la
# misma decisión en el hook de Claude Code y en la regla de savia-gates.
# Ref: docs/specs/SE-436-savia-space-projects-and-domes.spec.md (§5, DUAL_BINDING)

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  CLI="$REPO_ROOT/scripts/opencode-plugin/savia-gates/__tests__/dome-guard-cli.ts"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e '' >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN SAVIA_SPACE_DOMES_FILE SAVIA_HOOK_PROFILE
  WS="$(cd "$(mktemp -d)" && pwd -P)"
  mkdir -p "$WS/projects/savia-vaults" "$WS/vaults/gallinero" "$WS/src" "$WS/home/notas"
  export SAVIA_DOME_READ_DIR="$WS/.dome-read"
  # Una cúpula en el workspace y otra bajo HOME, para `~` y `$HOME`.
  export HOME_REAL="$HOME"
  printf '{"version":1,"domes":{"gallinero":{"path":"%s/vaults/gallinero","confidentiality":"N2"},"notas":{"path":"%s/home/notas","confidentiality":"N1"}}}' \
    "$WS" "$WS" > "$WS/projects/savia-vaults/savia-vaults.domes.json"
}

teardown() {
  [[ -n "${WS:-}" && -d "$WS" ]] && find "$WS" -mindepth 1 -delete 2>/dev/null; rmdir "$WS" 2>/dev/null || true
}

# expect DECISION COMMAND...: cada orden debe dar DECISION en los dos bindings; lista las que no.
expect() {
  local want="$1" cmd payload out b t bad=0
  shift
  for cmd in "$@"; do
    payload=$(jq -cn --arg c "$cmd" --arg w "$WS" \
      '{hook_event_name:"PreToolUse",tool_name:"bash",tool_input:{command:$c},session_id:"s1",cwd:$w,dome_context:{cloud:false}}')
    out=$(printf '%s' "$payload" | HOME="$WS/home" CLAUDE_PROJECT_DIR="$WS" bash "$HOOK")
    b=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty')
    b="${b:-pass}"
    t="$b"
    if [[ -n "$TS_RUNTIME" ]]; then
      t=$(printf '%s' "$payload" | HOME="$WS/home" $TS_RUNTIME "$CLI" --root "$WS" | jq -r '.decision')
    fi
    [[ "$b" == "$want" && "$t" == "$want" ]] || { echo "esperado=$want bash=$b ts=$t :: $cmd"; bad=1; }
  done
  return "$bad"
}

@test "a TypeScript runtime is present when the parity is required" {
  [[ "${SAVIA_REQUIRE_TS:-}" != "1" || -n "$TS_RUNTIME" ]]
}

@test "sort -o with an unreadable destination asks, in every spelling" {
  expect ask 'sort -o "$f"' 'sort -o "$f" src/a' 'sort -o"$f" src/a' 'sort -uo "$f" src/a' \
    'sort --output="$f" src/a' 'sort --output "$f" src/a' 'sort --outp="$f" src/a' 'uniq src/a "$f"'
}

@test "writers whose destination is an operand ask when it is unreadable" {
  expect ask 'tee "$f"' 'tee -a "$f" < src/a' 'touch "$f"' 'mkdir "$d"' 'truncate -s0 "$f"' 'patch "$f" src/a.diff' \
    'cp src/a "$f"' 'cp -t "$d" src/a' 'ln -s src/a "$f"' 'install src/a "$f"' 'dd if=src/a of="$f"' \
    'zip "$f" src/a' 'unzip src/a.zip -d "$d"'
}

@test "download, archive, git and linter output options ask when the value is unreadable" {
  expect ask 'curl -o "$f" http://x' 'curl -so "$f" http://x' 'curl --output-dir "$d" -O http://x/a' \
    'curl -D "$f" http://x' 'wget -O "$f" http://x' 'wget -qO"$f" http://x' 'git diff --output="$f"' \
    'git format-patch -o "$d" HEAD~1' 'git worktree add "$d"' 'eslint -o "$f" src' 'ruff format "$f"' \
    'go build -o "$f" ./src' 'tree -o "$f" src'
}

@test "in-place editors and script writes ask when the file is unreadable" {
  expect ask 'sed -i s/a/b/ "$f"' 'sed --in-place s/a/b/ "$f"' 'sed -n "w $f" src/a' 'yq -i .a=1 "$f"' \
    'perl -pi -e s/a/b/ "$f"' "awk -v o=\"\$f\" '{print > o}' src/a" "awk '{print > \$2}' src/a"
}

@test "a redirection to an unreadable destination asks" {
  expect ask 'echo x > "$f"' 'echo x >> "$f"' 'cat src/a >| "$f"' 'jq . src/a > "$f"' '> "$f"' \
    'printf x &> "$out/a"' 'sort src/a > "$(echo z)"'
}

@test "arguments that arrive by stdin through xargs are an unreadable destination" {
  expect ask 'xargs sort -o < src/a' 'xargs -I{} sort -o {} src/a' 'ls src | xargs tee' \
    'ls src | xargs sed -i s/a/b/' "sh -c 'sort -o \"\$1\" src/a' _ \"\$f\""
}

@test "a tilde or HOME destination is resolved: it asks only when it falls in a dome" {
  expect ask 'sort -o ~/notas/a src/a' 'echo x > "$HOME/notas/a"' 'd=1; tee ~/notas/a'
  expect pass 'sort -o ~/x src/a' 'echo x > "$HOME/x"' 'tee ~/x'
  expect ask 'HOME=$d; echo x > ~/x'
}

@test "a glob glued to a short option reaches the dome" {
  expect ask 'sort -ovaults/gal*/a src/a' 'sort -ovaults/gal?inero/a src/a' 'curl -ovaults/gal*/a http://x' \
    'cp -tvaults/gal* src/a'
}

@test "reading an unreadable source or writing a readable destination outside every dome still passes" {
  expect pass 'sort "$f"' 'sort -u -k2 "$f" > src/out' 'sort -o src/out "$f"' 'uniq -c "$f"' 'cp "$f" src/a' \
    'sed "s/$a/b/" src/a' 'sed -n "1,${n}p" src/a' 'curl -s "$url" -o src/a' 'curl -H "A: $t" http://x' \
    'wget "$url"' 'jq --arg a "$a" . src/a' 'git log "$r" --oneline' 'git commit -m "$msg"' 'echo "$f"' \
    'echo x > /dev/null' 'echo x 2>&1' "awk '{print \$1}' \"\$f\"" "awk -v n=\"\$n\" 'NR==n' src/a" \
    'dd if="$f" of=src/out' 'tar -tf "$f"' 'find src -name "$p"'
}

@test "git clone, init, worktree and bundle ask only for an unreadable destination, not for a source or a branch" {
  expect ask 'git clone http://x/r "$d"' 'git clone -q --depth 1 "$u" "$d"' 'git init -q "$d"' \
    'git worktree add -b n "$d" main' 'git bundle create "$f" HEAD'
  expect pass 'git clone "$u" src/r' 'git clone --branch "$b" http://x/r src/r' 'git worktree add src/w "$b"' \
    'git worktree add -b "$n" src/w' 'git bundle create src/a.bundle "$rev"' 'git init -q'
}

@test "HOME is resolved only in write destinations: naming it as an argument still passes" {
  expect pass 'echo $HOME' 'echo ~' 'echo "$HOME" > src/a' 'git -C ~ status' 'sort "$HOME/x" -o src/a'
  expect ask 'sort --output="$HOME/notas/a" src/a' 'dd if=src/a of="$HOME/notas/a"' 'sort -o"$HOME/notas/a" src/a'
}

@test "an option that takes a value does not hide the destination, wherever it goes" {
  expect ask 'rsync -a src/ "$d" --exclude node_modules' 'install src/a "$f" -m 644' 'cp src/a "$f" -S .bak' \
    'ln -s src/a "$f" -S .b' 'scp src/a "$f" -P 22' 'git clone -c a=b http://x/r "$d"' \
    'git clone -j 4 http://x/r "$d"' 'git clone --jobs 4 http://x/r "$d"' \
    'git clone --filter blob:none http://x/r "$d"' 'git clone --unlisted-flag v http://x/r "$d"' \
    'git init --object-format sha256 "$d"' 'git bundle create --version 3 "$f" HEAD'
  expect pass 'cp "$f" src/a -v' 'git clone -c a=b "$u" src/r' 'git clone -j 4 "$u" src/r' \
    'git clone --filter blob:none "$u" src/r'
}

@test "a destination inside the double-quoted text of a shell -c or eval is still unreadable" {
  expect ask 'bash -c "sort -o $f src/a"' 'eval "sort -o $f"' 'sh -c "tee $f"' 'eval sort -o "$f"' \
    'bash -c "echo x > ${f}"' 'bash -c "sort -o $(echo z) src/a"' 'timeout 5 bash -c "sort -o $f"'
  expect pass 'bash -c "sort $f"' 'eval "echo $f"'
}

@test "output options of the listed programs ask in every spelling" {
  expect ask 'yq --inplace .a=1 "$f"' 'go test -coverprofile "$f" ./src' 'go test -cpuprofile="$f" ./src' \
    'ruff --config x format "$f"' 'wget --save-cookies "$f" http://x' 'wget --warc-file="$f" http://x' \
    'rsync --backup-dir="$d" src/a src/b' 'rsync --partial-dir="$d" src/a src/b' \
    'rsync --write-batch="$f" src/a src/b' 'tar -c -f src/a.tar -g "$f" src' 'tar -cf src/a.tar --index-file="$g" src' \
    'mypy --html-report "$d" src' 'pytest --cov-report=xml:"$f"' 'cargo new "$d"' 'cargo init "$d"' \
    'cargo install --root "$d" x' 'npm install --prefix "$d"' 'make -C "$d" install'
  expect ask 'ls src | xargs go build -o' 'go test --coverprofile "$f" ./src'
  expect pass 'go test ./src' 'cargo new --name "$n" src/p'
}

@test "git options and subcommands that write ask for an unreadable place" {
  expect ask 'git config -f "$f" a.b c' 'git config --file="$f" a.b c' 'git submodule add http://x/r "$d"' \
    'git apply --directory="$d" src/a.diff' 'git checkout-index -a --prefix="$d"' \
    'git clone --separate-git-dir "$d" http://x/r src/r' 'git -C "$d" commit -m x' \
    'git --work-tree="$d" checkout -- src/a' 'git --git-dir "$d" init'
  expect pass 'git -C "$d" status' 'git -C "$d" log --oneline' 'git config -f "$f" --get a.b' \
    'git -C src commit -m "$m"'
}

@test "a read-write redirection and a write after an unreadable cd ask" {
  expect ask 'echo x <> "$f"' 'cat src/a <> vaults/gallinero/a' 'cd "$d" && echo x > a' \
    'cd "$d" && sort -o a src/a' 'pushd "$d"; tee a'
  expect pass 'cd "$d" && ls' 'cd "$d" && echo x > /dev/null' 'cd src && echo x > a' 'cd "$d" && sort a' \
    'echo x > a; cd "$d"'
}

@test "an unreadable option value that is not a destination still passes" {
  expect pass 'truncate -s "$n" src/a' 'touch -d "$t" src/a' 'mkdir -m "$m" src/x' 'uniq -f 1 src/a' \
    'uniq -f "$n" src/a' 'uniq -f 1 "$f"' 'curl -H"Do: $t" http://x'
  expect ask 'truncate -s "$n" "$f"' 'mkdir -m 755 "$d"' 'uniq -f 1 src/a "$f"' 'touch -d "$t" "$f"'
}

@test "single quotes inside a shell -c or eval do not make an expanded variable readable" {
  expect ask "bash -c \"sort -o '\$f' src/a\"" "bash -c \"tee '\$f'\"" "sh -c \"echo x > '\$f'\"" \
    "bash -c \"cp src/a '\$f'\"" "bash -c \"rm '\$f'\"" "eval \"tee '\$f'\"" "bash -c \"tee '\${f}'\"" \
    "bash -c \"tee '\$(echo z)'\"" "bash -c \"tee '\$1'\"" "bash -c \"sort -o'\$f' src/a\"" \
    'bash -c "tee \\$f"' "sh -c \"bash -c \\\"tee '\$f'\\\"\"" "bash -c \"tee '\$HOME/notas/a'\""
  expect pass "bash -c \"sort '\$f'\"" "eval \"echo '\$f'\"" "bash -c \"cat '\$f' > src/out\"" \
    "bash -c \"tee '\$HOME/x'\""
}

@test "a readable last destination, a sed substitution and a glued option value do not ask" {
  expect pass 'cp "$a" "$b" src/' 'rsync "$a" "$b" src/' 'sed -i "s/$a/b/" src/a' 'sed -i "s|$a|b|g" src/a' \
    'truncate -s"$n" src/a' 'truncate --size="$n" src/a' 'touch --date="$t" src/a' 'mkdir -pm "$m" src/x' \
    'mkdir -m"$m" src/x'
  expect ask 'cp "$a" src/b "$f"' 'cp "$a" "$d" -v' 'sed -i "s/a/b/w $f" src/a' 'sed -i "s/$a/b/" "$f"' \
    'sed -i "$e" src/a' 'sed -i s/$a/b/ src/a' 'truncate -s"$n" "$f"' 'mkdir -pm "$m" "$d"' \
    'touch --date="$t" "$f"'
}

@test "git subcommands that only read pass in an unreadable place; the ones that write ask" {
  expect pass 'git -C "$d" remote -v' 'git -C "$d" remote show origin' 'git -C "$d" branch' \
    'git -C "$d" branch -a' 'git -C "$d" stash list' 'git -C "$d" worktree list' 'git -C "$d" tag -l' \
    'git -C "$d" config --get a.b' 'git -C "$d" config --list' 'cd "$d" && git branch'
  expect ask 'git -C "$d" branch -D x' 'git -C "$d" branch n' 'git -C "$d" stash' 'git -C "$d" stash pop' \
    'git -C "$d" tag v1' 'git -C "$d" remote add a b' 'git -C "$d" worktree add src/w' \
    'git -C "$d" config a.b c'
}

@test "after an unreadable cd, deleting, moving, wrapped writes and git changes on relative paths ask" {
  expect ask 'cd "$d" && rm a' 'cd "$d" && rm -f a b' 'cd "$d" && mv a b' 'cd "$d" && timeout 5 tee a' \
    'cd "$d" && git rm a' 'cd "$d" && git checkout -- a' 'cd "$d" && nice -n 5 mv a b' 'pushd "$d"; rm -r .' \
    'cd "$d" && ls | xargs rm' 'cd "$d" && find . -delete' 'cd "$d" && find -delete' \
    'cd "$d" && git -C src commit -m x' 'cd "$d" && env A=1 cp src/a b'
  expect pass 'cd "$d" && rm /nonexistent/x' 'cd "$d" && rm -f /nonexistent/x' 'cd "$d" && git status' \
    'cd "$d" && git log --oneline' 'cd "$d" && timeout 5 grep x a' 'cd "$d" && git -C /nonexistent commit -m x' \
    'cd src && rm /nonexistent/x'
}

@test "a redirection attached to a directory change is checked" {
  expect ask 'cd src > "$f"' 'pushd src >> "$f"' 'popd > "$f"' 'cd src > vaults/gallinero/a'
  expect pass 'cd src > /dev/null' 'cd vaults/gallinero > /dev/null' 'popd > src/out'
}
