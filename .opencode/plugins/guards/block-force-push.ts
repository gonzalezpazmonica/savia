// block-force-push.ts — SPEC-OC-01, SE-453 S2 (paridad con el hook bash)
//
// Blocks destructive git operations: force-push, push to main/master,
// amend, hard reset. Port of `.opencode/hooks/block-force-push.sh`.
// SE-453: the git-command anchor (GIT_AT) is the same as in the bash hook, so
// `git -C dir push --force` and `git commit --amend` block in both bindings.
// Checked against the bash hook with the same inputs in tests/test-gate-result-dual-binding.bats.
//
// Reference: docs/rules/domain/autonomous-safety.md
// Reference: docs/rules/domain/critical-rules-extended.md (Rule 13)

import { extractToolName, extractCommand, type ToolInput, type ToolOutput } from "../lib/hook-input.ts";

// Start of a real git command: at the beginning of a line, after a separator, inside a subshell or
// inside `bash -c "…"`/`bash -lc`/`sh -c '…'`/`fish`/`tcsh`/`csh -c`/`script -qc`/`eval`/`su -c`/`ssh host`/`find -exec`, with what may precede it (VAR=value, wrappers such as
// env/command/sudo/doas/pkexec/runuser/nohup/time/exec/xargs/nice/ionice/stdbuf/setsid/timeout/strace/ltrace/unbuffer/watch with their options,
// chroot/flock with their positional argument —
// `sudo -u x`, `env -i`, `timeout -s KILL 30` —, then, do, if, !, {), a path or a backslash before git
// (`/usr/bin/git`, `\git`) and git global options (-C dir, -c key=value, --no-pager…).
// A mention inside a message or an echo does not match. Same grammar as the bash hook's GIT_AT.
// Flag m: `^` matches at every line start, like the bash hook's grep (one line at a time); S is the
// whitespace that does not cross a newline, so no rule spans two lines (grep cannot either).
// No word can be read two ways (a wrapper option argument is never a prefix word, the value of -c/-C
// never starts with `-`): an ambiguous grammar backtracks exponentially in V8 (`nice -n 5 -n 5 …`,
// `git -c -a -c -a …`), which would hang the guard; grep has no such problem.
const S = String.raw`[^\S\n]`;
const NUM = String.raw`[0-9][0-9.]*[smhd]?`;
const WRAPPERS = String.raw`env|command|sudo|doas|pkexec|runuser|nohup|time|exec|xargs|nice|ionice|stdbuf|setsid|timeout|strace|ltrace|unbuffer|watch`;
// Wrappers whose first non-option word is not the command (`chroot /`, `flock file`); their options take no argument,
// so each word has one reading (`flock -w 5 f git` is a known limit).
const POSITIONAL = String.raw`flock|chroot`;
const PREFIX_WORD = String.raw`(?:[A-Za-z_][A-Za-z0-9_]*=|(?:${WRAPPERS}|${POSITIONAL}|then|do|else|if|elif|while|until|${NUM}|!|\{)(?:${S}|$))`;
const WRAPPER = String.raw`(?:${WRAPPERS})(?:${S}+-\S+(?:${S}+(?!${PREFIX_WORD})[^-\s]\S*)?)*`;
// `su [-l|-|user]… -c '…'` and `ssh [-opt [arg]]… host '…'` run a command like `sh -c` does; `-exec`/`-execdir`
// of find start one too. Each option word starts with `-` and each other word does not, so these stay unambiguous.
const SU = String.raw`su(?:${S}+(?:-[A-Za-z-]*|[^-\s"']\S*))*${S}+(?:-[A-Za-z]*c|--command)`;
const SSH = String.raw`ssh(?:${S}+-\S+(?:${S}+[^-\s]\S*)?)*${S}+[^-\s"']\S*`;
const GIT_AT =
  String.raw`(?:^|[;&|(\x60]|\$\(|${S}-exec(?:dir)?${S}|\b(?:(?:(?:ba|z|da|k|t?c|fi)?sh|script)(?:${S}+-[A-Za-z]+)*${S}+-[A-Za-z]*c|eval|${SU}|${SSH})${S}+["']?)${S}*` +
  String.raw`(?:(?:[A-Za-z_][A-Za-z0-9_]*=\S*|${WRAPPER}|timeout${S}+(?!${NUM}(?:${S}|$))[^-\s]\S*|(?:${POSITIONAL})(?:${S}+-\S+)*${S}+(?!${PREFIX_WORD})[^-\s]\S*|${NUM}|then|do|else|if|elif|while|until|!|\{)${S}+)*` +
  String.raw`(?:\\|\S*/)?git` +
  String.raw`(?:(?:${S}+(?:-C|-c|--git-dir|--work-tree)${S}+(?:"[^"\n]*"|'[^'\n]*'|[^-\s]\S*))|(?:${S}+--?[A-Za-z][A-Za-z-]*(?:=\S+)?))*${S}+`;
// End of an option or a branch name: whitespace, end of line, separator or closing quote.
const END = String.raw`(?:${S}|$|[;&|)"'\x60])`;
// Whitespace inside a character class, without the newline.
const WS = String.raw`\t\v\f\r `;
const rx = (body: string) => new RegExp(GIT_AT + body, "im");

