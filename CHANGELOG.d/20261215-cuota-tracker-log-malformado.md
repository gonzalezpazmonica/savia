### Corregido

- El contador de cuota ya no oculta un consumo agotado: un evento de varias líneas se guarda compactado en una sola, un valor no numérico se rechaza al registrar, y un log ilegible o con valores no numéricos da el estado `unknown` con aviso, no consumo cero. Lo escribió la auditoría externa del 2026-12-15.
- Pendiente de aplicar (parche en el relevo): el aviso de cuota del hook se deduplica por sesión estable y no por PID.
