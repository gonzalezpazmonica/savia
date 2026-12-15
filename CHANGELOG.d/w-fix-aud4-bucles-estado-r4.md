---
version_bump: patch
section: Security
---

### Security

- goal-service (aud4): sale con código 6 y sin sobrescribir nada ante un almacén corrupto, con forma inválida o con contadores negativos (`revision`, `max_goal_rounds`, `rounds_started`); `create` y `edit` rechazan `--max-goal-rounds` negativo con código 5, para que el servicio nunca guarde un estado que luego rechaza al leerlo.
- loop-budget-check (aud4): falla cerrado ante cualquier error del servicio de goals.
- loop-state-prune (aud4): valida la salida de `ls-remote` y `--max-resolved`.
- loop-verify (aud4): rechaza caracteres de control en sus argumentos.
- loop-run-log (aud4): rechaza campos multilínea.
- Tests BATS nuevos en `tests/test-goal-service.bats` y `tests/test-aud4-bucles-estado.bats` para cada caso.