const FORCE_WITH_LEASE = rx(String.raw`push${S}+.*--force-with-lease`);
// Never matches --force-with-lease, so a hit is a real --force/-f even if another push in the command
// uses the lease (SE-453: the lease no longer exempts the whole command). A `+branch` refspec forces too.
// Short flags may be combined (`-fu`, `-uf`): any single-dash cluster of letters with an `f` forces.
// `--mirror` forces too (it force-updates and deletes remote refs).
const BARE_FORCE = rx(String.raw`push${S}+(?:[^;&|\n]*[${WS}])?(?:(?:--force|--mirror|-[A-Za-z]*f[A-Za-z]*)${END}|["']?\+\S)`);
// main/master as a destination: a bare word, after `:`, `+` or a quote, or after refs/heads/, heads/
// (git resolves it to refs/heads/) or refs/remotes/<remote>/; `main-fix` and `feature/main` do not match.
// `--all` updates main without naming it, so with the lease it counts as a push to main.
// Unanchored on purpose (same as IS_PUSH_TO_MAIN in the bash hook): it only counts together with the anchored
// FORCE_WITH_LEASE, so the lease and the mention of main may sit in different commands of one line (safe side).
// HOLD f11 P1-1: `git -C dir push --force` dentro de un echo con tubería se ejecuta; la subórden no va pegada a
// `git`, así que las reglas sin ancla admiten las opciones globales (misma gramática que el final de GIT_AT).
const GIT_OPTS = String.raw`(?:(?:${S}+(?:-C|-c|--git-dir|--work-tree)${S}+(?:"[^"\n]*"|'[^'\n]*'|[^-\s]\S*))|(?:${S}+--?[A-Za-z][A-Za-z-]*(?:=\S+)?))*`;
const GITSUB = String.raw`git${GIT_OPTS}${S}+`;
const PUSH_MENTIONS_MAIN = new RegExp(
  String.raw`${GITSUB}push${S}+.*(?:^|[${WS}:+"']|(?:refs/|[${WS}:+"'])heads/|refs/remotes/[^/\s]+/)(?:main|master)(?:[${WS}:;&|)"'\x60]|$)` +
    String.raw`|${GITSUB}push${S}+(?:[^;&|\n]*[${WS}])?--all${END}`,
  "im",
);
// main/master as the destination of a push in this same command (without crossing ;, & or |):
// `origin main`, `HEAD:main`, `+main`, `refs/heads/main`, `heads/main`, `main:main`, `'main'`.
const PUSH_MAIN = String.raw`push${S}+(?:[^;&|\n]*(?:[${WS}:+"']|(?:refs/|[${WS}:+"'])heads/|refs/remotes/[^/\s]+/))?(?:main|master)(?:[${WS}:]|$|[;&|)"'\x60])`;

const ANCHORED_RULES: Array<{ rx: RegExp; msg: string }> = [
  {
    rx: rx(PUSH_MAIN),
    msg: "Cannot push directly to main/master. Use a feature branch and PR.",
  },
  {
    rx: rx(String.raw`commit${S}+.*--amend`),
    msg: "git commit --amend can destroy previous commits. Create a new commit.",
  },
  {
    rx: rx(String.raw`reset${S}+--hard`),
    msg: "git reset --hard blocked. It destroys working directory changes.",
  },
];

// OpenCode-only rules (stricter than the bash hook; kept from SPEC-OC-01).
// Floor: the unanchored rules of the TS port in main, so a prefix missing from WRAPPERS (`watch '…'`,
// `firejail`, `proxychains`…) never blocks less than before SE-453 (security review #1348, round 3, P1-1).
// Unlike main, no rule crosses a newline and `main-fix` does not count as main. They run on the command with
// the literal arguments of echo/printf blanked (see blankEchoMentions): a mention there is printed, not run,
// and the bash hook lets it pass (operator decision 2026-12-01, SE-510 D3.5: the bash verdict rules).
const FLOOR_RULES: Array<{ rx: RegExp; msg: string }> = [
  {
    rx: new RegExp(String.raw`${GITSUB}push${S}+(?:.*${S})?(?:--force(?!-with-lease)|--mirror|-[A-Za-z]*f[A-Za-z]*)(?:${S}|$)`, "im"),
    msg: "git push --force blocked. Use --force-with-lease instead.",
  },
  {
    // `+rama` / `:+rama` refspecs force too (same as BARE_FORCE; the floor also sees mentions that can run).
    rx: new RegExp(String.raw`${GITSUB}push${S}+(?:.*[${WS}:"'])?\+\S`, "im"),
    msg: "git push +refspec (force) blocked. Use --force-with-lease instead.",
  },
  {
    rx: new RegExp(String.raw`${GITSUB}push${S}+(?:.*${S})?origin${S}+(?:main|master)(?![\w./-])`, "im"),
    msg: "Cannot push directly to origin/main or origin/master. Use a feature branch and PR.",
  },
  {
    // Any refspec whose destination is main/master (`HEAD:main`, `x:refs/heads/main`, `+main`, bare `main`), also
    // inside quoted text piped to an interpreter. `main-fix` and `feature/main` do not match.
    rx: new RegExp(
      String.raw`${GITSUB}push${S}+[^;&|\n]*(?:^|[${WS}:+"'])(?:refs/heads/|heads/|refs/remotes/[^/\s]+/)?(?:main|master)(?![\w./-])`,
      "im",
    ),
    msg: "Cannot push a refspec to main/master. Use a feature branch and PR.",
  },
  {
    rx: new RegExp(String.raw`${GITSUB}reset${S}+--hard`, "im"),
    msg: "git reset --hard blocked. It destroys working directory changes.",
  },
  {
    rx: new RegExp(String.raw`${GITSUB}push${S}+.*--delete${S}+origin${S}+main`, "i"),
    msg: "Cannot delete origin/main branch.",
  },
  {
    rx: new RegExp(String.raw`${GITSUB}checkout${S}+--force`, "i"),
    msg: "git checkout --force blocked. It destroys working directory changes.",
  },
  {
    rx: new RegExp(String.raw`${GITSUB}rebase${S}+origin/(?:main|master)`, "i"),
    msg: "Cannot rebase onto origin/main or origin/master. Use merge instead.",
  },
];

