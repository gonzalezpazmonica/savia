#!/bin/bash
set -uo pipefail
# block-force-push.sh — Lista de permitidos para el push; bloquea además amend y reset --hard
# Usado por: commit-guardian (PreToolUse hook)
# Profile tier: security

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Binarios solo de directorios del sistema no escribibles: un jq plantado delante en
# PATH devolvía 0 con salida vacía y la orden se leía como vacía. Sin la librería: fallo cerrado.
# shellcheck source=/dev/null
source "$LIB_DIR/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [block-force-push]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path

# Read stdin with timeout to avoid hanging if no input arrives
# Uses timeout+cat to handle input that may lack trailing newline
# (sin timeout en los directorios de confianza, macOS sin coreutils, se lee con cat a secas).
INPUT=""
if command -v timeout >/dev/null 2>&1; then
  INPUT=$(timeout 3 cat 2>/dev/null) || true
else
  INPUT=$(cat 2>/dev/null) || true
fi

# SE-453 S2: sin jq se degrada a un parseo con grep; si tampoco se puede evaluar, sale 2 (nunca 0 sin evaluar).
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"
hook_extract_command "$INPUT" || exit 2
COMMAND="$HOOK_COMMAND"

if [ -z "$COMMAND" ]; then
  exit 0
fi

# ── Lista de permitidos para `push` (PR #1775; decisión de la operadora, 2026-12-08, tras siete rondas) ─────────
# El análisis de órdenes (tokenizador, eval, sh -c, tuberías, lectores de la entrada estándar) no se cierra nunca:
# cada parche abría una variante. Se sustituye por una puerta literal, cerrada por construcción:
#   1. Disparador amplio y barato: la orden se examina si su texto crudo contiene «push» (sin distinguir
#      mayúsculas, en cualquier parte: comillas, variables, here-strings). También se mira la orden sin comillas
#      ni barras invertidas, para que `pu''sh` o `p\ush` no esquiven el disparador.
#   2. Con «push», solo pasa si TODA la orden encaja en la lista; si no, se bloquea mostrando las formas válidas:
#        [cd <ruta> &&] git [-C <ruta>] push [-q|--quiet|-u|--set-upstream]... origin <destino> [2>&1] [| filtro]...
#        <destino> = agent/<n> | HEAD:agent/<n> | HEAD:refs/heads/agent/<n> | <sha>:agent/<n> | <sha>:refs/heads/agent/<n>
#        <n> en [A-Za-z0-9._/-]+ sin «..»; filtro = tail|head [-n N|-N] | grep [-v] '<patrón>'
#      Sin `;`, `$`, comillas invertidas, «eval» ni variables en la orden de push. --delete, --force*, --mirror,
#      --all, --tags y los refspecs con `+` no están en la lista, así que se bloquean siempre.
# Mismo diseño y misma tabla de casos en el puerto TS (.opencode/plugins/guards/block-force-push.ts).
# Cambio de política: los agentes hacen push solo con ramas literales agent/…
# La protección de main en GitHub impide además el force push y el borrado de main, también a la administración.
TAB=$'\t'
_W="[ ${TAB}]"
_S="${_W}+"
_O="${_W}*"
_PATH='[A-Za-z0-9._/@][A-Za-z0-9._/@-]*'
_NAME='[A-Za-z0-9._/-]+'
_TARGET="(agent/${_NAME}|(HEAD|[0-9a-fA-F]{7,40}):(refs/heads/)?agent/${_NAME})"
_GREP_PAT="'[A-Za-z0-9_.:/=,@%+^|(){}*?][A-Za-z0-9 _.:/=,@%+^|(){}*?-]*'"
_FILTER="((tail|head)(${_S}(-n${_S}[0-9]+|-[0-9]+))?|grep(${_S}-v)?${_S}${_GREP_PAT})"
PUSH_ALLOW="^${_W}*(cd${_S}${_PATH}${_O}&&${_O})?git(${_S}-C${_S}${_PATH})?${_S}push(${_S}(-q|--quiet|-u|--set-upstream))*${_S}origin${_S}${_TARGET}(${_S}2>&1)?(${_O}[|]${_O}${_FILTER})*[ ${TAB}"$'\r\n'"]*\$"

