### Fixed

- `savia-runs.sh`, cerrojo sin `flock`: dos procesos podían tomarlo a la vez. El `mkdir` de uutils 0.10.0 no es exclusivo (60 de 500 rondas con dos ganadores; GNU, 0 de 500), así que ahora quien excluye es la creación con `noclobber` del fichero `pid`.
- `savia-runs.sh`, cerrojo sin `flock`: al romper un huérfano se podía romper el cerrojo que otro proceso vivo acababa de tomar. El PID se vuelve a leer tras comprobar que ha muerto y la rotura va de uno en uno (`break.N` dentro del `lockdir`; si el rompedor muere, se toma el número siguiente).
