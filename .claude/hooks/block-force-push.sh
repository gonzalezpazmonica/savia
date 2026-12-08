#!/bin/bash
set -uo pipefail
# block-force-push.sh — Bloquea git push --force y commits directos a main
# Usado por: commit-guardian (PreToolUse hook)
# Profile tier: security

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Read stdin with timeout to avoid hanging if no input arrives
# Uses timeout+cat to handle input that may lack trailing newline
INPUT=""
if INPUT=$(timeout 3 cat 2>/dev/null); then
  :
fi

# SE-453 S2: sin jq se degrada a un parseo con grep; si tampoco se puede evaluar, sale 2 (nunca 0 sin evaluar).
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"
hook_extract_command "$INPUT" || exit 2
COMMAND="$HOOK_COMMAND"

if [ -z "$COMMAND" ]; then
  exit 0
fi

# Análisis por palabras de shell (HOLD de Codex sobre la PR #1775, ronda 3, P1). Las regex de más abajo no
# entienden argumentos compuestos (`git -c user.name='x y' push --force`, `bash -c "…"`, `eval '…'`, un echo
# canalizado a sh): lib/git-guard-shellparse.py separa la orden como lo haría el shell y analiza las palabras,
# también el texto que se pasa a un intérprete, de forma recursiva con tope. Comillas sin cerrar: bloquea.
# Ronda 4 (P1): una expansión opaca ($VAR, $(…), comillas invertidas) en el texto que reinterpreta un shell (eval,
# sh -c, un echo canalizado a sh) BLOQUEA: un análisis estático no resuelve su valor. Las formas literales se siguen
# analizando. Coste aceptado: `eval "$(ssh-agent)"` queda bloqueada para los agentes, que pueden hacer lo mismo sin eval.
# Defensa de fondo: la protección de main en GitHub ya prohíbe el force push y el borrado, también a los
# administradores; este hook protege el resto de ramas y adelanta el error.
# Misma gramática que el puerto TS (.opencode/plugins/guards/block-force-push.ts). Las regex siguen como red
# adicional. Fallo cerrado (revision r1, P2-4): sin python3, sin el analizador o con cualquier salida distinta de
# 0 del analizador (excepcion incluida) la orden se bloquea; no se degrada a las regex.
SHELLPARSE="$(dirname "${BASH_SOURCE[0]}")/lib/git-guard-shellparse.py"
if command -v python3 >/dev/null 2>&1 && [[ -f "$SHELLPARSE" ]]; then
  printf '%s' "$COMMAND" | python3 -I "$SHELLPARSE"
  RC=$?
  if [[ $RC -ne 0 ]]; then
    [[ $RC -eq 2 ]] || echo "BLOQUEADO: el analizador de órdenes falló (código $RC); fallo cerrado." >&2
    exit 2
  fi
else
  echo "BLOQUEADO: sin python3 o sin lib/git-guard-shellparse.py no se puede analizar la orden (fallo cerrado)." >&2
  exit 2
fi

# Continuaciones: una barra invertida impar al final de línea une la siguiente (`git push origin \⏎main`
# ejecuta un push a main). grep evalúa línea a línea, así que se evalúan las líneas tal cual y, además, la
# orden con las continuaciones unidas (sin barra ni salto, como el shell). Mismo criterio en el puerto TS.
JOINED=$(printf '%s\n' "$COMMAND" | LC_ALL=C awk '{ if (match($0, /\\+$/) && RLENGTH % 2) printf "%s", substr($0, 1, length($0) - 1); else print }')
if [[ "$JOINED" != "$COMMAND" ]]; then
  COMMAND="$COMMAND"$'\n'"$JOINED"
fi