// A simple command that is echo/printf, optionally after shell keywords, `(`, `{`, `!`, builtin/command or a path.
const ECHO_HEAD = new RegExp(
  String.raw`^${S}*(?:(?:then|do|else|elif|if|while|until|!|\{|\()${S}*)*(?:(?:builtin|command)${S}+)?(?:\S*/)?(?:echo|printf)(?:${S}|$)`,
);
// Anything through which the text of an echo/printf may get run, anywhere in the command, quoted or not: an
// output redirection (`>`, `>>`, `>|`, `&>`, `>&`: a file run later, ~/.bashrc, a coproc's input), a pipe
// (`| sh`, `| tee`, `| xargs`, `|&`; `||` is not a pipe), a substitution (`$(`, backtick, `<(`, `>(`, bash 5.3
// `${ …; }` / `${| …; }`) or `printf -v` (the text lands in a variable that can be evaluated). With any of them
// no mention is blanked: it blocks like a real command (fail-closed; telling harmless targets apart opened
// bypasses in three review rounds). Same expression as EXEC_PATH in the bash hook.
const EXEC_PATH = new RegExp(String.raw`>|(?:^|[^|])\|(?!\|)|\$\(|\x60|<\(|\$\{(?:\s|\||$)|printf${S}+["']?-v`, "m");

// Blanks (keeping newlines) each echo/printf simple command, unless the command matches EXEC_PATH.
// Simple commands end at an unquoted `;`, `&`, `&&`, `||` or newline (`<&` is a redirection, not a separator).
// Quotes and backslashes follow the shell; an unterminated quote runs to the end.
function blankEchoMentions(cmd: string): string {
  if (EXEC_PATH.test(cmd)) return cmd;
  const out = cmd.split("");
  let start = 0;
  let quote = "";
  const close = (end: number) => {
    if (ECHO_HEAD.test(cmd.slice(start, end))) {
      for (let k = start; k < end; k++) if (out[k] !== "\n") out[k] = " ";
    }
  };
  let i = 0;
  while (i < cmd.length) {
    const ch = cmd[i];
    if (quote) {
      if (ch === quote) quote = "";
      else if (ch === "\\" && quote === '"') i++;
      i++;
      continue;
    }
    if (ch === "\\") {
      i += 2;
      continue;
    }
    if (ch === "'" || ch === '"') {
      quote = ch;
      i++;
      continue;
    }
    if ((ch === "&" && cmd[i - 1] !== "<") || ch === ";" || ch === "|" || ch === "\n") {
      close(i);
      i += (ch === "&" || ch === "|") && cmd[i + 1] === ch ? 2 : 1;
      start = i;
      continue;
    }
    i++;
  }
  close(cmd.length);
  return out.join("");
}

