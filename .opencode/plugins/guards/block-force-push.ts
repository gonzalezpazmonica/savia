// block-force-push.ts — SPEC-OC-01, SE-453 S2 (paridad con el hook bash), PR #1775 (lista de permitidos)
//
// Port of `.opencode/hooks/block-force-push.sh`. PUSH IS AN ALLOWLIST (operator decision 2026-12-08, after seven
// review rounds of the same class): if the raw command text contains "push" (any case, anywhere, also inside quotes,
// variables or here-strings), it passes only if the WHOLE command matches the literal list below; otherwise it is
// blocked with the valid forms. No shell parsing, no recursion, no eval/sh/pipe analysis: the class is closed by
// construction. Also blocks amend and hard reset (regex rules kept for commands without "push").
// SE-453: the git-command anchor (GIT_AT) is the same as in the bash hook, so
// `git -C dir push --force` and `git commit --amend` block in both bindings.
// Checked against the bash hook with the same inputs in tests/test-gate-result-dual-binding.bats.
//
// Reference: docs/rules/domain/autonomous-safety.md
// Reference: docs/rules/domain/critical-rules-extended.md (Rule 13)

import { extractToolName, extractCommand, type ToolInput, type ToolOutput } from "../lib/hook-input.ts";

// Start of a real git command (used by the amend/reset rules): at the beginning of a line, after a separator, inside a subshell or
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
// Whitespace inside a character class, without the newline.
const WS = String.raw`\t\v\f\r `;
const rx = (body: string) => new RegExp(GIT_AT + body, "im");

// HOLD f11 P1-1: `git -C dir push --force` dentro de un echo con tubería se ejecuta; la subórden no va pegada a
// `git`, así que las reglas sin ancla admiten las opciones globales (misma gramática que el final de GIT_AT).
const GIT_OPTS = String.raw`(?:(?:${S}+(?:-C|-c|--git-dir|--work-tree)${S}+(?:"[^"\n]*"|'[^'\n]*'|[^-\s]\S*))|(?:${S}+--?[A-Za-z][A-Za-z-]*(?:=\S+)?))*`;
const GITSUB = String.raw`git${GIT_OPTS}${S}+`;

const ANCHORED_RULES: Array<{ rx: RegExp; msg: string }> = [
  {
    rx: rx(String.raw`commit${S}+.*--amend`),
    msg: "git commit --amend can destroy previous commits. Create a new commit.",
  },
  {
    rx: rx(String.raw`reset${S}+--hard`),
    msg: "git reset --hard blocked. It destroys working directory changes.",
  },
];

