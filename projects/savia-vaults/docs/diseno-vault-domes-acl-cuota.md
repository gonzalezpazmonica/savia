# Diseño: `vault_domes` con permiso y cuota separados

Estado: propuesta (paso 1 del rediseño de PR #1806; sin código). Sustituye el filtro actual, que llama a `authorize()` por cúpula y mezcla permiso con cobro.

## Por qué se rediseña

Tres HOLD seguidos de Codex sobre #1806 son el mismo defecto visto desde tres lados: `authorize()` hace a la vez ACL y cobro de cuota, y `vault_domes` lo llama una vez por cúpula.

- HOLD-A (primero): con cuota 1 y dos cúpulas, la segunda autorización falla por cuota y el `catch` la toma por denegación ACL.
- HOLD-B (segundo): el `catch` descarta también `unauthorized` (token ausente o inválido) y devuelve `[]`.
- HOLD-C (tercero): se cobra con `domes[0]`; si es N1, `authorize()` responde como `anonymous` y no cobra.

Raíz común: la cuota agotada es un `AuthError('forbidden')` con el mismo código que una denegación ACL (`controller.ts`, rama `Quota exceeded`), así que ningún `catch` puede distinguirlas. Mientras eso siga así, cada parche desplaza el hueco.

## Modelo

Tres decisiones independientes, en este orden y una sola vez por llamada:

1. **Identidad** (una vez, no por cúpula): sin token → `anonymous`; token válido → usuario; token presente e inválido o caducado → `unauthorized`. N1 se lee como anónimo, igual que en `vault_read`; por eso `unauthorized` solo cuenta si alguna cúpula exige identidad (no N1).
2. **Permiso** (por cúpula, función pura, sin efectos): `acl(identidad, cúpula)` devuelve `allow` o `deny(motivo)`. Cubre rol, alcance de credencial (SE-423), nivel de confidencialidad, salida a nube de N3+ y cúpula inexistente o inactiva. No toca la cuota ni el contador.
3. **Cuota** (una vez, después del permiso): se cobra una sola solicitud a la identidad si el resultado incluye al menos una cúpula no N1. Un resultado solo N1 no se cobra, como `vault_read` de N1. La cuota no depende de qué cúpula va primera.

Después se calculan los `noteCount`. No cobran.

Reglas de agregación tras el paso 2:

- Toda denegación ACL se filtra (la cúpula no aparece). Un fallo que no sea `AuthError` se propaga; nunca se filtra.
- Precedencia: `unauthorized` antes que `forbidden`. Si no queda ninguna cúpula y el registro tenía cúpulas activas, es un error explícito, no `[]`: `unauthorized` si falta identidad válida y queda alguna cúpula no N1 que la exige (caso 6), `forbidden` si la identidad es válida y quedan cúpulas que no puede leer (caso 14). Si solo quedan N1, se listan (casos 4 y 7). Si la carrera deja cero cúpulas, ni `unauthorized` ni `forbidden` (no es un fallo de identidad ni de permiso): error interno (caso 19).
- Un `unauthorized` nunca se filtra en silencio: ni el token ausente con cúpulas no N1 se resuelve devolviendo solo las N1 (caso 5).
- Si el registro no tiene cúpulas activas, `[]` es la respuesta verdadera y comprobable (caso 3). Es el único vacío permitido; una cúpula que se desactiva durante la llamada y deja el resultado vacío no cuenta (caso 19): se evalúa contra el registro visto al listar.
- La cuota agotada nunca degrada el resultado a «solo N1» ni a lista parcial: error y nada más.
- ACL antes que cuota: quien no puede leer nada recibe `forbidden`, no `quota_exceeded`, y no se le cobra.

## Errores que ve el cliente

| Código | Cuándo | `how_to_proceed` |
|---|---|---|
| `unauthorized` | token ausente con alguna cúpula no N1; token inválido o caducado con alguna no N1; fichero de usuarios desaparecido | configura o renueva `SAVIA_AUTH_TOKEN` |
| `forbidden` | identidad válida y ninguna cúpula legible (con registro no vacío) | pide acceso a quien administra la cúpula |
| `quota_exceeded` (código nuevo) | permiso concedido, cobro rechazado | espera a que se libere la ventana; no cambies de credencial |
| error interno (`isError`, sin código de auth) | fallo no de auth en usuarios, cuota o ACL | reintenta; si persiste, avisa a quien administra el servicio |

Cambio de contrato necesario: `AuthError` gana el código `quota_exceeded` (hoy usa `forbidden`), y `howToProceed` deja de decir «no reintentes con la misma credencial» para él, porque esa frase es falsa en una cuota. El cobro pasa a una operación propia del controlador (cobrar una solicitud a una identidad ya resuelta) en vez de colgar de `authorize()`.

Fallo de backend en un `noteCount`: la cúpula sigue en la lista con `noteCount: null` y `error: "storage_unavailable"`. No se cuenta como 0 (hoy `catch {}` lo disfraza).

## Tabla de casos

`Cobra` = unidades de cuota consumidas. Los niveles N1/N2+ describen las cúpulas activas del registro.

| # | Caso | Resultado esperado | Error exacto | Cobra | HOLD |
|---|---|---|---|---|---|
| 1 | Sin autenticación configurada (nunca hubo usuarios) | Todas las cúpulas activas, salvo las N3+ si el cliente es de nube (caso 18: la salida a nube se aplica antes de mirar usuarios) | — | 0 | |
| 2 | Hubo usuarios y falta el fichero de usuarios | Error | `unauthorized`: «No se encuentra el fichero de usuarios: acceso denegado» | 0 | |
| 3 | Registro sin cúpulas activas | `[]` | — | 0 | |
| 4 | Sin token; solo cúpulas N1 | Lista de las N1 | — | 0 | |
| 5 | Sin token; N1 y N2+ | Error; no se devuelve un inventario parcial (comportamiento actual, se mantiene) | `unauthorized`: «Authentication required…» | 0 | HOLD-B |
| 6 | Sin token; solo N2+ | Error, no `[]` | `unauthorized`: «Authentication required…» | 0 | HOLD-B |
| 7 | Token inválido o caducado; solo N1 | Lista de las N1 (N1 no valida token, como `vault_read`) | — | 0 | |
| 8 | Token inválido o caducado; hay alguna no N1 | Error, sin degradar a N1 | `unauthorized`: «Invalid or expired token» | 0 | HOLD-B |
| 9 | Usuario válido; solo hay N1 | Lista de las N1 | — | 0 | |
| 10 | Usuario válido; una N2 legible | Esa N2 | — | 1 | |
| 11 | Usuario válido; N1 primera y N2 legible | N1 y N2 | — | 1 | HOLD-C |
| 12 | Usuario válido; A y B N2 legibles, sin cuota activa | A y B | — | 0 | HOLD-A |
| 13 | Lector de B; A existe y no tiene permiso | Solo B, formato intacto | — | 1 | HOLD-A |
| 14 | Usuario válido sin permiso en ninguna; no hay N1 | Error, no `[]` | `forbidden`: sin cúpulas legibles | 0 | |
| 15 | Usuario válido sin permiso en ninguna no N1; hay N1 | Solo las N1 | — | 0 | HOLD-C |
| 16 | Credencial con alcance restringido a un subconjunto | Solo ese subconjunto (más N1) | — | 1 | |
| 17 | Rol insuficiente para N3+ (lector donde se exige escritor) | Esa cúpula se filtra; el resto sigue | — | 1 si queda alguna no N1 | |
| 18 | N3+ con cliente de nube | Esas cúpulas se filtran; si no queda ninguna, caso 14 | `forbidden` solo si no queda nada | 1 si queda alguna no N1 | |
| 19 | Una cúpula se desactiva entre listarla y autorizarla | Se omite como si no existiera. Si quedan cúpulas, se aplican los casos 4-18 sobre las restantes (solo N1 restantes: lista, casos 4 y 7). Si no queda ninguna, error explícito, no `[]` | `unauthorized` solo si falta identidad válida y queda alguna no N1; `forbidden` solo si la identidad es válida y quedan cúpulas no legibles; si se vacía por completo: error interno («el registro cambió durante la llamada»), ni `unauthorized` ni `forbidden` | 0 si no queda ninguna no N1; si no, 1 | |
| 20 | Cuota 1; dos N2 legibles | Ambas; cuota a 0 | — | 1 | HOLD-A |
| 21 | Llamada siguiente al caso 20 (cuota 0) | Error, sin lista parcial ni `[]` | `quota_exceeded`: «Quota exceeded for "<usuario>"» | 0 | HOLD-A |
| 22 | Cuota agotada; N1 y N2 legibles | Error; no se degrada a solo N1 | `quota_exceeded` | 0 | HOLD-C |
| 23 | Cuota agotada; ninguna no N1 legible | Error de permiso, no de cuota | `forbidden`: sin cúpulas legibles | 0 | HOLD-A |
| 24 | Cuota agotada; solo N1 legibles | Lista de las N1 | — | 0 | HOLD-C |
| 25 | La cuota se agota durante la llamada (otra solicitud concurrente se lleva la última unidad entre el permiso y el cobro) | Una gana; la otra recibe error, sin lista | `quota_exceeded` | 1 / 0 | HOLD-A |
| 26 | Cuota inactiva (ningún límite configurado) | Igual que sin cuota | — | 0 | |
| 27 | `storage.list` falla en una cúpula | Esa cúpula con `noteCount: null` y `error: "storage_unavailable"`; las demás normales | — | 1 | |
| 28 | `storage.list` falla en todas | Todas con `noteCount: null` y `error`; no `[]` | — | 1 | |
| 29 | Fallo no de auth en usuarios o ACL (fichero corrupto, excepción) | Se propaga; no se filtra | error interno | 0 | HOLD-B |
| 30 | Excepción en tiempo de ejecución del almacén de cuota (`check`/`record` lanzan) | Se propaga; no se filtra ni se concede | error interno | 0 | HOLD-A |
| 31 | Fichero de cuotas corrupto al cargar (hoy `UserQuotaStore.load()` solo avisa por stderr, deja las cuotas vacías y concede sin límite: falla abierta) | Cambio necesario: la carga fallida deja el almacén en estado de error y todo cobro lanza; no se concede | error interno | 0 | HOLD-A |
| 32 | Sin registro de cúpulas (`!domeRegistry`; hoy devuelve una entrada sintética N2 sin autorizar nada) | Se autoriza esa cúpula única como cualquier N2; sin identidad válida, `unauthorized` | `unauthorized` si falta identidad | 1 si hay autenticación activa; si no, como el caso 1 | |
| 33 | Registro en estado de error (`refreshRegistry` / `getState().error`) | Política vigente SE-480 R1 (`src/registry/domes.ts:141-160`), sin excepción: se lista el último registro válido más un aviso de estado saneado como el de `publicRegistryState` (sin cobrar por el aviso) | — | según el resto | |

Cobertura de los HOLD: HOLD-A → casos 12, 13, 20, 21, 23, 25, 30, 31; HOLD-B → 5, 6, 8, 29; HOLD-C → 11, 15, 22, 24.

## Invariantes (cada uno con su prueba)

1. Fail-closed: ante duda de identidad o de cuota, error. Nunca se amplía la lista.
2. Ningún agotamiento se disfraza de denegación ni al revés: `quota_exceeded` y `forbidden` son códigos distintos (casos 21 y 23 lo prueban a la vez).
3. Nunca `[]` silencioso: solo el caso 3, con registro realmente vacío.
4. Un cobro por llamada (casos 11, 12, 20); cero si el resultado es solo N1 (4, 9, 15, 24).
5. El permiso no tiene efectos secundarios: llamar a `acl()` N veces no cambia ningún contador.

## Orden de trabajo (paso 2, tras aprobar este documento)

1. Pruebas de los 33 casos, ejecutadas contra el código actual; el conjunto de rojos se mide ejecutándolas, no se declara de antemano.
2. `AuthError` con `quota_exceeded`, `howToProceed` y la operación de cobro del controlador.
3. `vault_domes` con identidad, permiso, cuota y recuento en ese orden.

Decisiones que este documento fija y que cambian el comportamiento actual: caso 27 y 28 (hoy cuentan 0), caso 31 (hoy falla abierta), caso 32 (hoy no autoriza, no exige identidad ni cobra; pasa a autorizar y a cobrar 1 con autenticación activa), el nuevo código `quota_exceeded` y el error explícito en lugar de `[]` en los casos 14 y 23. El caso 33 no cambia la política del registro (último registro válido más aviso), pero fija que el aviso salga en `vault_domes` y no cobre. El caso 5 se mantiene como hoy. Si la operadora prefiere devolver solo las N1 sin token, sería una excepción al HOLD-B y exigiría una marca en la respuesta (`partial: "auth_required"`); el argumento en contra es que filtra en silencio un `unauthorized`.
