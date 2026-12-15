# Preflight antes de implementar

Síntesis propia de buenas prácticas de implementación (alcance mínimo, supuestos explícitos, éxito verificable, cambios quirúrgicos), sin texto de terceros. La verificación detallada sigue en `docs/rules/domain/verification-before-done.md` y en la skill `evidence-first-development`; el límite del diff lo comprueban G13 y G17 de `pr-plan`.

Aplicar con rigor proporcional al riesgo: una errata no pide el flujo completo; para el tiering usar el de `evidence-first-development` y `verification-lattice`.

- **Resultado y supuestos.** Resume el resultado pedido y los supuestos que afectan a comportamiento, riesgo o alcance. Si hay varias lecturas con efectos distintos, pide aclaración cuando sea posible; si la tarea autoriza resolver de forma autónoma, elige la opción más conservadora y deja el supuesto escrito.
- **Éxito observable.** Exprésalo como resultado más una comprobación reproducible, con un caso inválido y los límites relevantes cuando cambie el comportamiento.
- **Cambio mínimo.** El menor cambio que satisface los criterios. Ninguna opción, abstracción ni refactor sin requisito verificable; la complejidad extra se justifica por contrato, riesgo o patrón del proyecto. No se omite validación ni manejo de errores que exijan el contrato, el modelo de amenazas o las reglas locales (fail-closed).
- **Ficheros esperados.** Lista los ficheros que vas a tocar y enlaza cada cambio con un criterio. Conserva el estilo local; no limpies deuda ajena y retira solo los residuos que crea este cambio. Todo fichero fuera de la lista lleva una explicación breve.
- **Varias etapas.** Anota `paso → comprobación`.

No es un gate nuevo ni una regla absoluta de «ante la duda, para»: en ejecución desatendida se resuelve con criterio y se deja constancia.