// ── Análisis por palabras de shell (HOLD de Codex sobre la PR #1775, ronda 3, P1) ─────────────────────────────
// Las regex de arriba no entienden argumentos compuestos (`git -c user.name='x y' push --force`). Cierra la clase:
// la orden se separa en palabras como lo haría el shell (comillas, barra invertida, separadores, redirección,
// heredoc, comentario) y se analiza sobre las palabras. El texto que se pasa a sh/bash/zsh/eval/su/ssh/script
// y el de echo/printf cuando la orden tiene una vía de ejecución (EXEC_PATH) se separa de nuevo, de forma
// recursiva con tope. Comillas sin cerrar o tope excedido: bloquea. Misma gramática que
// .claude/hooks/lib/git-guard-shellparse.py; los dos se prueban con la misma tabla
// (tests/hooks/test-block-force-push-tokenizer.bats).
const MAX_DEPTH = 5;
const SEP = ";&|()`\n";
const INTERPRETERS = new Set([
  "sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "ash", "rbash", "mksh", "yash", "eval", "su", "ssh", "script",
]);
const WORD_WRAPPERS = new Set([
  "env", "command", "builtin", "sudo", "doas", "pkexec", "runuser", "nohup", "time", "exec", "xargs", "nice",
  "ionice", "stdbuf", "setsid", "timeout", "strace", "ltrace", "unbuffer", "watch", "flock", "chroot", "find",
  "parallel", "firejail", "proxychains", "then", "do", "else", "if", "elif", "while", "until", "!", "{",
]);
const VALUE_OPTS = new Set(["-c", "-C", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--attr-source"]);
const ASSIGN = /^[A-Za-z_][A-Za-z0-9_]*=/;
// La sustitución (`$(`, comilla invertida) cuenta como vía de ejecución solo si shellWords la reconoce como real
// (info.sub); una comilla invertida literal (comillas simples, escapada, heredoc sin interpolar) no lo es.
const WORD_EXEC_PATH = />|(?:^|[^|])\|(?:[^|]|$)|<\(|\$\{(?:\s|\||$)|printf\s+["']?-v/;

// Marcador de una expansión opaca (variable, sustitución de orden, comilla invertida) dentro de una palabra: su valor
// no se puede resolver de forma estática. Ronda 4 de Codex sobre la PR #1775: regla sintáctica, fallo cerrado. Si el
// texto que un shell va a reinterpretar (eval, sh -c, tubería o here-string a un shell) lleva un marcador, bloquea.
// Mismo criterio que .claude/hooks/lib/git-guard-shellparse.py. Defensa de fondo: la protección de main en GitHub ya
// prohíbe el force push y el borrado, también a los administradores; el guard protege el resto de ramas y adelanta el error.
const MARK = "\u0000";
const SHELLS = new Set(["sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "ash", "rbash", "mksh", "yash"]);
// Argumentos que significan «lee el programa de la entrada estándar» (`sh -`, `bash /dev/stdin`).
const STDIN_PATHS = new Set(["-", "/dev/stdin", "/dev/fd/0", "/proc/self/fd/0"]);
const SOURCERS = new Set(["source", "."]);
// ssh: opciones que consumen el argumento siguiente (el primer no-opción restante es el host; lo demás, la orden remota).
const SSH_VALUE_OPTS = new Set("bcDEeFIiJLlmOopQRSWw".split(""));
const OPAQUE_MSG =
  "opaque expansion ($VAR, ${..}, $(..) or backticks) inside text that a shell will re-interpret (eval, sh -c, bash -c, " +
  "zsh -c, ssh, su -c, pipe or here-string to a shell): its value cannot be resolved statically, so it is blocked " +
  "(fail-closed). Write the command literally, without eval or sh -c over variables.";

// Orden simple: palabras sin comillas; `stdin` marca (por índice) las que un shell leerá por la entrada estándar
// (cuerpo de heredoc, here-string) y si llevan una expansión opaca.
// `grp` identifica la lista (tubería) a la que pertenece: `;`, `&&`, `||`, `&` y el salto de línea la cortan.
type Cmd = string[] & { stdin?: Map<number, boolean>; grp?: number };

function pushStdin(cur: Cmd, word: string, opaque: boolean): void {
  (cur.stdin ??= new Map()).set(cur.length, opaque);
  cur.push(word);
}

// Índice tras la expansión de parámetro ($x, ${..}, $1, $@...) que abre s[j]; null si no abre ninguna.
function varEnd(s: string, j: number): number | null {
  const nx = s[j + 1] ?? "";
  if (/^[A-Za-z_]$/.test(nx)) {
    let k = j + 2;
    while (k < s.length && /[A-Za-z0-9_]/.test(s[k])) k++;
    return k;
  }
  if (nx !== "" && "0123456789@*#?!$-".includes(nx)) return j + 2;
  if (nx === "{") {
    let depth = 0;
    for (let k = j + 1; k < s.length; k++) {
      if (s[k] === "{") depth++;
      else if (s[k] === "}" && --depth === 0) return k + 1;
    }
    return s.length;
  }
  return null;
}

// true si el cuerpo de un heredoc sin comillas lleva una expansión real ($x, ${..}, $(..), comilla invertida).
function hasOpaque(body: string): boolean {
  let j = 0;
  while (j < body.length) {
    const c = body[j];
    if (c === "\\") j += 2;
    else if (c === "`" || (c === "$" && (body[j + 1] === "(" || varEnd(body, j) !== null))) return true;
    else j++;
  }
  return false;
}

class Unterminated extends Error {}

// Índice tras la comilla invertida que cierra la abierta en k (sin cerrar => Unterminated).
function skipBt(s: string, k: number): number {
  const n = s.length;
  let j = k + 1;
  while (j < n && s[j] !== "`") j += s[j] === "\\" ? 2 : 1;
  if (j >= n) throw new Unterminated();
  return j + 1;
}

// Índice tras las comillas dobles abiertas en k; anida `$(...)` y comillas invertidas como el shell.
function skipDq(s: string, k: number): number {
  const n = s.length;
  let j = k + 1;
  while (j < n && s[j] !== '"') {
    if (s[j] === "\\") j += 2;
    else if (s[j] === "$" && s[j + 1] === "(") j = skipSub(s, j);
    else if (s[j] === "`") j = skipBt(s, j);
    else j++;
  }
  if (j >= n) throw new Unterminated();
  return j + 1;
}

// Índice tras el `)` que cierra el `$(` de k. Comillas, anidamiento y heredocs (su cuerpo es literal).
function skipSub(s: string, k: number): number {
  const n = s.length;
  let j = k + 2;
  let depth = 1;
  let pending: Array<[string, boolean]> = [];
  while (j < n) {
    const c = s[j];
    if (c === "\\") j += 2;
    else if (c === "'") {
      const e = s.indexOf("'", j + 1);
      if (e < 0) throw new Unterminated();
      j = e + 1;
    } else if (c === '"') j = skipDq(s, j);
    else if (c === "`") j = skipBt(s, j);
    else if (c === "$" && s[j + 1] === "(") j = skipSub(s, j);
    else if (c === "(") {
      depth++;
      j++;
    } else if (c === ")") {
      depth--;
      j++;
      if (depth === 0) return j;
    } else if (s.startsWith("<<", j) && !s.startsWith("<<<", j)) {
      j += 2;
      const strip = s[j] === "-";
      if (strip) j++;
      while (j < n && (s[j] === " " || s[j] === "\t")) j++;
      const e = skipWord(s, j);
      pending.push([s.slice(j, e).replace(/['"\\]/g, ""), strip]);
      j = e;
    } else if (c === "\n" && pending.length) {
      j++;
      for (const [delim, strip] of pending) {
        while (j < n) {
          const e = s.indexOf("\n", j);
          const line = e < 0 ? s.slice(j) : s.slice(j, e);
          j = e < 0 ? n : e + 1;
          if ((strip ? line.replace(/^\t+/, "") : line) === delim) break;
        }
      }
      pending = [];
    } else j++;
  }
  throw new Unterminated();
}

// Índice tras la palabra que empieza en k (respeta comillas y barra invertida; sin cerrar => Unterminated).
function skipWord(s: string, k: number): number {
  const n = s.length;
  while (k < n && !" \t\r\n".includes(s[k]) && !SEP.includes(s[k]) && !"<>".includes(s[k])) {
    const c = s[k];
    if (c === "\\") k += 2;
    else if (c === "'") {
      const e = s.indexOf("'", k + 1);
      if (e < 0) throw new Unterminated();
      k = e + 1;
    } else if (c === '"') k = skipDq(s, k);
    else k++;
  }
  return k;
}

// Órdenes de las sustituciones reales (`$(...)`, comilla invertida sin escapar) del cuerpo de un heredoc sin comillas.
function bodySubs(body: string, info: { sub: boolean }): string[][] {
  const cmds: string[][] = [];
  let j = 0;
  while (j < body.length) {
    const c = body[j];
    if (c === "\\") j += 2;
    else if (c === "`") {
      const e = skipBt(body, j);
      info.sub = true;
      cmds.push(...shellWords(body.slice(j + 1, e - 1), info));
      j = e;
    } else if (c === "$" && body[j + 1] === "(") {
      const e = skipSub(body, j);
      info.sub = true;
      cmds.push(...shellWords(body.slice(j + 2, e - 1), info));
      j = e;
    } else j++;
  }
  return cmds;
}

// Lista de órdenes simples; cada una es una lista de palabras sin comillas. Un cuerpo de heredoc es una palabra.
function shellWords(s: string, info: { sub: boolean; grp?: number } = { sub: false }): Cmd[] {
  const cmds: Cmd[] = [];
  let cur: Cmd = [];
  let i = 0;
  const n = s.length;
  let buf = "";
  let has = false;
  let pending: Array<[string, boolean, boolean]> = []; // (delimitador, quitar tabuladores, delimitador entre comillas)
  let grp = (info.grp = (info.grp ?? 0) + 1);
  const newGroup = () => {
    grp = info.grp = (info.grp ?? 0) + 1;
  };
  const flush = () => {
    if (has) cur.push(buf);
    buf = "";
    has = false;
  };
  const endCmd = () => {
    flush();
    if (cur.length) {
      cur.grp = grp;
      cmds.push(cur);
    }
    cur = [];
  };
  while (i < n) {
    const c = s[i];
    if (c === "\\") {
      if (i + 1 < n && s[i + 1] === "\n") {
        i += 2;
        continue;
      }
      if (i + 1 < n) {
        buf += s[i + 1];
        has = true;
      }
      i += 2;
      continue;
    }
    if (c === "'") {
      const e = s.indexOf("'", i + 1);
      if (e < 0) throw new Unterminated();
      buf += s.slice(i + 1, e);
      has = true;
      i = e + 1;
      continue;
    }
    if (c === "$" && s[i + 1] === "'") {
      let j = i + 2;
      while (j < n && s[j] !== "'") j += s[j] === "\\" ? 2 : 1;
      if (j >= n) throw new Unterminated();
      buf += s.slice(i + 2, j);
      has = true;
      i = j + 1;
      continue;
    }
    if (c === '"') {
      let j = i + 1;
      let out = "";
      while (j < n && s[j] !== '"') {
        if (s[j] === "$" && s[j + 1] === "(") {
          // sustitución real: su contenido es otra orden; en la palabra queda un marcador
          const e = skipSub(s, j);
          info.sub = true;
          cmds.push(...shellWords(s.slice(j + 2, e - 1), info));
          out += MARK;
          j = e;
        } else if (s[j] === "`") {
          const e = skipBt(s, j);
          info.sub = true;
          cmds.push(...shellWords(s.slice(j + 1, e - 1), info));
          out += MARK;
          j = e;
        } else if (s[j] === "$" && varEnd(s, j) !== null) {
          out += MARK;
          j = varEnd(s, j) as number;
        } else if (s[j] === "\\" && j + 1 < n) {
          if ('"\\$`'.includes(s[j + 1])) out += s[j + 1];
          else if (s[j + 1] !== "\n") out += s.slice(j, j + 2);
          j += 2;
        } else {
          out += s[j];
          j++;
        }
      }
      if (j >= n) throw new Unterminated();
      buf += out;
      has = true;
      i = j + 1;
      continue;
    }
    if (c === "#" && !has) {
      while (i < n && s[i] !== "\n") i++;
      continue;
    }
    if (c === "\n") {
      flush();
      i++;
      if (pending.length) {
        // los cuerpos de heredoc se adjuntan a la orden que los abrió
        for (const [delim, strip, quoted] of pending) {
          const body: string[] = [];
          while (i < n) {
            const e = s.indexOf("\n", i);
            const line = e < 0 ? s.slice(i) : s.slice(i, e);
            i = e < 0 ? n : e + 1;
            if ((strip ? line.replace(/^\t+/, "") : line) === delim) break;
            body.push(line);
          }
          const text = body.join("\n");
          pushStdin(cur, text, !quoted && hasOpaque(text));
          if (!quoted) cmds.push(...bodySubs(text, info));
        }
        pending = [];
      }
      endCmd();
      newGroup();
      continue;
    }
    if (" \t\r".includes(c)) {
      flush();
      i++;
      continue;
    }
    if (c === "`") {
      // sustitución con comilla invertida: su contenido es otra orden; en la actual queda un marcador
      const e = skipBt(s, i);
      info.sub = true;
      cmds.push(...shellWords(s.slice(i + 1, e - 1), info));
      buf += MARK;
      has = true;
      i = e;
      continue;
    }
    if (c === "$" && s[i + 1] === "(") {
      // como la comilla invertida: contenido aparte y marcador en la orden actual
      const e = skipSub(s, i);
      info.sub = true;
      cmds.push(...shellWords(s.slice(i + 2, e - 1), info));
      buf += MARK;
      has = true;
      i = e;
      continue;
    }
    if (c === "$" && varEnd(s, i) !== null) {
      buf += MARK;
      has = true;
      i = varEnd(s, i) as number;
      continue;
    }
    if (SEP.includes(c)) {
      endCmd();
      const pipe = c === "|" && s[i + 1] !== "|" && s[i - 1] !== "|";
      if (c === ";" || (c === "&" && s[i - 1] !== "|") || (c === "|" && !pipe)) newGroup();
      i++;
      continue;
    }
    if (c === "<" || c === ">") {
      flush();
      let j = i;
      while (j < n && (s[j] === "<" || s[j] === ">")) j++;
      const op = s.slice(i, j);
      if (s[j] === "&") j++;
      if (s[j] === "(") {
        // <( >( sustitución de proceso
        endCmd();
        i = j + 1;
        continue;
      }
      let k = j;
      while (k < n && (s[k] === " " || s[k] === "\t")) k++;
      if (op.startsWith("<<") && !op.startsWith("<<<")) {
        const e = skipWord(s, k);
        const delim = s.slice(k, e).replace(/['"\\]/g, "");
        pending.push([delim, op === "<<-", delim !== s.slice(k, e)]);
        i = e;
        continue;
      }
      if (op === "<<<" && k < n && !SEP.includes(s[k]) && s[k] !== "<" && s[k] !== ">") {
        // here-string: su palabra es texto que recibe la orden (un intérprete lo ejecuta)
        const e = skipWord(s, k);
        for (const ws of shellWords(s.slice(k, e), info)) {
          const word = ws.join(" ");
          pushStdin(cur, word, word.includes(MARK));
        }
        i = e;
        continue;
      }
      // el destino de la redirección no es un argumento de la orden
      i = k < n && !SEP.includes(s[k]) && s[k] !== "<" && s[k] !== ">" ? skipWord(s, k) : k;
      continue;
    }
    buf += c;
    has = true;
    i++;
  }
  endCmd();
  return cmds;
}

const baseName = (w: string) => w.slice(w.lastIndexOf("/") + 1);

function destIsMain(arg: string): boolean {
  let d = arg.includes(":") ? arg.slice(arg.lastIndexOf(":") + 1) : arg;
  d = d.replace(/^\++/, "");
  if (d.startsWith("refs/heads/")) d = d.slice("refs/heads/".length);
  else if (d.startsWith("heads/")) d = d.slice("heads/".length);
  else {
    const m = /^refs\/remotes\/[^/]+\/(.*)$/.exec(d);
    if (m) d = m[1];
  }
  return d === "main" || d === "master";
}

// args: palabras tras `git`. Devuelve el motivo del bloqueo o null.
function analyzeGit(args: string[]): string | null {
  let i = 0;
  while (i < args.length && args[i].startsWith("-")) i += VALUE_OPTS.has(args[i]) ? 2 : 1;
  if (i >= args.length) return null;
  const sub = args[i];
  const rest = args.slice(i + 1);
  if (sub === "push") {
    let force = false;
    let lease = false;
    let all = false;
    let main = false;
    for (const a of rest) {
      if (a.startsWith("--force-with-lease")) lease = true;
      else if (a === "--force" || a === "--mirror" || /^-[A-Za-z]*f[A-Za-z]*$/.test(a)) force = true;
      else if (a === "--all") all = true;
      else if (!a.startsWith("-")) {
        if (a.startsWith("+") || a.includes(":+")) force = true;
        if (destIsMain(a)) main = true;
      }
    }
    if (force) return "git push --force blocked. Use --force-with-lease instead.";
    if (main) return "Cannot push directly to main/master. Use a feature branch and PR.";
    if (lease && all) return "Cannot force-push to main/master. Create a branch.";
  } else if (sub === "commit" && rest.includes("--amend")) {
    return "git commit --amend can destroy previous commits. Create a new commit.";
  } else if (sub === "reset" && rest.includes("--hard")) {
    return "git reset --hard blocked. It destroys working directory changes.";
  }
  return null;
}

function analyzeWords(s: string, depth = 0, top = true): string | null {
  if (depth > MAX_DEPTH) return "shell nesting too deep (fail-closed)";
  let cmds: Cmd[];
  const info = { sub: false };
  try {
    cmds = shellWords(s, info);
  } catch (e) {
    if (!(e instanceof Unterminated)) throw e;
    if (top || /git/i.test(s)) return "unterminated quote: command cannot be analysed (fail-closed)";
    return null;
  }
  const execPath = WORD_EXEC_PATH.test(s) || info.sub;
  const readers = new Set(cmds.filter(readsStdinShell).map((c) => c.grp));
  for (const cmd of cmds) {
    const r = analyzeCmd(cmd, depth, execPath, readers.has(cmd.grp));
    if (r) return r;
  }
  return null;
}

const isOpt = (w: string) => w.startsWith("-") && w.length > 1;
// `-c`, `-lc`, `-ec`... de un shell (no `--opción`).
const cFlag = (w: string) => w.startsWith("-") && !w.startsWith("--") && w.slice(1).includes("c");

// args: palabras tras el intérprete; sf: marca de entrada estándar (undefined = no lo es, boolean = lleva expansión opaca).
function shellScriptWord(args: string[], sf: Array<boolean | undefined>): string | null {
  for (let j = 0; j < args.length; j++) {
    if (sf[j] !== undefined) continue;
    if (cFlag(args[j])) {
      for (const x of args.slice(j + 1)) if (!isOpt(x)) return x;
      return null;
    }
  }
  return null;
}

// Palabras de la orden remota de ssh: lo que sigue al host (primer no-opción que no es valor de una opción).
function sshRemoteWords(args: string[]): string[] {
  let j = 0;
  while (j < args.length) {
    const a = args[j];
    if (isOpt(a)) j += a.length === 2 && SSH_VALUE_OPTS.has(a[1]) ? 2 : 1;
    else return args.slice(j + 1);
  }
  return [];
}

const stdinFlags = (cmd: Cmd, from: number): Array<boolean | undefined> =>
  cmd.slice(from).map((_, k) => cmd.stdin?.get(from + k));

// Un shell que leerá la entrada estándar como programa (`| sh`, `| sh -`, `| bash /dev/stdin`, `| bash -s`,
// `| xargs sh`, `source <(..)`, sin -c ni script).
function readsStdinShell(cmd: Cmd): boolean {
  for (let i = 0; i < cmd.length; i++) {
    if (cmd.stdin?.has(i)) continue;
    if (SOURCERS.has(baseName(cmd[i])) && cmd.slice(0, i).every((x, k) => cmd.stdin?.has(k) || ASSIGN.test(x) || WORD_WRAPPERS.has(baseName(x)))) {
      const sfs = stdinFlags(cmd, i + 1);
      return !cmd.slice(i + 1).some((a, k) => sfs[k] === undefined && !STDIN_PATHS.has(a));
    }
    if (!SHELLS.has(baseName(cmd[i]))) continue;
    const args = cmd.slice(i + 1);
    const sf = stdinFlags(cmd, i + 1);
    if (cmd.slice(0, i).some((x) => baseName(x) === "xargs")) return true;
    if (args.some((a, k) => sf[k] === undefined && cFlag(a))) return false;
    if (args.includes("-s")) return true;
    // el programa es el primer posicional: lector si es la entrada estándar o no hay ninguno. `-` y `--` cierran las
    // opciones; el valor de -o/-O/+o/--rcfile/--init-file no es un posicional.
    let end = false;
    let skip = false;
    for (let k = 0; k < args.length; k++) {
      const a = args[k];
      if (sf[k] !== undefined) continue;
      if (skip) skip = false;
      else if (end) return STDIN_PATHS.has(a);
      else if (a === "-" || a === "--") end = true;
      else if (a === "--rcfile" || a === "--init-file" || (/^[-+]/.test(a) && !a.startsWith("--") && a.length > 1 && /[oO]$/.test(a))) skip = true;
      else if (isOpt(a) || a.startsWith("+")) continue;
      else return STDIN_PATHS.has(a);
    }
    return true;
  }
  return false;
}

// Expansión opaca en el texto que el intérprete `b` reinterpreta (ronda 4): motivo de bloqueo o null.
function opaqueInterp(b: string, cmd: Cmd, from: number): string | null {
  const args = cmd.slice(from);
  const sf = stdinFlags(cmd, from);
  let hit = false;
  if (b === "eval" || b === "su" || b === "script") hit = args.some((a) => a.includes(MARK));
  else if (SHELLS.has(b)) {
    const txt = shellScriptWord(args, sf);
    hit = (txt !== null && txt.includes(MARK)) || sf.some((f) => f === true);
  } else if (b === "ssh") hit = sshRemoteWords(args).some((a) => a.includes(MARK));
  return hit ? OPAQUE_MSG : null;
}

// `source /dev/stdin <<< ..` / `. /dev/stdin <<EOF`: el here-string o heredoc propio es el programa que se ejecuta.
function sourceStdin(cmd: Cmd, from: number, depth: number): string | null {
  const own = cmd.slice(from).filter((_, k) => !cmd.stdin?.has(from + k));
  const sw = cmd.slice(from).map((x, k) => [x, cmd.stdin?.get(from + k)] as const).filter(([, o]) => o !== undefined);
  if (!sw.length || !own.length || !STDIN_PATHS.has(own[0]) || own[0] === "-") return null;
  if (sw.some(([, o]) => o)) return OPAQUE_MSG;
  return recurseWords(sw.map(([x]) => x), depth);
}

function recurseWords(words: string[], depth: number): string | null {
  for (const w of [...words, words.join(" ")]) {
    if (w && (/\s/.test(w) || w.includes(MARK) || baseName(w) === "git" || INTERPRETERS.has(baseName(w)))) {
      const r = analyzeWords(w, depth + 1, false);
      if (r) return r;
    }
  }
  return null;
}

// `env -S 'git push -f'` / `--split-string=...` vuelve a trocear la cadena y la ejecuta.
function envSplit(words: string[], depth: number): string | null {
  for (let j = 0; j < words.length; j++) {
    const x = words[j];
    const rest = words.slice(j + 1);
    if ((x === "-S" || x === "--split-string" || x.startsWith("--split-string=") || /^-[A-Za-z]*?S/.test(x)) && words.slice(j).some((y) => y.includes(MARK)))
      return OPAQUE_MSG;
    if (x === "-S" || x === "--split-string") return recurseWords(rest, depth);
    if (x.startsWith("--split-string=")) return recurseWords([x.slice("--split-string=".length), ...rest], depth);
    const m = /^-[A-Za-z]*?S(.*)$/.exec(x);
    if (m && !x.startsWith("--")) return recurseWords([...(m[1] ? [m[1]] : []), ...rest], depth);
  }
  return null;
}

function analyzeCmd(cmd: Cmd, depth: number, execPath: boolean, reader = false): string | null {
  if (reader && execPath && cmd.stdin && cmd.stdin.size > 0) {
    // productor de texto distinto de echo/printf (`cat <<< "$c" | sh`, `tee <<< ..`, `cut ..`): su here-string o
    // heredoc llega a un shell por la tubería
    const own = cmd.filter((_, k) => !cmd.stdin!.has(k));
    if (!own.some((x) => INTERPRETERS.has(baseName(x)))) {
      if ([...cmd.stdin.values()].some((o) => o)) return OPAQUE_MSG;
      const r = recurseWords(cmd.filter((_, k) => cmd.stdin!.has(k)), depth);
      if (r) return r;
    }
  }
  let wrapped = false;
  for (let i = 0; i < cmd.length; i++) {
    const w = cmd[i];
    const b = baseName(w);
    if (ASSIGN.test(w)) continue;
    if (w.includes(MARK)) return analyzeGit(cmd.slice(i + 1)); // la expansión puede ser git (`$G push -f`)
    if (b === "git") return analyzeGit(cmd.slice(i + 1));
    if (b === "env") {
      const r = envSplit(cmd.slice(i + 1), depth);
      if (r) return r;
    }
    if (INTERPRETERS.has(b)) return opaqueInterp(b, cmd, i + 1) ?? recurseWords(cmd.slice(i + 1), depth);
    if (b === "echo" || b === "printf") {
      if (!execPath) return null;
      if (reader && cmd.slice(i + 1).some((x) => x.includes(MARK))) return OPAQUE_MSG; // `echo "$c" | sh`
      // el marcador de una expansión ya tratada aparte no es texto de orden
      return recurseWords(cmd.slice(i + 1).map((x) => x.split(MARK).join("x")), depth);
    }
    if (SOURCERS.has(b)) return sourceStdin(cmd, i + 1, depth);
    if (WORD_WRAPPERS.has(b) || w === "-exec" || w === "-execdir") {
      wrapped = true;
      continue;
    }
    if (wrapped) continue; // opción o argumento de un envoltorio (`sudo -u x git`, `timeout 30 git`)
    return null;
  }
  return null;
}

export async function blockForcePush(input: ToolInput, output: ToolOutput): Promise<void> {
  if (extractToolName(input) !== "bash") return;
  const raw = extractCommand(input, output);
  if (!raw) return;
  const byWords = analyzeWords(raw);
  if (byWords) throw new Error(`BLOCKED [force-push]: ${byWords}`);
  // Line continuations: an odd backslash at the end of a line joins the next one (`git push origin \⏎main`
  // pushes to main). Rules run line by line (flag m), so check the raw lines and also the command with the
  // continuations joined (backslash and newline removed, as the shell does). Same as the bash hook.
  const joined = raw.replace(/(?<!\\)((?:\\\\)*)\\\n/g, "$1");
  const command = joined === raw ? raw : `${raw}\n${joined}`;

  if (BARE_FORCE.test(command)) {
    throw new Error("BLOCKED [force-push]: git push --force blocked. Use --force-with-lease instead.");
  }
  if (FORCE_WITH_LEASE.test(command) && PUSH_MENTIONS_MAIN.test(command)) {
    throw new Error("BLOCKED [force-push]: Cannot force-push to main/master. Create a branch.");
  }
  for (const r of ANCHORED_RULES) {
    if (r.rx.test(command)) {
      throw new Error(`BLOCKED [force-push]: ${r.msg}`);
    }
  }
  const floor = blankEchoMentions(command);
  for (const r of FLOOR_RULES) {
    if (r.rx.test(floor)) {
      throw new Error(`BLOCKED [force-push]: ${r.msg}`);
    }
  }
}
