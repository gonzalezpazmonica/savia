// prompt-injection-cli.ts — paridad bash/TS de prompt-injection-guard (P1-3).
//
// Entrada (stdin): JSON [{id, tool, file_path?, command?, output?}].
// Salida: una línea JSON por caso {id, decision: ALLOW|WARN|BLOCK}.
// Pasa cada caso por promptInjectionGuard (tool.execute.before para read/bash,
// promptInjectionAfter para la salida) igual que lo haría OpenCode; el test bats
// compara estas decisiones con las del hook bash sobre la misma entrada.
import { promptInjectionGuard, promptInjectionAfter } from "../guards/prompt-injection-guard.ts";

const jobs = JSON.parse(await new Response(Bun.stdin.stream()).text());
const origWarn = console.warn;
for (const job of jobs) {
  let warned = false;
  console.warn = () => {
    warned = true;
  };
  let decision = "ALLOW";
  const args: Record<string, unknown> = {};
  if (job.file_path) args.filePath = job.file_path;
  if (job.command) args.command = job.command;
  const input = { tool: String(job.tool).toLowerCase(), args: { ...args } };
  try {
    if (typeof job.output === "string") {
      const out: any = { args: { ...args }, output: job.output };
      await promptInjectionAfter(input as any, out);
      // En after no se lanza: BLOCK sustituye la salida (el modelo no la ve) y WARN la marca.
      if (String(out.output).startsWith("BLOCKED [")) throw new Error(out.output);
      if (out.output !== job.output) warned = true;
    } else {
      await promptInjectionGuard(input as any, { args: { ...args } } as any);
    }
    if (warned) decision = "WARN";
  } catch {
    decision = "BLOCK";
  }
  console.warn = origWarn;
  process.stdout.write(JSON.stringify({ id: job.id, decision }) + "\n");
}