# Inicio de una orden git real: al principio de una línea, tras un separador, al abrir un subshell o
# dentro de `bash -c "…"`/`bash -lc`/`sh -c '…'`/`fish`/`tcsh`/`csh -c`/`script -qc`/`eval`/`su -c '…'`/`ssh host '…'`/
# `find -exec`, con lo que puede ir delante (VAR=valor, los envoltorios env, command, sudo, doas, pkexec, runuser,
# nohup, time, exec, xargs, nice, ionice, stdbuf, setsid, timeout, strace, ltrace, unbuffer y watch con sus opciones
# —`sudo -u x`, `env -i`, `timeout -s KILL 30`—, chroot y flock con su argumento posicional —`chroot /`,
# `flock fichero`—, then, do, if, !, {), una ruta o una barra
# invertida delante de git (`/usr/bin/git`, `\git`) y opciones globales de git (-C dir, -c clave=valor,
# --no-pager…). Una mención dentro de un mensaje o de un echo no casa.
# Sin `\b`: es extensión GNU y BSD grep (macOS) puede no reconocerla; `(^|[^[:alnum:]_])` vale en los dos.
# Una bandera corta combinada con f (`-fu`, `-uf`) fuerza igual que `-f`.
# grep evalúa línea a línea: una orden en la línea 2 de un bloque multilínea también casa (SE-453).
# El puerto TS (.opencode/plugins/guards/block-force-push.ts) lleva la misma gramática con el flag m, escrita
# sin ambigüedades para que V8 no se cuelgue en vueltas atrás (grep no tiene ese problema).
GIT_AT='(^|[;&|(`]|\$\(|[[:space:]]-exec(dir)?[[:space:]]|(^|[^[:alnum:]_])(((ba|z|da|k|t?c|fi)?sh|script)([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*c|eval|su([[:space:]]+(-[A-Za-z-]*|[^-[:space:]"'"'"'][^[:space:]]*))*[[:space:]]+(-[A-Za-z]*c|--command)|ssh([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+[^-[:space:]"'"'"'][^[:space:]]*)[[:space:]]+["'"'"']?)[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|(env|command|sudo|doas|pkexec|runuser|nohup|time|exec|xargs|nice|ionice|stdbuf|setsid|timeout|strace|ltrace|unbuffer|watch)([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*|timeout[[:space:]]+[^[:space:]]+|(flock|chroot)([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^-[:space:]][^[:space:]]*|[0-9][0-9.]*[smhd]?|then|do|else|if|elif|while|until|!|\{)[[:space:]]+)*(\\|[^[:space:]]*/)?git(([[:space:]]+(-C|-c|--git-dir|--work-tree)[[:space:]]+(\"[^\"]*\"|'"'"'[^'"'"']*'"'"'|[^-[:space:]][^[:space:]]*))|([[:space:]]+--?[A-Za-z][A-Za-z-]*(=[^[:space:]]+)?))*[[:space:]]+'
# Fin de una opción o de un nombre de rama: espacio, fin de línea, separador o cierre de comillas.
END='([[:space:]]|$|[;&|)"'"'"'`])'
# main/master como destino de un push de esta misma orden (sin cruzar ;, & ni |): palabra suelta o tras
# `:` o `+` de un refspec, o tras refs/heads/ o refs/remotes/<remoto>/ (`HEAD:main`, `+main`,
# `refs/heads/main`, `heads/main` —git lo resuelve a refs/heads/main—, `main:main`); `main-fix` y
# `feature/main` no casan.
PUSH_MAIN='push[[:space:]]+([^;&|]*([[:space:]:+"'"'"']|(refs/|[[:space:]:+"'"'"'])heads/|refs/remotes/[^/[:space:]]+/))?(main|master)([[:space:]:]|$|[;&|)"'"'"'`])'
# main/master como destino: palabra suelta o tras `:`, `+` o `/` de un refspec; `main-fix` no casa.
MAIN_REF='(^|[[:space:]:+"'"'"']|(refs/|[[:space:]:+"'"'"'])heads/|refs/remotes/[^/[:space:]]+/)(main|master)([[:space:]:;&|)"'"'"'`]|$)'

# Bloquear force push (permite --force-with-lease en ramas no-main)
# --force-with-lease es más seguro: falla si el remoto avanzó sin nuestro conocimiento.
# Requerido en flujo de rebase de PRs en cola (SPEC-105).
IS_FORCE_WITH_LEASE=no
IS_BARE_FORCE=no
IS_PUSH_TO_MAIN=no

