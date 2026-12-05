---
context_tier: L3
token_budget: 381
spec: SCL-001
---

# SCL-001 — órdenes de uso del bucle de aprendizaje

> Referencia de `scl-001-learning-loop.md` (política y gates). Aquí solo las
> órdenes; las reglas que las gobiernan viven en la regla principal.

```bash
# S1 — captura
bash scripts/learning-proposal.sh --origin "<origen>" \
  --evidence "ruta[:hash]" --diagnosis "<d>" --change "<c>" --target criterio
# S2 — ciclo de vida (humano activa)
bash scripts/learning-lifecycle.sh --file <proposal.md> --to canary --actor agente
bash scripts/learning-lifecycle.sh --file <proposal.md> --to active --actor operadora \
  --human-trailer <sha:40hex|se488:id> --metric-before <L> --metric-after <L>
bash scripts/learning-rollback.sh --file <proposal.md> --reason "<motivo>"
# S3 — métrica y reporte
bash scripts/learning-metric.sh --p-consistent 0.8 --divergence 0.2 --ignorance-resolved 0.5
bash scripts/learning-report.sh --window W34 --captured N --activated M \
  --p-consistent-before X --p-consistent-after Y
# S4 — guard de agnosticismo
bash scripts/learning-guard.sh --loop-dir scripts/ [--expect-constitution-sha256 <hash previo a los ciclos>]
# SCL-004 — divergencia grafo-modelo (Labs L1)
bash scripts/learning-divergence.sh --claim "<declaracion>" --graph-query "<tema>" \
  --threshold 0.6 [--propose]
# SCL-006 — autonomía graduada por p_consistent
bash scripts/learning-autonomy.sh --p-consistent 0.8 --requested L2
#   p<0.5→L0 · 0.5-0.7→L1 · 0.7-0.85→L2 · ≥0.85→L3 (+historial+humano)
```
