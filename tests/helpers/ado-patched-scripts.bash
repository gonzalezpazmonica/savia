# Helper de tests: copia de los scripts de escritura ADO con el aprobador fijado a un directorio de
# prueba. Producción no lee el directorio del aprobador del entorno (ado-confirm.sh), así que los
# tests parchean una COPIA en vez de usar una variable.
# Uso: ado_patched_copy <raíz del repo> <destino> <directorio del aprobador>
# Deja en <destino>: azdevops-queries.sh, ado-bridge.sh, ado-approve.sh y lib/ado-confirm.sh.
# Falla (return 1) si ado_approver_dir no se pudo parchear, para que un reformateo del original no
# deje la copia apuntando al ~/.savia/ado-approver real de quien ejecuta.
ado_patched_copy() {
  local root="$1" dest="$2" appr="$3"
  mkdir -p "$dest/lib" || return 1
  cp "$root/scripts/azdevops-queries.sh" "$root/scripts/ado-bridge.sh" "$root/scripts/ado-approve.sh" "$dest/" || return 1
  cp "$root/scripts/lib/ado-confirm.sh" "$dest/lib/" || return 1
  python3 - "$dest/lib/ado-confirm.sh" "$appr" <<'PYX' || return 1
import re, sys
p, d = sys.argv[1:3]
s = open(p).read()
s, n = re.subn(r"ado_approver_dir\(\) \{.*?\n\}\n",
               lambda m: "ado_approver_dir() { printf '%s' '" + d + "'; }\n", s, count=1, flags=re.S)
if n != 1:
    sys.stderr.write("ado_patched_copy: no se pudo parchear ado_approver_dir en " + p + "\n")
    sys.exit(1)
open(p, "w").write(s)
PYX
}
