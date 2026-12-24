---
context_tier: L2
token_budget: 560
---

# Cierre de PR sin firma (SE-501)

> La PR no se firma. El nombre del fichero se conserva porque otras reglas lo enlazan.

## Qué cambió

- `confidentiality-sign.sh` ya no firma: `sign` y `resign` salen con 2.
- `.confidentiality-signature`, el `.scm/` generado, `docs/rules/INDEX.md` y
  `rule-manifest.json` son derivados: no se versionan y G20 y la CI rechazan la PR
  que los lleve. Lista: `scripts/derived-paths.txt`.
- El escaneo de confidencialidad del diff es el gate, en local y en la CI
  («Confidentiality scan (PR)», con el escáner de la base).

## Protocolo

```
1. TERMINAR el trabajo (código, docs, tests, fragmento en CHANGELOG.d/)
2. GENERAR derivados: bash scripts/derived.sh ensure   (sin commit)
3. VERIFICAR CI local: bash scripts/validate-ci-local.sh
4. COMMIT en la rama agent/*
5. ESCANEAR lo commiteado: bash scripts/confidentiality-scan.sh --pr
6. PUBLICAR: push de la rama y PR Draft (/pr-plan)
```

`--pr` solo mira `origin/main...HEAD`: antes del commit da CLEAN sin haber visto el
trabajo. Un commit posterior no exige re-firma: repite los pasos 3, 4 y 5.

Si la PR lleva un derivado en su diff: `bash scripts/derived.sh drop`.

## Script wrapper: push-pr.sh

`scripts/push-pr.sh` se lanza desde `/pr-plan`, nunca directamente (Regla 25):
ejecuta CI local, comprueba el CHANGELOG, escanea, publica la rama y crea la PR.

## Después del merge

Cada commit de `main` lo audita `confidentiality-main.yml`. Prueba de un commit:
`bash scripts/confidentiality-sign.sh verify-main <sha>`.

## Job «Lint Markdown» colgado

Si queda en `pending` sin completar, relanza el job. Comprueba con
`gh pr view {n} --json mergeStateStatus`.

## Referencias

- Regla 25: `docs/rules/domain/critical-rules-extended.md`
- Spec: `docs/specs/SE-501-derivados-fuera-de-las-pr.spec.md`
