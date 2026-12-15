## Fixed

- Los gates de coherencia ya no se abren cuando falta o está incompleta la política: `coherence-gates.sh` termina con error. `coherence-court.sh score` exige los cuatro contadores (antes, sin argumentos, daba 100 y aprobaba). El informe de cierre marca como no verificada la evidencia que sale de un log aportado a mano, y su tabla muestra «sí (no verificado)» en los criterios que dependen de ese log; el aviso solo sale cuando hay log.
