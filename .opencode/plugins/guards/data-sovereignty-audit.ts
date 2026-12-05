// data-sovereignty-audit.ts — SPEC-OC-01
//
// Capa 5 of Savia Shield: post-edit audit logger.
// Port of `.opencode/hooks/data-sovereignty-audit.sh`.
//
// Runs AFTER Edit/Write tool execution. Re-scans the COMPLETE written file
// (not truncated to first 20000 chars like the gate) for credential leaks.
// Non-blocking — if a leak is found, it logs a warning and writes to the
// audit log but does NOT block the tool (the gate already handled the
// block during PreToolUse).
//
// OpenCode plugin lifecycle:
// - `tool.execute.before` = gate (blocking, Capa 1)
// - `tool.execute.after` = audit (non-blocking, Capa 5)
//
// Reference: docs/savia-shield.md (Capa 5)
// Reference: docs/rules/domain/data-sovereignty.md

import {
  extractToolName,
  extractFilePath,
  type ToolInput,
  type ToolOutput,
} from "../lib/hook-input.ts";
import {
  detectSovereigntyLeak,
  isPrivateDestination,
  isHookSelfRefRel,
  isShieldScriptRel,
  isTestFixtureRel,
  normalizeNFKC,
} from "../lib/sovereignty-patterns.ts";
import { isGitIgnoredDestination, repoRelativePath, resolveRealDestination } from "./data-sovereignty-gate.ts";

async function readWrittenFile(filePath: string): Promise<string> {
  try {
    const { readFile } = await import("node:fs/promises");
    const buf = await readFile(filePath, "utf-8");
    return buf;
  } catch {
    return "";
  }
}

export async function dataSovereigntyAudit(input: ToolInput, output: ToolOutput): Promise<void> {
  const tool = extractToolName(input);
  if (tool !== "edit" && tool !== "write") return;

  const rawPath = extractFilePath(input, output);
  if (!rawPath) return;

  // Mismo criterio que el gate: destino real (symlinks), privado solo si git lo ignora y exenciones
  // de infraestructura solo desde la raíz del repo.
  const resolved = resolveRealDestination(rawPath);
  const normPath = resolved === null ? rawPath.replace(/\\/g, "/") : resolved.replace(/\\/g, "/");
  const rel = resolved === null ? null : repoRelativePath(normPath);

  if (resolved !== null && isPrivateDestination(normPath) && isGitIgnoredDestination(normPath)) return;
  if (rel !== null && (isTestFixtureRel(rel) || isHookSelfRefRel(rel) || isShieldScriptRel(rel))) return;

  // Read the complete file (not truncated)
  const fileContent = await readWrittenFile(normPath);
  if (!fileContent) return;

  // NFKC normalize and scan
  const normalized = normalizeNFKC(fileContent);
  const scan = detectSovereigntyLeak(normalized);

  if (scan.blocked) {
    const reasons = scan.detections.map((d) => d.message).join("; ");
    console.warn(
      `WARNING [Savia Shield Audit]: PII detected in ${normPath} after write. ` +
        `Reasons: ${reasons}. Review the file immediately.`,
    );

    // Log to audit file (stderr for console visibility; the bash hook writes to
    // output/data-sovereignty-audit.jsonl on disk which the TS runtime cannot
    // reliably write to in a non-blocking guard)
    process.stderr.write(
      `[savia-shield:audit:post-write] ${new Date().toISOString()} BLOCKED ${normPath} ${reasons}\n`,
    );

    // Try to write audit log to disk (best effort)
    try {
      const { appendFile, mkdir } = await import("node:fs/promises");
      const { join } = await import("node:path");
      const auditDir = join(process.cwd(), "output");
      await mkdir(auditDir, { recursive: true });
      const auditFile = join(auditDir, "data-sovereignty-audit.jsonl");
      const entry = JSON.stringify({
        ts: new Date().toISOString(),
        layer: "audit",
        verdict: "BLOCKED",
        reason: reasons,
        file: normPath,
      });
      await appendFile(auditFile, entry + "\n");
    } catch {
      // Best effort — audit logging failure must not throw
    }
  }
}
