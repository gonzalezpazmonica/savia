---
version_bump: minor
section: Added
---

### Added

- SE-537 en Savia Sonora, conversación completa (S1+S2+S3 con la cara de SE-538). «Parar trabajo» confirmado calla primero la voz de Savia (`interrupt_speech`: sube la época y vacía la cola) y después corta el turno de la sesión sin matar el proceso. La frase fija sin red se dice con voz cuando el motor está disponible y siempre se muestra como texto; también cuando no hay sesión configurada. La cara sale de «sin red» con un turno nuevo, igual que el aviso de la vista. Test de punta a punta con la sesión falsa: pulsar, hablar, respuesta por partes, la primera frase suena, interrumpir, parar el trabajo y sin red.
