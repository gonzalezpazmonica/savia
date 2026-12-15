#!/usr/bin/env bash
# value-redact.sh — redacta valores con forma de credencial antes de escribirlos
# en trazas y registros. Se carga con `source`; define redact_values.
#
# Uso: VAL="$(redact_values "$VAL")"
redact_values() {
  printf '%s' "$1" | sed -E \
    -e 's/(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})/[REDACTED]/g' \
    -e 's/(AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|sk-[A-Za-z0-9_-]{20,})/[REDACTED]/g' \
    -e 's/([Bb]earer|[Bb]asic)[[:space:]]+[A-Za-z0-9._~+\/=-]{8,}/\1 [REDACTED]/g' \
    -e 's/(-----BEGIN [A-Z ]*KEY-----).*/\1 [REDACTED]/g' \
    -e 's/((password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*)[^[:space:]"&]+/\1[REDACTED]/gI'
}
