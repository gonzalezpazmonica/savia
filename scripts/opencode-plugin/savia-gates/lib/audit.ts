// audit.ts — append-only audit log for plugin decisions

import { constants } from "node:fs"
import { chmod, lstat, mkdir, open } from "node:fs/promises"

// Resolved on every call, not at module load: the directory follows SAVIA_AUDIT_DIR as it is when the
// decision is logged (tests and embedders set it after the module is already imported).
function auditDir(): string {
  return process.env.SAVIA_AUDIT_DIR ?? `${process.env.HOME ?? ""}/.savia/audit`
}

export interface AuditRecord {
  event: string
  [k: string]: unknown
}

// The log is private to its owner: directory 0700, file 0600, open ones are closed on write. Bits are
// only ever removed, and nothing is written through a symlink (the record is dropped instead).
const NOFOLLOW = constants.O_NOFOLLOW ?? 0

async function appendPrivate(dir: string, line: string): Promise<void> {
  await mkdir(dir, { recursive: true, mode: 0o700 })
  const d = await lstat(dir)
  if (!d.isDirectory()) return
  if (d.mode & 0o077) await chmod(dir, d.mode & 0o700)
  const file = await open(`${dir}/savia-gates.jsonl`,
    constants.O_WRONLY | constants.O_APPEND | constants.O_CREAT | NOFOLLOW, 0o600)
  try {
    const f = await file.stat()
    if (f.mode & 0o077) await file.chmod(f.mode & 0o700)
    await file.appendFile(line)
  } finally {
    await file.close()
  }
}

export async function auditLog(rec: AuditRecord): Promise<void> {
  const line =
    JSON.stringify({ ts: new Date().toISOString(), pid: process.pid, ...rec }) +
    "\n"
  await appendPrivate(auditDir(), line).catch(() => {})
}
