// Imprime las salidas y su nivel máximo del gemelo TS, para comparar con relay-sinks.md (SE-462 S2).
import { RELAY_SINKS } from "../lib/dome-guard.ts"

for (const [kind, [, max]] of Object.entries(RELAY_SINKS)) console.log(`${kind} N${max}`)
console.log("cupula el de la cúpula")