// OpenCode-only rules (stricter than the bash hook). They run on the command with the literal arguments of
// echo/printf blanked (see blankEchoMentions). Push rules are gone: any command with "push" goes through the allowlist.
const FLOOR_RULES: Array<{ rx: RegExp; msg: string }> = [
  {
    rx: new RegExp(String.raw`${GITSUB}reset${S}+--hard`, "im"),
    msg: "git reset --hard blocked. It destroys working directory changes.",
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
// A literal (L12): `[^\S\n]` is S written out.
const ECHO_HEAD =
  /^[^\S\n]*(?:(?:then|do|else|elif|if|while|until|!|\{|\()[^\S\n]*)*(?:(?:builtin|command)[^\S\n]+)?(?:\S*\/)?(?:echo|printf)(?:[^\S\n]|$)/;
// Anything through which the text of an echo/printf may get run, anywhere in the command, quoted or not: an
// output redirection (`>`, `>>`, `>|`, `&>`, `>&`: a file run later, ~/.bashrc, a coproc's input), a pipe
// (`| sh`, `| tee`, `| xargs`, `|&`; `||` is not a pipe), a substitution (`$(`, backtick, `<(`, `>(`, bash 5.3
// `${ …; }` / `${| …; }`) or `printf -v` (the text lands in a variable that can be evaluated). With any of them
// no mention is blanked: it blocks like a real command (fail-closed; telling harmless targets apart opened
// bypasses in three review rounds). Same expression as EXEC_PATH in the bash hook.
const EXEC_PATH = />|(?:^|[^|])\|(?!\|)|\$\(|\x60|<\(|\$\{(?:\s|\||$)|printf[^\S\n]+["']?-v/m;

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

// ── Allowlist for push (PR #1775) ───────────────────────────────────────────────────────────────────────────────
// [cd <path> &&] git [-C <path>] push [-q|--quiet|-u|--set-upstream]... origin <dest> [2>&1] [| tail|head|grep -v '<pat>']...
// <dest> = agent/<n> | HEAD:agent/<n> | HEAD:refs/heads/agent/<n> | <sha>:agent/<n> | <sha>:refs/heads/agent/<n>
// <n> in [A-Za-z0-9._/-]+ without "..". Same expression, same table (tests/fixtures/se453/force-push-allowlist-table.bash)
// as the bash hook. --delete, --force*, --mirror, --all, --tags and "+" refspecs are not in the list: always blocked.
const A_W = "[ \\t]";
const A_S = `${A_W}+`;
const A_O = `${A_W}*`;
const A_PATH = "[A-Za-z0-9._/@][A-Za-z0-9._/@-]*";
const A_NAME = "[A-Za-z0-9._/-]+";
const A_TARGET = `(?:agent/${A_NAME}|(?:HEAD|[0-9a-fA-F]{7,40}):(?:refs/heads/)?agent/${A_NAME})`;
const A_GREP_PAT = "'[A-Za-z0-9_.:/=,@%+^|(){}*?][A-Za-z0-9 _.:/=,@%+^|(){}*?-]*'";
const A_FILTER = `(?:(?:tail|head)(?:${A_S}(?:-n${A_S}[0-9]+|-[0-9]+))?|grep(?:${A_S}-v)?${A_S}${A_GREP_PAT})`;
const PUSH_ALLOW = new RegExp(
  `^${A_W}*(?:cd${A_S}${A_PATH}${A_O}&&${A_O})?git(?:${A_S}-C${A_S}${A_PATH})?${A_S}push(?:${A_S}(?:-q|--quiet|-u|--set-upstream))*` +
    `${A_S}origin${A_S}(${A_TARGET})(?:${A_S}2>&1)?(?:${A_O}[|]${A_O}${A_FILTER})*[ \\t\\r\\n]*$`,
);

const PUSH_FORMS =
  "With 'push' in the command only the full literal form is allowed:\n" +
  "  [cd <path> &&] git [-C <path>] push [-q|--quiet|-u|--set-upstream]... origin <dest> [2>&1] [| tail|head|grep -v '<pattern>']\n" +
  "  <dest>: agent/<name> | HEAD:agent/<name> | HEAD:refs/heads/agent/<name> | <sha>:agent/<name> | <sha>:refs/heads/agent/<name>\n" +
  "  <name> in [A-Za-z0-9._/-]+, without '..' or '+'. No ;, &&, $, quotes, variables, eval, force, --delete, --mirror, --all or --tags.";

const hasPush = (s: string) => /push/i.test(s);

// True if the command contains "push" (raw, or without quotes/backslashes so `pu''sh` or `p\ush` do not dodge it) and
// does not match the allowlist.
function pushOutsideAllowlist(raw: string): boolean {
  const norm = raw.replace(/\\\n/g, "").replace(/['"\\]/g, "");
  if (!hasPush(raw) && !hasPush(norm)) return false;
  const m = PUSH_ALLOW.exec(raw);
  return !(m && !m[1].includes(".."));
}

// ── Syntactic trigger (PR #1775, Codex P1) ──────────────────────────────────────────────────────────────────────
// The text need not contain "push" (`git p${x}ush`, `git "pu"sh`, `git $(echo push)`). Wherever `git` appears as a
// word, its SUBCOMMAND (after the global options `-C <path>`, `-c k=v`, `--git-dir …`, `--opt`) must be a literal
// word [a-z0-9-]; anything else (`$`, backtick, quotes, backslash, `{`, undeterminable) is blocked. Values are never
// re-analysed. Checked on the raw command and on the command without quotes/backslashes (`gi""t p${x}ush`).
// Accepted cost: `git $SUB` and the like are forbidden for agents. Same rule as git_sub_literal in the bash hook.
const GIT_WORD = /(?:^|[^A-Za-z0-9_.-])git(?:\s|$)/;
// The option value admits `\.` as a unit (`-C a\ b`): an escaped space does not end the value (r1 P1-2).
const GIT_OPT_ARG = /^\s*(?:-C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env)\s+(?:\\.|"[^"]*"|'[^']*'|[^\s"'\\])+/;
const GIT_OPT = /^\s*-\S*/;
const GIT_SUB = /^\s*([^\s;&|()<>]*)/;
// `xargs` and GNU `parallel` both take the subcommand of a trailing bare `git` from stdin (r2 P2-3).
const XARGS_WORD = /(?:^|[^A-Za-z0-9_.-])(?:xargs|parallel)(?:\s|$)/;
// git config alias (`-c alias.x=…`, `GIT_CONFIG_KEY_n=alias.x`, `GIT_CONFIG_PARAMETERS`, `--config-env alias.x=…`): the
// real subcommand hides inside the alias value (r1 P2-1). Section names are case-insensitive in git (r2 P2-1), hence
// the `i` flag. The `-c` must be a GLOBAL option (only options before the subcommand), so `git diff -c alias.ts` or
// `git grep -c alias.` are not blocked (r2 P2-4). Config read from a file (`-c include.path=`, `GIT_CONFIG_GLOBAL`,
// `GIT_CONFIG_SYSTEM`, `git config … alias.`) can also define an alias (r2 P2-2).
// No regex with a nested quantifier over the options (`(?:\s+(?:-c\s+\S+|-\S+))*` reads `-c -a` two ways and
// backtracks exponentially in V8): the global options are walked linearly, one token at a time, in gitSubLiteral.
const GIT_ALIAS = /(?:--config-env[\s=]+|GIT_CONFIG_KEY_\d+=)['"]?(?:alias|include|includeif)\./i;
const GIT_OPT_ALIAS = /^\s*-c\s*['"]?(?:alias|include|includeif)\./i;
const GIT_CONFIG_FILE = /GIT_CONFIG_(?:GLOBAL|SYSTEM)=|(?:^|[^A-Za-z0-9_.-])git(?:\s+-\S+)*\s+config\s[^\n]*\balias\./i;
const GIT_CONFIG_PARAMS = /GIT_CONFIG_PARAMETERS/;

function gitSubLiteral(text: string): boolean {
  if (GIT_ALIAS.test(text) || GIT_CONFIG_FILE.test(text) || GIT_CONFIG_PARAMS.test(text)) return false;
  let rest = text;
  let xargs = false;
  for (;;) {
    const m = GIT_WORD.exec(rest);
    if (!m) return true;
    if (XARGS_WORD.test(rest.slice(0, m.index + 1))) xargs = true;
    rest = rest.slice(m.index + m[0].length);
    for (;;) {
      const o = GIT_OPT_ARG.exec(rest) ?? GIT_OPT.exec(rest);
      if (!o) break;
      if (GIT_OPT_ALIAS.test(o[0])) return false; // `-c alias.x=…` as a GLOBAL option (before the subcommand)
      rest = rest.slice(o[0].length);
    }
    const sm = GIT_SUB.exec(rest);
    const tok = sm?.[1] ?? "";
    const after = rest.slice(sm ? sm[0].length : 0);
    // A redirection before the subcommand (`git >/dev/null p${x}ush`, `git 2>f …`, `git &>f …`, `git <&- …`) hides the
    // real subcommand behind it; and a bare `git` at the end after `xargs` takes its subcommand from stdin (r1 P1-1).
    if (/^[0-9]*$/.test(tok) && /^[<>]/.test(after)) return false;
    if (tok === "" && /^&>/.test(after)) return false;
    if (tok === "" && xargs && /^\s*(?:$|[;&|)])/.test(after)) return false;
    // Quotes or backtick only after the word (prose: `git log`, "git add"); in the middle, before it, or with no word
    // (`"pu"sh`, `pu"sh`, backtick-echo, `""`) it is blocked.
    // Characters that build or expand a word: $ ` " ' \ { } * ? [ ] ~ (the glob `pus?` matches a file named push).
    // Other symbols (`!`, `/`, `=`…) cannot form a subcommand and are not inspected.
    if (tok !== "" && !/^[^$`"'\\{}*?[\]~]+[`"'\\]*$/.test(tok)) return false;
  }
}

export async function blockForcePush(input: ToolInput, output: ToolOutput): Promise<void> {
  if (extractToolName(input) !== "bash") return;
  const raw = extractCommand(input, output);
  if (!raw) return;
  if (!gitSubLiteral(raw) || !gitSubLiteral(raw.replace(/\\\n/g, "").replace(/['"\\]/g, ""))) {
    throw new Error(
      "BLOCKED [force-push]: the git subcommand must be literal (no $, quotes, backslashes, braces or globs; PR #1775). " +
        "'git $SUB', 'git p${x}ush', 'git \"pu\"sh' and 'git $(…)' are not allowed: write the subcommand as is.",
    );
  }
  if (hasPush(raw) || hasPush(raw.replace(/\\\n/g, "").replace(/['"\\]/g, ""))) {
    if (pushOutsideAllowlist(raw)) throw new Error(`BLOCKED [force-push]: push outside the allowlist (PR #1775). ${PUSH_FORMS}`);
    return; // the whole command is the literal push: nothing else can be in it
  }
  // Line continuations: an odd backslash at the end of a line joins the next one. Rules run line by line (flag m),
  // so check the raw lines and also the command with the continuations joined. Same as the bash hook.
  const joined = raw.replace(/(?<!\\)((?:\\\\)*)\\\n/g, "$1");
  const command = joined === raw ? raw : `${raw}\n${joined}`;
  for (const r of ANCHORED_RULES) {
    if (r.rx.test(command)) throw new Error(`BLOCKED [force-push]: ${r.msg}`);
  }
  const floor = blankEchoMentions(command);
  for (const r of FLOOR_RULES) {
    if (r.rx.test(floor)) throw new Error(`BLOCKED [force-push]: ${r.msg}`);
  }
}