PUSH_FORMS='Con «push» en la orden solo se admite la forma literal completa:
  [cd <ruta> &&] git [-C <ruta>] push [-q|--quiet|-u|--set-upstream]... origin <destino> [2>&1] [| tail|head|grep -v '"'"'<patrón>'"'"']
  <destino>: agent/<nombre> | HEAD:agent/<nombre> | HEAD:refs/heads/agent/<nombre> | <sha>:agent/<nombre> | <sha>:refs/heads/agent/<nombre>
  <nombre> en [A-Za-z0-9._/-]+, sin «..» ni «+». Sin ;, &&, $, comillas, variables, eval, force, --delete, --mirror, --all ni --tags.'

push_in() { # texto: ¿contiene «push» sin distinguir mayúsculas?
  [[ "$1" == *[pP][uU][sS][hH]* ]]
}
NORM="${COMMAND//\\$'\n'/}"
NORM="${NORM//[\'\"\\]/}"

# Disparador sintáctico (PR #1775, P1 de Codex): el texto no tiene por qué contener «push» (`git p${x}ush`,
# `git "pu"sh`, `git $(echo push)`). Sin volver a analizar valores: en cualquier lugar donde `git` aparezca como
# palabra, el SUBCOMANDO (tras las opciones globales `-C <ruta>`, `-c k=v`, `--git-dir …`, `--opt`) tiene que ser una
# palabra literal [a-z0-9-]; si contiene `$`, comillas invertidas, comillas, barra invertida o `{`, o no es esa
# palabra, se bloquea. Se mira la orden cruda y la orden sin comillas ni barras (`gi""t p${x}ush`).
# Coste aceptado: `git $SUB` y parecidos quedan prohibidos para los agentes. Mismo criterio en el puerto TS.
git_sub_literal() { # texto: 0 si todo subcomando de git es literal
  local rest="$1" tok full after pre xargs=0
  local _GIT_WORD='(^|[^[:alnum:]_.-])git([[:space:]]|$)'
  # El valor de la opción admite `\.` como unidad (`-C a\ b`): un espacio escapado no termina el valor (r1 P1-2).
  local _OPT_ARG='^[[:space:]]*(-C|-c|--git-dir|--work-tree|--namespace|--super-prefix|--config-env)[[:space:]]+(\\.|"[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]"'"'"'\\])+'
  local _OPT='^[[:space:]]*-[^[:space:]]*'
  local _SUB='^[[:space:]]*([^[:space:];&|()<>]*)'
  local _TOK_OK=$'^[^]$`"\'\\\\{}*?[~]+[`"\'\\\\]*$'
  # `xargs` y GNU `parallel` toman el subcomando de un `git` final de la entrada estándar (r2 P2-3).
  local _XARGS='(^|[^[:alnum:]_.-])(xargs|parallel)([[:space:]]|$)'
  # Alias de git (`-c alias.x=…`, `GIT_CONFIG_KEY_n=alias.x`, `--config-env alias.x=…`, GIT_CONFIG_PARAMETERS): el
  # subcomando real queda dentro del valor del alias (r1 P2-1). El nombre de sección no distingue mayúsculas en git
  # (r2 P2-1: nocasematch acotado). El `-c` tiene que ser opción GLOBAL (solo opciones antes del subcomando), así
  # `git diff -c alias.ts` o `git grep -c alias.` no bloquean (r2 P2-4). La config leída de un fichero
  # (`-c include.path=`, GIT_CONFIG_GLOBAL/SYSTEM, `git config … alias.`) también puede definir un alias (r2 P2-2).
  local _GVAL='("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]]+)'
  local _GOPT='(-[Cc][[:space:]]+'"$_GVAL"'|--(git-dir|work-tree|namespace|super-prefix|config-env)[[:space:]]+'"$_GVAL"'|-[^[:space:]]+)'
  local _ALIAS='((^|[^[:alnum:]_.-])git([[:space:]]+'"$_GOPT"')*[[:space:]]+-c[[:space:]]*|--config-env[[:space:]=]+|GIT_CONFIG_KEY_[0-9]+=)["'"'"']?(alias|include|includeif)[.]'
  local _CFGFILE='GIT_CONFIG_(GLOBAL|SYSTEM)=|(^|[^[:alnum:]_.-])git([[:space:]]+-[^[:space:]]+)*[[:space:]]+config[[:space:]]([^'$'\n'']*[^[:alnum:]_])?alias[.]'
  local _nc=0 _bad=0
  shopt -q nocasematch && _nc=1
  shopt -s nocasematch
  if [[ "$rest" =~ $_ALIAS || "$rest" =~ $_CFGFILE ]]; then _bad=1; fi
  (( _nc )) || shopt -u nocasematch
  if (( _bad )) || [[ "$rest" == *GIT_CONFIG_PARAMETERS* ]]; then return 1; fi
  while [[ "$rest" =~ $_GIT_WORD ]]; do
    full="${BASH_REMATCH[0]}"
    pre="${rest%%"$full"*}"
    if [[ "$pre" =~ $_XARGS ]]; then xargs=1; fi
    rest="${rest#*"$full"}"
    while [[ "$rest" =~ $_OPT_ARG ]] || [[ "$rest" =~ $_OPT ]]; do
      rest="${rest#"${BASH_REMATCH[0]}"}"
    done
    if [[ "$rest" =~ $_SUB ]]; then
      tok="${BASH_REMATCH[1]}"
      full="${BASH_REMATCH[0]}"
      after="${rest#"$full"}"
      # Redirección delante del subcomando (`git >/dev/null p${x}ush`, `2>f`, `&>f`, `<&-`): oculta el subcomando real.
      # `git` suelto al final tras `xargs` toma el subcomando de la entrada estándar (r1 P1-1).
      if [[ "$tok" =~ ^[0-9]*$ && "$after" =~ ^[\<\>] ]]; then return 1; fi
      if [[ -z "$tok" && "$after" =~ ^\&\> ]]; then return 1; fi
      if [[ -z "$tok" && "$xargs" == 1 && "$after" =~ ^[[:space:]]*($|[\;\&\|\)]) ]]; then return 1; fi
      # Comillas o comilla invertida solo detrás de la palabra (prosa: «`git log`», «"git add"»); en medio, delante o
      # sin palabra (`"pu"sh`, `pu"sh`, `` `echo push` ``, `""`) se bloquea.
      # Caracteres que construyen o expanden una palabra: $ ` " ' \ { } * ? [ ] ~ (el glob `pus?` casa con un fichero
      # llamado push). Los demás símbolos (`!`, `/`, `=`…) no pueden formar un subcomando y no se miran.
      [[ -z "$tok" || "$tok" =~ $_TOK_OK ]] || return 1
    fi
  done
  return 0
}
if ! git_sub_literal "$COMMAND" || ! git_sub_literal "$NORM"; then
  echo "BLOQUEADO: el subcomando de git tiene que ser literal (sin \$, comillas, barras invertidas, llaves ni comodines; PR #1775). No se admite 'git \$SUB', 'git p\${x}ush', 'git \"pu\"sh' ni 'git \$(…)': escribe el subcomando tal cual." >&2
  exit 2
