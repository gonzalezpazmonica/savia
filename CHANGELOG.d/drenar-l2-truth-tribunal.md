---
version_bump: patch
section: Security
---
- Tribunales: la salida de un juez ya no se ejecuta como código. `truth-tribunal.sh` valida cada `score:` (número cerrado 0-100, hasta 2 decimales; lo demás cuenta como 0, igual que un juez sin puntuación) y calcula la nota ponderada con un programa Python constante que recibe puntuaciones y pesos por argv; antes `score: 9 + __import__('os')…` ejecutaba código y `score: 100 or 1` daba PUBLISHABLE. `recommendation-tribunal/banner.sh` y `expertise-rewrite.sh` pasan el JSON, las alternativas y la ruta del juez fuera del texto del programa. `tribunal-critic.sh` pasa la ruta de la rúbrica por argv y exige pesos y `SAVIA_CRITIC_THRESHOLD` enteros 0-100 antes de la aritmética (peso inválido → error). Test: `tests/test-truth-tribunal-score-injection.bats` (lecciones L1/L2).
