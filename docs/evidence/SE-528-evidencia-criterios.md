# SE-528 — evidencia por criterio

Comprobado el 2026-12-23. La spec sigue en APPROVED: la confirmación del prototipo (S0) consta como pendiente en ella.

| Criterios | Entrega | Prueba |
|---|---|---|
| AC-1.1, AC-1.2, AC-1.3 | #1555 | `projects/savia-web/src/__tests__/utils/safeMarkdown.test.ts`, `pages/ChatPage.xss.test.ts`, `components/FileViewer.xss.test.ts` |
| AC-1.4 | #1555 | `projects/savia-web/src/__tests__/security/no-raw-html.test.ts` |
| AC-1.5 | #1555 | `projects/savia-web/src/__tests__/security/csp.test.ts` |
| AC-2.1 a AC-2.20 | #1562, #1565 | `tests/dual-cli/test_bridge_se528_auth.py` (el nombre de cada test lleva su criterio), `test_bridge_se528_tls.py` |
| AC-2.21 | #1562 | El cliente web se entregó en la misma PR que el corte |
| AC-3.1 a AC-3.5 | #1560 | `projects/savia-vaults/tests/unit/server/grants-key.test.ts` |
| AC-4.1, AC-4.2, AC-4.3 | #1562 y este cambio | `projects/savia-web/e2e/session-cookie.spec.ts`; vitest en `utils/bridgeAuth.test.ts` |
| AC-4.4, AC-4.5 | #1562 | `utils/bridgeAuth.test.ts`, `components/LoginPage.test.ts`; la respuesta 200 con cabecera, en el test AC-2.14 del puente |
| AC-4.6 | #1562 | `projects/savia-web/src/__tests__/layouts/MainLayout.test.ts` |

## E2E de la sesión por cookie

Se ejecuta con `npm run e2e -- session-cookie` en `projects/savia-web`. Levanta el puente y la web reales en un directorio personal temporal y puertos libres; necesita `python3`, `openssl` y el Chromium de Playwright. No se salta si algo falta: falla.

El comportamiento ya estaba entregado, así que el test se validó introduciendo dos regresiones temporales, y falló con ambas:

- cookie de sesión sin `HttpOnly`;
- token guardado en `sessionStorage` al entrar.

No se ejecuta en CI.

## Pendiente

- S0: confirmación del prototipo. S1 a S4 se fusionaron sin que la spec la registre.
