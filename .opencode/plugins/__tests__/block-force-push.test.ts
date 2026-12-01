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
  "echo \"git push -f origin feat > main\"",
  "printf '%s\\n' 'git push -f origin feat'",
  "echo 'git push --force-with-lease, nunca git push -f' && true",
]) {
  test(`blockForcePush (r2): allows ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}

// ── r2, acotado por la decisión 2026-12-01 (tests/test-gate-result-dual-binding.bats, `> nota.txt` ⇒ 0) ──
// La redirección a un fichero de datos simple que no vuelve a aparecer en la orden, a /dev/null|stdout|stderr
// o a &1/&2/&- no ejecuta nada: la mención pasa. Un destino que la orden reutiliza (lo ejecuta, lo lee una
// shell), un fichero oculto (~/.bashrc, .profile), una ruta (.git/hooks/…), una variable, un descriptor
// distinto de 1/2 (coproc) o un destino entre comillas no se blanquea.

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

for (const command of [
  "echo 'git push -f x' > nota.txt",
  "echo 'git push --force origin feat' >> notas.md",
  "echo 'git push -f origin feat' > /dev/null",
  "echo 'git push -f origin feat' >&2",
  "echo 'git push -f origin feat' 2>&1",
  "printf 'git push --force origin x\\n' 1>/dev/stderr",
]) {
  test(`blockForcePush (r2 destino): allows ${JSON.stringify(command)}`, async () => {
    const input = { tool: "bash", args: { command } };
    await expect(blockForcePush(input as any, {} as any)).resolves.toBeUndefined();
  });
}
