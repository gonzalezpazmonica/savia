### Arreglado

- El guard de delegación y el validador de dispatch de subagentes ya no dejan pasar una entrada vacía o con JSON roto: en los perfiles standard y strict la bloquean con un mensaje claro (antes la permitían sin comprobar nada). En el perfil minimal el guard de delegación sigue apagado entero, como antes. Los tests que aceptaban «0 o 2» como resultado válido exigen ahora el resultado exacto. Es un arreglo parcial de la auditoría de delegación: siguen abiertos la profundidad de delegación, la comprobación de spec y de tipo de subagente, y la lista de herramientas por agente.
