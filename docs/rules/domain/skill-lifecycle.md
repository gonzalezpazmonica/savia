---
context_tier: L2
token_budget: 480
---

# Regla: Ciclo de Vida de Skills

> Inspirado en Everything Claude Code: continuous learning loop con 100+ skills.

## Fases

### 1. Propuesta

- Usuario describe workflow repetitivo (3+ ocurrencias)
- `/skill-propose {nombre}` genera scaffold automaticamente
- SKILL.md + DOMAIN.md con frontmatter, estructura y seccion de ejemplo

### 2. Validacion

- Consensus panel (reflection-validator + code-reviewer + business-analyst)
- Score >= 0.75: aprobado para adopcion
- Score < 0.75: sugerir refinamiento, no rechazar

### 3. Adopcion

- Skill entra al catalogo activo
- Registrado en `skill-evaluation` registry
- Maturity: `experimental`

### 4. Maduracion

Basada en uso + ratings (doc-quality-feedback):

- **experimental**: recien creado, < 10 usos
- **beta**: 10+ usos, rating > 50% clear
- **stable**: 50+ usos, rating > 70% clear, 0 critical issues

### 5. Archivado

Candidato a archival si:
- Sin uso durante 90+ dias
- Rating < 30% clear (mayoria negativa)
- Reemplazado por otro skill mas completo

Proceso:
1. `python3 scripts/usage-report.py` lista las candidatas por 90 días sin uso
   (SE-409 S2). Sin candidatas si no hay 90 días de registro o si este deja más
   de 14 días seguidos sin anotar. No borra nada.
2. Savia sugiere archival al PM
3. Si PM confirma: mover a `.opencode/skills/_archived/{nombre}/`
4. Si PM rechaza: mantener con nota "reviewed, kept"

## Metricas

- Skills creados por sprint
- Tasa de adopcion (propuestos vs adoptados)
- Rating promedio por maturity level
- Skills archivados vs activos

## Data Pipeline (SPEC-SKILL-FEEDBACK)

Invocaciones en `data/skill-invocations.jsonl`: cada uso lo anota `live-progress-hook.sh`
(sin resultado) y `scripts/skill-feedback-log.sh` anota resultado y valoración.
`scripts/skill-feedback-rank.sh` puntúa solo las entradas con resultado. Ver con `/skill-rank`.

## Integracion

- **skill-feedback**: datos reales de invocaciones alimentan maturity progression
- **skill-auto-activation**: prioriza skills `stable` sobre `experimental`
- **skill-optimize**: prioriza skills `beta` con ratings bajos
- **usage-report**: detecta skills candidatos a archival (paso 5)
- **/help**: muestra maturity badge junto a cada skill