fi

if push_in "$COMMAND" || push_in "$NORM"; then
  if [[ "$COMMAND" =~ $PUSH_ALLOW ]]; then
    # «..» en el destino abriría otra rama (agent/../main): la lista lo excluye aparte (ERE no tiene lookahead).
    if [[ "$COMMAND" =~ origin${_S}([^ ${TAB}]+) && "${BASH_REMATCH[1]}" != *..* ]]; then
      exit 0
    fi
  fi
  # La primera línea es el motivo que los adaptadores (Codex: exit 2 + motivo en stderr) conservan: nombra el force
  # push; el detalle de las formas válidas va en las líneas siguientes.
  echo "BLOQUEADO: push fuera de la lista de permitidos (PR #1775); force push, --delete, --mirror, --all, --tags y refspecs con + siempre se bloquean." >&2
  echo "$PUSH_FORMS" >&2
  exit 2
fi

# Continuaciones: una barra invertida impar al final de línea une la siguiente (`git reset \⏎--hard`). grep evalúa línea a línea, así que se evalúan las líneas tal cual y, además, la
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
  # `git -C dir reset --hard` dentro de un echo con tubería se ejecuta; la subórden no va pegada
  # a `git`, así que se admiten las opciones globales (-C/-c/--git-dir/--work-tree con valor, --no-pager…).
  G='git(([[:space:]]+(-C|-c|--git-dir|--work-tree)[[:space:]]+("[^"]*"|'"'"'[^'"'"']*'"'"'|[^-[:space:]][^[:space:]]*))|([[:space:]]+--?[A-Za-z][A-Za-z-]*(=[^[:space:]]+)?))*[[:space:]]+'
  for FLOOR in \
    "${G}reset[[:space:]]+--hard" \
    "${G}checkout[[:space:]]+--force" \
    "${G}rebase[[:space:]]+origin/(main|master)"; do
    if printf '%s\n' "$ECHO_TEXT" | grep -iE "$FLOOR" > /dev/null; then
      echo "BLOQUEADO: un echo/printf menciona una operación git destructiva y la orden tiene redirección, tubería o sustitución por la que puede ejecutarse. Quita la redirección o la mención." >&2
      exit 2
    fi
  done
fi

exit 0
