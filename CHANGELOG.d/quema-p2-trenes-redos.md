### Fixed

- El test que comprueba que la expresión de correo antigua era cuadrática
  dejaba de pasar a veces en máquinas cargadas. Ahora mide tiempo de CPU del
  proceso en vez de reloj de pared, alterna las medidas pequeña y grande y
  repite más veces. El corte sigue en 8.
