# Arnés de pruebas de merge-sprint: ejercita la lógica de `run` y `merge_at` contra un gh falso SIN debilitar el guion real.
#
# scripts/merge-sprint.sh se niega a fusionar con cualquier MERGE_SPRINT_TEST_MODE distinto de vacío o 0 (dos guardas:
# cmd_run y merge_at). Las pruebas de la lógica de fusión necesitan llegar al `gh pr merge` falso, así que usan una COPIA
# del guion, en un árbol temporal, con exactamente esas dos guardas retiradas. El guion del repo no cambia, y la copia
# solo existe bajo el TMPDIR de cada prueba. Si el guion añade o cambia una guarda, `ms_unguarded_root` falla en voz
# alta (la copia debe diferir del original en esas dos líneas y nada más): nada de copias que deriven en silencio.
#
# Uso (desde setup, con el directorio de trabajo en la raíz del repo):
#   ms_unguarded_root "$TMPDIR_T/uroot"       # crea <dest>/scripts/* y <dest>/config (enlaces) con merge-sprint.sh parcheado
#   SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"

MS_GUARD_RE='^  \[\[ -z "\$\{MERGE_SPRINT_TEST_MODE:-\}" \|\| "\$\{MERGE_SPRINT_TEST_MODE\}" == 0 \]\] \|\| die "modo de prueba no puede fusionar" 3$'

ms_unguarded_root() {  # ms_unguarded_root <destino> → MS_UNGUARDED=<destino>; 1 si el guion real ya no encaja con el arnés
  local dest="$1" repo n
  repo="$(pwd)"
  [[ ! -e "$dest" ]] || find "$dest" -delete   # idempotente: una prueba puede rehacer su entorno
  mkdir -p "$dest/scripts" || return 1
  # Un solo `ln` para los ~1000 ficheros de scripts/: un bucle con basename+ln por fichero costaba ~13 s por prueba
  # (la trampa DEBUG de bats multiplica cada iteración) y hacía parecer colgadas las suites grandes.
  find "$repo/scripts" -mindepth 1 -maxdepth 1 ! -name merge-sprint.sh -exec ln -s -t "$dest/scripts" {} + || return 1
  ln -s "$repo/config" "$dest/config" || return 1
  n=$(grep -cE "$MS_GUARD_RE" "$repo/scripts/merge-sprint.sh")
  if [[ "$n" != 2 ]]; then echo "arnés: se esperaban 2 guardas de modo de prueba en merge-sprint.sh, hay $n" >&2; return 1; fi
  grep -vE "$MS_GUARD_RE" "$repo/scripts/merge-sprint.sh" > "$dest/scripts/merge-sprint.sh" || return 1
  chmod +x "$dest/scripts/merge-sprint.sh"
  if [[ "$(diff "$repo/scripts/merge-sprint.sh" "$dest/scripts/merge-sprint.sh" | grep -c '^[<>]')" != 2 ]]; then
    echo "arnés: la copia difiere en más de las dos guardas" >&2; return 1
  fi
  MS_UNGUARDED="$dest"
}