if echo "$COMMAND" | grep -iE "${GIT_AT}push[[:space:]]+.*--force-with-lease" > /dev/null; then
  IS_FORCE_WITH_LEASE=yes
fi
if echo "$COMMAND" | grep -iE "${GIT_AT}push[[:space:]]+([^;&|]*[[:space:]])?((--force|--mirror|-[A-Za-z]*f[A-Za-z]*)${END}|[\"']?\+[^[:space:]])" > /dev/null; then
  IS_BARE_FORCE=yes
fi
# Sin GIT_AT a propósito: solo cuenta junto a IS_FORCE_WITH_LEASE (anclado), así que el lease y la mención de
# main pueden estar en órdenes distintas de la misma línea (lado seguro). No «arreglarlo» sin probar la paridad TS.
# --all actualiza también main sin nombrarla; con lease cuenta como push a main.
GIT_OPTS_ERE='(([[:space:]]+(-C|-c|--git-dir|--work-tree)[[:space:]]+("[^"]*"|'"'"'[^'"'"']*'"'"'|[^-[:space:]][^[:space:]]*))|([[:space:]]+--?[A-Za-z][A-Za-z-]*(=[^[:space:]]+)?))*'
if echo "$COMMAND" | grep -iE "git${GIT_OPTS_ERE}[[:space:]]+push[[:space:]]+(.*${MAIN_REF}|([^;&|]*[[:space:]])?--all${END})" > /dev/null; then
  IS_PUSH_TO_MAIN=yes
fi

# Bare --force (o refspec `+rama` o --mirror, que fuerzan igual: --mirror fuerza y borra refs remotas) siempre bloqueado, aunque otra parte de la orden lleve --force-with-lease (SE-453):
# la regex de force no casa con --force-with-lease, así que un yes aquí es un --force/-f real.
if [[ "$IS_BARE_FORCE" == "yes" ]]; then
  echo "BLOQUEADO: git push --force no está permitido. Usa --force-with-lease." >&2
  exit 2
fi

# --force-with-lease a main/master bloqueado (solo permitido en ramas feature)
if [[ "$IS_FORCE_WITH_LEASE" == "yes" && "$IS_PUSH_TO_MAIN" == "yes" ]]; then
  echo "BLOQUEADO: --force-with-lease a main/master no permitido." >&2
  exit 2
fi

# Bloquear push directo a main/master
# FIX: Add anchoring for compound command separators
if echo "$COMMAND" | grep -iE "${GIT_AT}${PUSH_MAIN}" > /dev/null; then
  echo "BLOQUEADO: Push directo a main/master no permitido. Usa rama + PR." >&2
  exit 2
fi

# Bloquear commit --amend sin confirmación explícita
# FIX: Add anchoring for compound command separators
if echo "$COMMAND" | grep -iE "${GIT_AT}commit[[:space:]]+.*--amend" > /dev/null; then
  echo "BLOQUEADO: git commit --amend puede destruir commits anteriores. Crea un commit nuevo." >&2
  exit 2
fi

# Bloquear reset --hard
# FIX: Add anchoring for compound command separators
if echo "$COMMAND" | grep -iE "${GIT_AT}reset[[:space:]]+--hard" > /dev/null; then
  echo "BLOQUEADO: git reset --hard puede perder trabajo. Usa git stash o git revert." >&2
  exit 2
fi

