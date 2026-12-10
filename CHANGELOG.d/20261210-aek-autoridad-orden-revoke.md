---
version_bump: patch
section: Fixed
---

### Fixed

- SE-498: `savia-control.py revoke` ya no sale con código 0 si algún ejecutor no acusa recibo: informa «revocación registrada, sin acuse» (`REVOKE_SIN_ACUSE`) y sale con 3. La revocación y su revisión monótona se conservan.
- SE-496: `recheck` comprueba la revocación, consume el uso y escribe el audit bajo un cerrojo de ordenación (`~/.savia/authority/order.lock`). La garantía es más estrecha y está declarada en el kernel y en la spec: ordena la decisión, no el efecto en otro proceso. F2 no se activa.
