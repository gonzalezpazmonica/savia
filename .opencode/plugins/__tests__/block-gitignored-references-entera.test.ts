// Gemelo TS de tests/test-guards-entrada-entera.bats: decide igual al principio, en medio y al final.
import { expect, test } from "bun:test";
import { blockGitignoredReferences } from "../guards/block-gitignored-references.ts";

const filler = "relleno inofensivo numero ......\n";
const cases: Array<[string, string]> = [
  ["informe con fecha", "ver out" + "put/20260101-x.md"],
  ["memoria privada", "private-agent" + "-memory/x"],
  ["conteo de auditoría", "3 vulner" + "abilities found"],
];

for (const kb of [100, 1024]) {
  const half = filler.repeat((kb * 512) / filler.length);
  for (const [name, data] of cases) {
    for (const [pos, content] of [
      ["principio", `${data}\n${half}${half}`],
      ["medio", `${half}${data}\n${half}`],
      ["final", `${half}${half}${data}`],
    ]) {
      test(`${name}, ${kb} KB, ${pos}: bloquea`, async () => {
        const input = { tool: "write", args: { file_path: "/nada/scripts/n.sh", content } };
        await expect(blockGitignoredReferences(input as any, {} as any)).rejects.toThrow(/BLOCKED/);
      });
    }
  }
  test(`control: ${kb} KB limpios pasan`, async () => {
    const input = { tool: "write", args: { file_path: "/nada/scripts/n.sh", content: half + half } };
    await expect(blockGitignoredReferences(input as any, {} as any)).resolves.toBeUndefined();
  });
}