# Mención que puede llegar a ejecutarse (SE-510 D3.5, revisión r3; misma expresión que EXEC_PATH en el puerto TS).
# Las reglas de arriba van ancladas a una orden real, así que una mención dentro de un echo/printf pasa. Pero si la
# orden tiene, en cualquier parte y con o sin comillas, una redirección de salida (`>`, `>>`, `>|`, `&>`), una
# tubería (`| sh`, `| tee`, `| xargs`; `||` no lo es), una sustitución (`$(`, comilla invertida, `<(`, `${ …; }`
# de bash 5.3) o `printf -v`, el texto del echo puede ejecutarse (`echo … > x.sh; sh *.sh`): entonces se aplican
# sin anclar las reglas del respaldo del puerto TS al texto de cada echo/printf (fail-closed).
# Solo a ese texto (revisión r1 sobre 69a7c20ef, P1-1): desde la palabra echo/printf —esté o no entre comillas, con
# ruta o sin ella— hasta el siguiente `;`, `&`, `|` o salto de línea fuera de comillas (`>&`/`<&` son redirecciones).
# Una orden real con tubería (`git rebase origin/main 2>&1 | tail`) o un grep que busca la mención no hereda las
# reglas solo-TS. TS es más estricto ahí, su respaldo mira toda la orden: asimetrías PAR-tsonly-* del corpus.
EXEC_PATH='>|(^|[^|])\|([^|]|$)|\$\(|`|<\(|\$\{([[:space:]|]|$)|printf[[:space:]]+["'"'"']?-v'
if printf '%s\n' "$COMMAND" | grep -E "$EXEC_PATH" > /dev/null; then
  ECHO_TEXT=$(printf '%s\n' "$COMMAND" | LC_ALL=C awk 'BEGIN { RS = "\001" } {
    n = length($0); q = ""; cap = 0; buf = ""
    for (i = 1; i <= n; i++) {
      ch = substr($0, i, 1)
      if (!cap && (ch == "e" || ch == "p") && (i == 1 || substr($0, i - 1, 1) !~ /[A-Za-z0-9_.-]/) &&
          substr($0, i, 7) ~ /^(echo|printf)([^A-Za-z0-9_.-]|$)/) cap = 1
      if (cap) buf = buf ch
      if (q == "\047") { if (ch == "\047") q = ""; continue }
      if (ch == "\\") { i++; if (cap && i <= n) buf = buf substr($0, i, 1); continue }
      if (q == "\"") { if (ch == "\"") q = ""; continue }
      if (ch == "\047" || ch == "\"") { q = ch; continue }
      if (cap && (ch == ";" || ch == "|" || ch == "\n" || (ch == "&" && (i == 1 || substr($0, i - 1, 1) !~ /[<>]/)))) {
        print buf; buf = ""; cap = 0
      }
    }
    if (cap) print buf
  }') || ECHO_TEXT="$COMMAND" # sin awk o con error, la orden entera (fail-closed)
  # HOLD f11 P1-1: `git -C dir push --force` dentro de un echo con tubería se ejecuta; la subórden no va pegada
  # a `git`, así que se admiten las opciones globales (-C/-c/--git-dir/--work-tree con valor, --no-pager…).
  G='git(([[:space:]]+(-C|-c|--git-dir|--work-tree)[[:space:]]+("[^"]*"|'"'"'[^'"'"']*'"'"'|[^-[:space:]][^[:space:]]*))|([[:space:]]+--?[A-Za-z][A-Za-z-]*(=[^[:space:]]+)?))*[[:space:]]+'
  for FLOOR in \
    "${G}push[[:space:]]+(.*[[:space:]])?(--force|--mirror|-[A-Za-z]*f[A-Za-z]*)([[:space:]]|\$)" \
    "${G}push[[:space:]]+(.*[[:space:]:\"'])?\\+[^[:space:]]" \
    "${G}push[[:space:]]+(.*[[:space:]])?origin[[:space:]]+(main|master)([^[:alnum:]_./-]|\$)" \
    "${G}push[[:space:]]+([^;&|]*([[:space:]:+\"']|heads/|refs/remotes/[^/[:space:]]+/))?(main|master)([^[:alnum:]_./-]|\$)" \
    "${G}reset[[:space:]]+--hard" \
    "${G}push[[:space:]]+.*--delete[[:space:]]+origin[[:space:]]+main" \
    "${G}checkout[[:space:]]+--force" \
    "${G}rebase[[:space:]]+origin/(main|master)"; do
    if printf '%s\n' "$ECHO_TEXT" | grep -iE "$FLOOR" > /dev/null; then
      echo "BLOQUEADO: un echo/printf menciona una operación git destructiva y la orden tiene redirección, tubería o sustitución por la que puede ejecutarse. Quita la redirección o la mención." >&2
      exit 2
    fi
  done
fi

exit 0
