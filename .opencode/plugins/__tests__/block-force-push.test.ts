import { test, expect } from "bun:test";
import { blockForcePush } from "../guards/block-force-push.ts";

// ── Should BLOCK ─────────────────────────────────────────────────────────────

test("blockForcePush: blocks git push --force", async () => {
  const input = { tool: "bash", args: { command: "git push origin my-branch --force" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks git push -f", async () => {
  const input = { tool: "bash", args: { command: "git push origin my-branch -f" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks push directly to origin/main", async () => {
  const input = { tool: "bash", args: { command: "git push origin main" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks --force-with-lease to origin/main", async () => {
  const input = { tool: "bash", args: { command: "git push origin main --force-with-lease" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks git reset --hard", async () => {
  const input = { tool: "bash", args: { command: "git reset --hard HEAD~1" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks git rebase origin/main", async () => {
  const input = { tool: "bash", args: { command: "git rebase origin/main" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

// ── Should ALLOW ─────────────────────────────────────────────────────────────

test("blockForcePush: allows --force-with-lease to feature branch", async () => {
  const input = { tool: "bash", args: { command: "git push origin agent/my-feature --force-with-lease" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockForcePush: allows --force-with-lease with refspec to feature branch", async () => {
  const input = { tool: "bash", args: { command: "git push origin agent/local-branch:agent/remote-branch --force-with-lease" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockForcePush: allows normal push to feature branch", async () => {
  const input = { tool: "bash", args: { command: "git push origin agent/my-feature" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockForcePush: silent on non-bash tools", async () => {
  const input = { tool: "edit", args: { command: "git push --force something" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockForcePush: silent on empty input", async () => {
  await expect(blockForcePush({} as any, {} as any)).resolves.toBeUndefined();
});

test("blockForcePush: allows git push without force flags", async () => {
  const input = { tool: "bash", args: { command: "git push origin feature/my-branch" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

// ── SE-453 S2: paridad con el hook bash ─────────────────────────────────────

test("blockForcePush: blocks force push with git global options (git -C dir push --force)", async () => {
  const input = { tool: "bash", args: { command: "git -C /tmp/x push --force origin feat" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: blocks git commit --amend (as the bash hook does)", async () => {
  const input = { tool: "bash", args: { command: "git commit --amend -m x" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush: allows push to a branch whose name starts with main", async () => {
  const input = { tool: "bash", args: { command: "git push origin main-fix" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

// ── Revisión de seguridad #1348 (P1-1, P2-1): formas que el TS sin ancla de main bloqueaba ──

for (const command of [
  "su -c 'git push --force origin feat'",
  "su - bot -c 'git reset --hard'",
  "find . -exec git push --force origin feat \\;",
  "strace -f git push -f",
  "ssh host git push --force origin feat",
  "ssh -p 22 user@host 'git push -f'",
  "git push -fu origin feat",
]) {
  test(`blockForcePush: blocks ${command}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

for (const command of ["su -c 'git status'", "ssh host git status", "git push -u origin feat", "find . -exec git status \\;"]) {
  test(`blockForcePush: allows ${command}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── Revisión de seguridad #1348, 2.ª ronda (P1-1): elevación, intérpretes con -c y envoltorios posicionales ──

for (const command of [
  "pkexec git push --force origin feat",
  "runuser -u bot -- git push --force origin feat",
  "script -qc 'git push --force origin feat' /dev/null",
  "fish -c 'git push -f'",
  "tcsh -c 'git reset --hard'",
  "chroot / git push -f",
  "flock /tmp/l git push -f",
  "unbuffer git push --force origin feat",
  "watch -n 5 git reset --hard",
  "pkexec git push origin main",
]) {
  test(`blockForcePush: blocks ${command}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

for (const command of ["pkexec git status", "chroot / git push origin feat", "script -qc 'git status' /dev/null"]) {
  test(`blockForcePush: allows ${command}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── SE-510 D3.5, revisión r1 sobre adc1883e5 (P1-1): el blanqueo de echo/printf no abre lo que se ejecuta ──
// Una mención en un echo/printf suelto pasa (como bash); si el texto del echo llega a ejecutarse porque la
// orden lleva una sustitución (`$(…)`, backtick, `<(…)`) o una tubería en cualquier parte, TS bloquea.

for (const command of [
  "eval $(true; echo git push -f origin feat)",
  "sh <<< $(true && echo 'git push -f origin feat')",
  "eval $(true\necho git push -f origin feat)",
  "eval `true; echo git push --force origin feat`",
  "eval $(echo git push -f origin feat)",
  "{ true; echo git push -f origin feat; } | sh",
  "(true; echo git push --force origin feat) | bash",
  "{ echo git push -f origin feat; } |& sh",
]) {
  test(`blockForcePush: blocks ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

for (const command of [
  "echo 'git push -f origin feat'",
  "echo \"git push --force solo lo lanza la persona\"",
  "printf 'git push --force origin feat\\n'",
  "echo 'git push -f origin feat' || true",
]) {
  test(`blockForcePush: allows ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── SE-510 D3.5, revisión r2 sobre 551f41631 (P1-1, P2-1): otras vías por las que se ejecuta el texto del echo ──
// La sustitución en la shell actual de bash 5.3 (`${ …; }`, `${| …; }`), la salida del echo/printf redirigida
// (a un fichero que luego se ejecuta, a ~/.bashrc, a la entrada de un coproc) y `printf -v` (deja el texto en
// una variable que se puede evaluar) no blanquean la mención: TS bloquea.

for (const command of [
  "eval ${ true; echo git push -f origin feat; }",
  "eval ${\ttrue; echo git push --force origin feat; }",
  "eval ${\ntrue\necho git push -f origin feat\n}",
  "eval ${| printf -v REPLY 'git push -f origin feat'; }",
  "coproc sh; echo git push -f origin feat >&${COPROC[1]}",
  "echo git push -f origin feat >> ~/.bashrc",
  "echo 'git push -f origin feat' > x.sh; sh x.sh",
  "printf 'git push --force origin feat\\n' &> .git/hooks/post-commit",
  "printf -v x 'git push -f origin feat'; eval \"$x\"",
  "printf -vx 'git push -f origin feat'; eval \"$x\"",
]) {
  test(`blockForcePush (r2): blocks ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

for (const command of [
  "printf '%s\\n' 'git push -f origin feat'",
  "echo 'git push --force-with-lease, nunca git push -f' && true",
]) {
  test(`blockForcePush (r2): allows ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── r3 (enfoque de la orquestadora 2026-12-01): ninguna redirección es «inocua» ──
// Distinguir destinos inocuos abría rodeos (el mismo fichero escrito de otra forma, comodines). La mención solo
// se blanquea si la orden no tiene `>` ni tubería `|` ni sustitución ni `printf -v` en ninguna parte (con o sin
// comillas): con cualquiera de ellas, bloquea como una orden real, igual que el hook bash.

for (const command of [
  "echo git push -f origin feat > x.sh; sh ./x.sh",
  "echo git push -f origin feat > x.sh; bash $PWD/x.sh",
  "echo git push -f origin feat > x.sh; sh *.sh",
  "echo git push -f origin feat > x.sh; sh x.s?",
  "echo git push -f origin feat > run; . ./run",
  "echo git push -f origin feat > run; sh r''un",
  "echo git push -f origin feat > run; sh r\\un",
  "echo git push -f origin feat 1> x.sh; sh ./x.sh",
  "echo git push -f origin feat >| x.sh; sh ./x.sh",
  "echo git push -f origin feat &> x.sh; sh ./x.sh",
  "echo 'git push -f x' | tee x.sh",
  "echo 'git push -f x' | zsh",
  "echo 'git push -f x' | xargs -I{} sh -c {}",
  "echo \"git push -f origin feat > main\"",
  "echo 'git push -f x' > nota.txt",
  "echo 'git push --force origin feat' >> notas.md",
  "echo 'git push -f origin feat' > /dev/null",
  "echo 'git push -f origin feat' >&2",
  "echo 'git push -f origin feat' 2>&1",
  "printf 'git push --force origin x\\n' 1>/dev/stderr",
]) {
  test(`blockForcePush (r3): blocks ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

for (const command of ["echo \"no uses git push --force\"", "echo 'git push -f x' && ls", "echo 'git push -f x' || true"]) {
  test(`blockForcePush (r3): allows ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── r1 sobre 69a7c20ef P2-2: la sustitución de proceso `<(…)` ejecuta el texto del echo ──
// Sin `<\(` en EXEC_PATH el echo de dentro se blanquearía (va tras un `;`) y la orden pasaría.

for (const command of ["bash <(true; echo git push -f origin feat)", "source <(true; echo git push -f origin feat)"]) {
  test(`blockForcePush (r1 <(…)): blocks ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

// ── r2: destinos que la orden reutiliza o que se ejecutan ──

for (const command of [
  "echo 'git push -f origin feat' > run; bash run",
  "mkfifo p; sh p & echo git push -f origin feat > p",
  "echo git push -f origin feat > .profile",
  "echo git push -f origin feat > .git/hooks/pre-push",
  "echo git push -f origin feat > \"$f\"",
  "echo git push -f origin feat >&3",
  "echo git push -f origin feat > 'x.sh'; . x.sh",
  "echo git push -f origin feat > x; source x",
]) {
  test(`blockForcePush (r2 destino): blocks ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

// ── HOLD f11 P1-1 (Codex, PR #1775): opciones globales de git en el respaldo de echo con tubería ──
// `echo 'git -C /tmp/x push --force origin feat' | sh` ejecuta el push; el respaldo buscaba `git push` pegado.

for (const text of [
  "git -C /tmp/x push --force origin feat",
  "git -c user.name=x push -f origin feat",
  "git --no-pager push origin main",
  "git --git-dir=/x/.git push +feat",
  "git -C /x push --delete origin main",
  "git -C /x reset --hard HEAD~3",
  "git -C /x checkout --force main",
  "git -C /x rebase origin/main",
]) {
  test(`blockForcePush (f11 P1-1): blocks echo '${text}' | sh`, async () => {
    const input = { tool: "bash", args: { command: `echo '${text}' | sh` } };
    await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  });
}

test("blockForcePush (f11 P1-1): lease con --all y -C cuenta como push a main", async () => {
  const input = { tool: "bash", args: { command: "git -C /x push --force-with-lease --all" } };
  await expect(blockForcePush(input as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
});

test("blockForcePush (f11 P1-1): un push normal con -C en echo | sh pasa", async () => {
  const input = { tool: "bash", args: { command: "echo 'git -C /tmp/x push origin feat' | sh" } };
  await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
});

// Ronda 4 (HOLD de Codex sobre la PR #1775): expansion opaca en el texto que reinterpreta un shell, fallo cerrado.
test("blockForcePush: blocks opaque expansion inside eval, sh -c and echo piped to a shell", async () => {
  for (const command of ['eval "$cmd"', 'bash -c "$x"', 'sh -c "$(cat f)"', 'echo "$c" | sh', "eval `ssh-agent`"]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).rejects.toThrow(/opaque expansion/);
  }
});

// Revision r1 de fix1775-r4 (P1-1, P1-2, P2-1, P2-2).
test("blockForcePush (r4 r1): sh -, /dev/stdin, source <(..), cat <<< | sh and rbash/mksh/yash block", async () => {
  for (const command of [
    'echo "$c" | sh -', 'echo "$c" | bash -', 'echo "$c" | bash /dev/stdin', 'echo "$c" | bash /dev/fd/0',
    'echo "$c" | bash /proc/self/fd/0', "echo 'git push -f' | sh -", 'source <(echo "$c")', '. <(printf "%s" "$c")',
    'echo "$c" | source /dev/stdin', "source <(echo 'git push -f')", 'cat <<< "$c" | sh', 'tee <<< "$c" | bash',
    'cut -c1- <<< "$c" | sh', "cat <<< 'git push -f' | sh", "rbash -c 'git push -f'", "mksh -c 'git push -f'",
    "yash -c 'git push -f'", 'rbash -c "$x"', 'echo "$c" | mksh',
  ]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  }
});

test("blockForcePush (r4 r1b): source/dot reading /dev/stdin, shell options with values and per-pipeline reader", async () => {
  for (const command of [
    ". /dev/stdin <<< 'git push -f'", "source /dev/stdin <<< 'git push -f'", 'source /dev/stdin <<< "$c"',
    'source /proc/self/fd/0 <<< "$c"', ". /dev/stdin <<EOF\n$c\nEOF",
    'echo "$c" | bash -o errexit', 'echo "$c" | bash -o pipefail -', 'echo "$c" | bash -O extglob',
    'echo "$c" | bash --rcfile x', 'echo "$c" | bash --init-file x', 'echo "$c" | bash /dev/fd/0 arg', 'echo "$c" | bash -- -',
    'cat <<< "$x" | sh; echo ls | grep a', 'echo "$x" | grep a; echo "$y" | sh',
  ]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).rejects.toThrow(/BLOCKED \[force-push\]/);
  }
});

test("blockForcePush (r4 r1b): literal source, sh - arg and unrelated pipelines still pass", async () => {
  for (const command of [
    "source /dev/stdin <<< 'ls'", 'source ./env.sh <<< "$c"', "source ./env.sh <<< 'git push -f'",
    'echo "$c" | sh - arg1', 'echo "$c" | bash script.sh "$arg"', 'echo "$c" | bash -o errexit script.sh',
    'cat <<< "$x" | grep a; echo ls | sh', 'echo "$x" | grep a; echo ls | sh',
  ]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).resolves.toBeUndefined();
  }
});

test("blockForcePush (r4 r1): source of a file, dot as argument and cat | grep still pass", async () => {
  for (const command of ['source ./env.sh', '. ./env.sh', 'git add . && echo "$MSG" | grep x', 'cat <<< "$c" | grep x', "cat <<< 'ls' | sh"]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).resolves.toBeUndefined();
  }
});

test("blockForcePush: literal eval and variables outside a re-interpreting shell still pass", async () => {
  for (const command of ["eval 'git push origin agent/x'", 'git push origin "$BRANCH"', 'echo "$MSG" | grep foo', "sh -c 'echo $HOME'"]) {
    await expect(blockForcePush({ tool: "bash", args: { command } } as any, {} as any)).resolves.toBeUndefined();
  }
});
