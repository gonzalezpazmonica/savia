---
version_bump: patch
section: Fixed
---

### Fixed

- Revisión del barrido de interpolación: savia-voice-chunk y parallel-specs-orchestrator ya no ejecutan `$(…)` cuando la plantilla entrecomilla el marcador (`"{text}"`, `'{spec_id}'`) y el valor lleva un tabulador. Los marcadores se sustituyen por referencias a variables de entorno (`scripts/lib/placeholder-subst.sh`), nunca por el valor; de paso, `"{text}"` deja de recibir barras invertidas en el texto hablado. El guard `block-proposal-as-source` deja de declarar proposal un fichero de main que luego se modificó en una rama `agent/*`.
