### Arreglado

- El guard de delegación y el validador de dispatch de subagentes ya no dejan pasar una entrada vacía o con JSON roto: ahora la bloquean con un mensaje claro (antes la permitían sin comprobar nada). Los tests que aceptaban «0 o 2» como resultado válido exigen ahora el resultado exacto. Los cambios en los hooks van como parche aparte.
