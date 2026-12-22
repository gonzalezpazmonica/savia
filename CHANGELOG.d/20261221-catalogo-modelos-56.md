---
version_bump: patch
section: Fixed
---
- **`config/model-capabilities.yaml`**: añade `claude-opus-5-6`, `claude-sonnet-5-6`, `claude-haiku-5-5` y `claude-fable-5-2`. El resolutor devolvía contexto 0 y tier `unknown` con los modelos actuales. Las entradas 4.x se conservan.
