---
version_bump: patch
section: Fixed
---

### Fixed

- El servicio RAG de SaviaVaults deniega por sí mismo las cúpulas N3+ a un cliente de nube (`authorizeTargets`), sin depender del autorizador opcional del servidor MCP; antes, un `RagService` sin autorizador devolvía N3+ nombrada (fusión 10 de Codex, `vault_rag`)
