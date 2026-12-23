#!/bin/bash
# digest-to-memory.sh — Bridge: digest agents -> memory-store + graph
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STORE="$SCRIPT_DIR/memory-store.sh"

TYPE="" TITLE="" PROJECT="" WHAT="" WHY="" WHERE="" LEARNED=""
CONCEPTS="" EXPIRES="" SOURCE_FILE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --type) TYPE="$2"; shift 2 ;;
        --title) TITLE="$2"; shift 2 ;;
        --project) PROJECT="$2"; shift 2 ;;
        --what) WHAT="$2"; shift 2 ;;
        --why) WHY="$2"; shift 2 ;;
        --where) WHERE="$2"; shift 2 ;;
        --learned) LEARNED="$2"; shift 2 ;;
        --concepts) CONCEPTS="$2"; shift 2 ;;
        --expires) EXPIRES="$2"; shift 2 ;;
        --source) SOURCE_FILE="$2"; shift 2 ;;
        *) shift ;;
    esac
done

[[ -z "$TYPE" || -z "$TITLE" ]] && { echo "Error: --type and --title required"; exit 1; }

MEMORY_TYPE="$TYPE"
case "$TYPE" in
    meeting|daily|standup|retro|review|planning)
        MEMORY_TYPE="discovery"
        [[ -z "$CONCEPTS" ]] && CONCEPTS="meeting,$TYPE"
        [[ -z "$EXPIRES" ]] && EXPIRES="90"
        ;;
    document|pdf|docx|xlsx|pptx)
        MEMORY_TYPE="discovery"
        [[ -z "$CONCEPTS" ]] && CONCEPTS="document,$TYPE"
        ;;
    visual|image|whiteboard)
        MEMORY_TYPE="discovery"
        [[ -z "$CONCEPTS" ]] && CONCEPTS="visual,$TYPE"
        ;;
esac

# SE-352: lo digerido es contenido de terceros -> untrusted siempre, sin opción para subirlo.
# Queda fuera de `search --min-origin agent|owner`, no se fija tras compactar (con proyecto
# aún puede salir como reciente) y `consolidate` lo pasa a cuarentena.
# El upsert va por topic_key sin mirar el origen: con prefijo propio, un título ajeno
# no sustituye una entrada propia del mismo tipo.
# Título en una línea y clave en locale C (ASCII): así su longitud es predecible.
TITLE_LINE=$(printf '%s' "$TITLE" | LC_ALL=C tr '\000-\037\177' ' ')
TOPIC=$(LC_ALL=C bash "$STORE" suggest-topic "digest/$MEMORY_TYPE" "$TITLE_LINE")

# El índice de arranque corta la línea a 150: se recorta el título para que la clave
# y la marca de origen queden enteras. Se cuentan bytes (vale en cualquier locale) e
# iconv descarta el carácter que quede partido.
FIXED="- $MEMORY_TYPE:  [$TOPIC] · src:untrusted"
ROOM=$((150 - $(printf '%s' "$FIXED" | wc -c)))
SHORT_TITLE=$(printf '%s' "$TITLE_LINE" | head -c "$((ROOM > 1 ? ROOM : 1))" | iconv -c -f UTF-8 -t UTF-8)

CMD=(bash "$STORE" save --type "$MEMORY_TYPE" --title "$SHORT_TITLE" --origin untrusted --topic "$TOPIC")
[[ -n "$PROJECT" ]] && CMD+=(--project "$PROJECT")
[[ -n "$WHAT" ]] && CMD+=(--what "$WHAT")
[[ -n "$WHY" ]] && CMD+=(--why "$WHY")
[[ -n "$WHERE" ]] && CMD+=(--where "$WHERE")
[[ -n "$LEARNED" ]] && CMD+=(--learned "$LEARNED")
[[ -n "$CONCEPTS" ]] && CMD+=(--concepts "$CONCEPTS")
[[ -n "$EXPIRES" ]] && CMD+=(--expires "$EXPIRES")

# SE-072: Verified Memory axiom — provenance from the digest source.
if [[ -n "$SOURCE_FILE" ]]; then
    CMD+=(--source "file:${SOURCE_FILE}:1")
else
    CMD+=(--source "tool:digest-to-memory")
fi

if [[ -z "$WHAT" && -z "$WHY" && -z "$WHERE" && -z "$LEARNED" ]]; then
    if [[ -n "$SOURCE_FILE" ]]; then
        CMD+=(--content "Digested from: $SOURCE_FILE")
    else
        CMD+=(--content "Digest: $TITLE")
    fi
fi

"${CMD[@]}"
