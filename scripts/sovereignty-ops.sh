#!/usr/bin/env bash
# sovereignty-ops.sh — Download operations for sovereignty-pack.sh
# Sourced by sovereignty-pack.sh. Not run directly.
# Fail-closed: errexit/pipefail of the caller are NOT disabled. Every function
# returns non-zero when a component cannot be produced, and verify_pack
# checks the required components before the pack is declared complete.

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/path-contain.sh"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'; BOLD='\033[1m'

PYTHON_VER="3.12.13"; PYTHON_BUILD="20260320"
PYTHON_REPO="astral-sh"  # was indygreg, now astral-sh
NODE_VER="22.22.1"

show_help() {
  echo -e "${BOLD}Savia Sovereignty Pack${NC} — Build offline USB installer"
  echo "Usage: sovereignty-pack.sh [--tier 1|2|3] [--dest PATH] [--arch amd64|arm64] [--dry-run]"
  echo "  Tier 1 (~4GB): voice + LLM 3b | Tier 2 (~9GB): + Claude Code / OpenCode + LLM 7b"
  echo "  Tier 3 (~20GB): + LLM 14b + Whisper medium"
}

cached_download() {
  local url="$1" dest="$2" name="$3"
  if [[ -f "$dest" ]]; then echo -e "  ${GREEN}✓${NC} $name (cached)"; return 0; fi
  if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would download: $name"; return 0; fi
  echo -e "  ${YELLOW}→${NC} Downloading $name..."
  mkdir -p "$(dirname "$dest")"
  if ! curl -fSL "$url" -o "$dest.tmp" || [[ ! -s "$dest.tmp" ]]; then
    rm -f "$dest.tmp"
    echo -e "  ${RED}✗${NC} $name: download failed" >&2; return 1
  fi
  mv "$dest.tmp" "$dest" || { rm -f "$dest.tmp"; return 1; }
  echo -e "  ${GREEN}✓${NC} $name"
}

download_hf_model() {
  local repo="$1" dest="$2" name="$3"
  if [[ -d "$dest" ]] && [[ $(find "$dest" -maxdepth 1 -type f 2>/dev/null | wc -l) -ge 1 ]]; then
    echo -e "  ${GREEN}✓${NC} $name (cached)"; return 0; fi
  if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would download: $name"; return 0; fi
  mkdir -p "$dest"
  echo -e "  ${YELLOW}→${NC} Downloading $name..."
  local ok=true
  if command -v huggingface-cli &>/dev/null; then
    huggingface-cli download "$repo" --local-dir "$dest" 2>&1 | tail -2 || ok=false
  elif [[ "${4:-}" == "cli-only" ]]; then
    # repos whose weights are not model.bin (e.g. Kokoro: kokoro-v1_0.pth) have no curl fallback
    echo -e "  ${RED}✗${NC} $name: requires huggingface-cli (pip install huggingface_hub[cli])" >&2
    ok=false
  else
    local f
    for f in model.bin config.json vocabulary.json tokenizer.json; do
      if curl -fsSL "https://huggingface.co/$repo/resolve/main/$f" -o "$dest/$f.tmp" 2>/dev/null \
         && [[ -s "$dest/$f.tmp" ]]; then
        mv "$dest/$f.tmp" "$dest/$f"
      else
        rm -f "$dest/$f.tmp"
        # model.bin and config.json are mandatory; the rest depends on the repo
        case "$f" in model.bin|config.json) ok=false ;; esac
      fi
    done
  fi
  if ! $ok || [[ ! -s "$dest/config.json" ]]; then
    safe_rm_rf "$CACHE_DIR" "$dest" || true   # no partial dir that would pass as "cached"
    echo -e "  ${RED}✗${NC} $name: download failed" >&2; return 1
  fi
  echo -e "  ${GREEN}✓${NC} $name"
}

download_python() {
  local py_arch="x86_64"; [[ "$ARCH" == "arm64" ]] && py_arch="aarch64"
  local f="cpython-${PYTHON_VER}+${PYTHON_BUILD}-${py_arch}-unknown-linux-gnu-install_only_stripped.tar.gz"
  cached_download \
    "https://github.com/${PYTHON_REPO}/python-build-standalone/releases/download/${PYTHON_BUILD}/${f}" \
    "$CACHE_DIR/python/$f" "Python $PYTHON_VER standalone (stripped, 32MB)"
}

download_wheels() {
  local plat="manylinux2014_x86_64"; [[ "$ARCH" == "arm64" ]] && plat="manylinux2014_aarch64"
  if [[ -f "$CACHE_DIR/wheels/.complete" ]]; then echo -e "  ${GREEN}✓${NC} Pip wheels (cached)"; return 0; fi
  if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would download: pip wheels"; return 0; fi
  echo -e "  ${YELLOW}→${NC} Downloading pip wheels..."
  # Constraints file to force CPU-only torch everywhere
  local constraints="$CACHE_DIR/wheels/_constraints.txt"
  cat > "$constraints" << 'CONS'
--extra-index-url https://download.pytorch.org/whl/cpu
torch
torchaudio
CONS
  # CPU-only torch first (avoids ~4GB CUDA wheels)
  pip download --dest "$CACHE_DIR/wheels" --no-cache-dir \
    --index-url https://download.pytorch.org/whl/cpu \
    torch torchaudio 2>&1 | tail -3 || return 1
  # All other packages — use constraints to prevent CUDA torch re-download
  pip download --dest "$CACHE_DIR/wheels" --no-cache-dir \
    --no-deps \
    numpy pyyaml websockets sounddevice 2>&1 | tail -2 || return 1
  # faster-whisper + deps (excluding torch, already downloaded)
  pip download --dest "$CACHE_DIR/wheels" --no-cache-dir \
    faster-whisper silero-vad 2>&1 | tail -3 || return 1
  # Kokoro TTS
  pip download --dest "$CACHE_DIR/wheels" --no-cache-dir \
    kokoro 2>&1 | tail -2 || return 1
  # Remove any CUDA/nvidia wheels that leaked through transitive deps
  find "$CACHE_DIR/wheels" -name "nvidia_*" -delete 2>/dev/null || true
  find "$CACHE_DIR/wheels" -name "cuda_*" -delete 2>/dev/null || true
  find "$CACHE_DIR/wheels" -name "triton-*" -delete 2>/dev/null || true
  rm -f "$constraints"
  touch "$CACHE_DIR/wheels/.complete"
  echo -e "  ${GREEN}✓${NC} Pip wheels"
}

download_whisper_models() {
  download_hf_model "Systran/faster-whisper-tiny" "$CACHE_DIR/models/whisper-tiny" "Whisper tiny (75MB)"
  download_hf_model "Systran/faster-whisper-base" "$CACHE_DIR/models/whisper-base" "Whisper base (142MB)"
  if [[ $TIER -ge 2 ]]; then
    download_hf_model "Systran/faster-whisper-small" "$CACHE_DIR/models/whisper-small" "Whisper small (464MB)"
  fi
  if [[ $TIER -ge 3 ]]; then
    download_hf_model "Systran/faster-whisper-medium" "$CACHE_DIR/models/whisper-medium" "Whisper medium (1.5GB)"
  fi
  return 0
}

download_kokoro() {
  download_hf_model "hexgrad/Kokoro-82M" "$CACHE_DIR/models/kokoro-82m" "Kokoro TTS 82M (313MB)" cli-only
}

download_ollama_binary() {
  local ol_arch="$ARCH"
  local dest="$CACHE_DIR/ollama/ollama-linux-${ol_arch}"
  if [[ -f "$dest" ]]; then echo -e "  ${GREEN}✓${NC} Ollama binary (cached)"; return 0; fi
  if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would download: Ollama binary"; return 0; fi
  echo -e "  ${YELLOW}→${NC} Downloading Ollama..."
  local tmp="$CACHE_DIR/ollama/ollama.tar.zst"
  local ex="$CACHE_DIR/ollama/_ex"; mkdir -p "$ex"
  local found=""
  if curl -fSL "https://ollama.com/download/ollama-linux-${ol_arch}.tar.zst" -o "$tmp" \
     && tar --zstd -xf "$tmp" -C "$ex" 2>/dev/null; then
    found=$(find "$ex" -name "ollama" -type f | head -1)
  fi
  if [[ -z "$found" ]] || ! cp "$found" "$dest" || ! chmod +x "$dest"; then
    rm -rf "$ex" "$tmp"; rm -f "$dest"
    echo -e "  ${RED}✗${NC} Ollama binary: download failed" >&2; return 1
  fi
  rm -rf "$ex" "$tmp"
  echo -e "  ${GREEN}✓${NC} Ollama binary"
}

download_ollama_models() {
  local src="$HOME/.ollama/models" dst="$CACHE_DIR/ollama/models"
  _copy_ollama() {
    local model="$1" name="$2"
    local mpath="$src/manifests/registry.ollama.ai/library/$model"
    if [[ -f "$dst/manifests/registry.ollama.ai/library/$model" ]]; then
      echo -e "  ${GREEN}✓${NC} Ollama $name (cached)"; return 0; fi
    if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would copy: Ollama $name"; return 0; fi
    if [[ ! -d "$mpath" && ! -f "$mpath" ]]; then
      echo -e "  ${YELLOW}⚠${NC} Ollama $name not local. Run: ollama pull $name" >&2; return 1; fi
    echo -e "  ${YELLOW}→${NC} Copying Ollama $name..."
    mkdir -p "$dst/manifests/registry.ollama.ai/library" "$dst/blobs"
    cp -r "$mpath" "$dst/manifests/registry.ollama.ai/library/"
    find "$mpath" -type f -exec grep -ohE 'sha256:[a-f0-9]+' {} \; 2>/dev/null | sort -u | while read -r dig; do
      local blob="$src/blobs/${dig//:/-}"
      [[ -f "$blob" ]] && cp -n "$blob" "$dst/blobs/" 2>/dev/null || true
    done
    echo -e "  ${GREEN}✓${NC} Ollama $name"
  }
  # A missing model is reported here and rejected by verify_pack; do not abort
  # before the other models are tried so the operator sees the full list.
  _copy_ollama "qwen2.5/3b" "qwen2.5:3b" || true
  if [[ $TIER -ge 2 ]]; then _copy_ollama "qwen2.5/7b" "qwen2.5:7b" || true; fi
  if [[ $TIER -ge 3 ]]; then _copy_ollama "qwen2.5/14b" "qwen2.5:14b" || true; fi
  return 0
}

download_static_bins() {
  local ff="$CACHE_DIR/bin/ffmpeg"
  if [[ ! -f "$ff" ]] && ! $DRY_RUN; then
    echo -e "  ${YELLOW}→${NC} Downloading ffmpeg static..."
    local tmp="$CACHE_DIR/bin/ffmpeg.tar.xz"
    if ! curl -fSL "https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-${ARCH}-static.tar.xz" -o "$tmp" 2>/dev/null \
       || ! tar xf "$tmp" -C "$CACHE_DIR/bin/" --wildcards "*/ffmpeg" --strip-components=1 2>/dev/null \
       || [[ ! -s "$ff" ]]; then
      rm -f "$tmp" "$ff"
      echo -e "  ${RED}✗${NC} ffmpeg: download failed" >&2; return 1
    fi
    rm -f "$tmp"; chmod +x "$ff"; echo -e "  ${GREEN}✓${NC} ffmpeg"
  elif [[ -f "$ff" ]]; then echo -e "  ${GREEN}✓${NC} ffmpeg (cached)"
  else echo -e "  ${YELLOW}→${NC} Would download: ffmpeg static"; fi

  local jq_arch="linux64"; [[ "$ARCH" == "arm64" ]] && jq_arch="linux-arm64"
  cached_download "https://github.com/jqlang/jq/releases/latest/download/jq-${jq_arch}" \
    "$CACHE_DIR/bin/jq" "jq static"
  if ! $DRY_RUN; then chmod +x "$CACHE_DIR/bin/jq" || return 1; fi
  return 0
}

download_node() {
  local na="x64"; [[ "$ARCH" == "arm64" ]] && na="arm64"
  cached_download "https://nodejs.org/dist/v${NODE_VER}/node-v${NODE_VER}-linux-${na}.tar.xz" \
    "$CACHE_DIR/node/node-v${NODE_VER}-linux-${na}.tar.xz" "Node.js $NODE_VER"
}

download_workspace() {
  local ws="$CACHE_DIR/workspace"
  if [[ -d "$ws/.git" ]]; then
    # A cache built by an older version may hold ignored files (.env, output/,
    # .savia/, vaults/...). Anything ignored in the cache invalidates it.
    if git -C "$ws" status --porcelain --ignored 2>/dev/null | grep -q '^!!'; then
      echo -e "  ${RED}✗${NC} Workspace cache contains ignored files; remove $ws and retry" >&2
      return 1
    fi
    echo -e "  ${GREEN}✓${NC} Workspace (cached)"; return 0
  fi
  if $DRY_RUN; then echo -e "  ${YELLOW}→${NC} Would clone: pm-workspace"; return 0; fi
  echo -e "  ${YELLOW}→${NC} Cloning workspace..."
  # Only committed content is packaged: no cp -r fallback of the checkout.
  safe_rm_rf "$CACHE_DIR" "$ws" || return 1
  if ! git clone --quiet --depth 1 "file://$ROOT_DIR" "$ws" 2>/dev/null; then
    safe_rm_rf "$CACHE_DIR" "$ws" || true
    echo -e "  ${RED}✗${NC} Workspace: git clone failed (no checkout copy is made)" >&2
    return 1
  fi
  echo -e "  ${GREEN}✓${NC} Workspace"
}

generate_manifest() {
  cat > "$CACHE_DIR/manifest.json" << EOF
{"tier":$TIER,"arch":"$ARCH","created":"$(date -Iseconds)","python":"$PYTHON_VER","node":"$NODE_VER"}
EOF
  echo -e "  ${GREEN}✓${NC} Manifest"
}

# Required components. Missing or empty => the pack is not complete.
verify_pack() {
  local missing=() py_arch="x86_64" na="x64" c="$CACHE_DIR" m
  if [[ "$ARCH" == "arm64" ]]; then py_arch="aarch64"; na="arm64"; fi
  _need_file() { [[ -s "$1" ]] || missing+=("$2"); }
  _need_file "$c/python/cpython-${PYTHON_VER}+${PYTHON_BUILD}-${py_arch}-unknown-linux-gnu-install_only_stripped.tar.gz" "python"
  [[ -f "$c/wheels/.complete" ]] || missing+=("wheels")
  compgen -G "$c/wheels/*.whl" >/dev/null || missing+=("wheels(*.whl)")
  for m in whisper-tiny whisper-base kokoro-82m; do _need_file "$c/models/$m/config.json" "models/$m"; done
  if [[ $TIER -ge 2 ]]; then _need_file "$c/models/whisper-small/config.json" "models/whisper-small"; fi
  if [[ $TIER -ge 3 ]]; then _need_file "$c/models/whisper-medium/config.json" "models/whisper-medium"; fi
  _need_file "$c/ollama/ollama-linux-${ARCH}" "ollama binary"
  local lib="$c/ollama/models/manifests/registry.ollama.ai/library/qwen2.5"
  _need_file "$lib/3b" "ollama qwen2.5:3b"
  if [[ $TIER -ge 2 ]]; then _need_file "$lib/7b" "ollama qwen2.5:7b"; fi
  if [[ $TIER -ge 3 ]]; then _need_file "$lib/14b" "ollama qwen2.5:14b"; fi
  _need_file "$c/bin/ffmpeg" "ffmpeg"
  _need_file "$c/bin/jq" "jq"
  if [[ $TIER -ge 2 ]]; then _need_file "$c/node/node-v${NODE_VER}-linux-${na}.tar.xz" "node"; fi
  [[ -d "$c/workspace/.git" ]] || missing+=("workspace")
  _need_file "$c/manifest.json" "manifest.json"
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo -e "  ${RED}✗${NC} Pack incomplete, missing: ${missing[*]}" >&2
    return 1
  fi
  echo -e "  ${GREEN}✓${NC} All required components present"
  return 0
}

copy_to_usb() {
  # DEST must be an existing, non-symlink directory; SAVIA-USB inside it must
  # not be a symlink and nothing under it may be a symlink either, so neither
  # cp nor the installer redirection can be steered to another location.
  if [[ -z "${DEST:-}" || -L "$DEST" || ! -d "$DEST" ]]; then
    echo -e "  ${RED}✗${NC} Destination must be an existing directory (not a symlink): $DEST" >&2; return 1
  fi
  local real; real="$(cd "$DEST" && pwd -P)" || return 1
  local usb="$real/SAVIA-USB"
  if [[ -L "$usb" ]] || { [[ -e "$usb" ]] && [[ ! -d "$usb" ]]; }; then
    echo -e "  ${RED}✗${NC} $usb is a symlink or not a directory; refusing to write" >&2; return 1
  fi
  mkdir -p "$usb" || return 1
  if [[ "$(cd "$usb" && pwd -P)" != "$usb" ]]; then
    echo -e "  ${RED}✗${NC} $usb resolves outside $real; refusing to write" >&2; return 1
  fi
  # Symlinks already inside the USB (e.g. versioned workspace links copied by a
  # previous run) are fine only if they resolve inside $usb; anything pointing
  # outside, or dangling, could redirect the copy.
  local l tgt
  while IFS= read -r -d '' l; do
    tgt="$(realpath -m -- "$l")"
    if [[ "$tgt" != "$usb"/* ]]; then
      echo -e "  ${RED}✗${NC} $l points outside $usb; refusing to write through it" >&2; return 1
    fi
  done < <(find "$usb" -type l -print0)
  if [[ -L "$usb/install.sh" ]]; then
    echo -e "  ${RED}✗${NC} $usb/install.sh is a symlink; refusing to write" >&2; return 1
  fi
  cp -rP --remove-destination "$CACHE_DIR"/. "$usb/" || return 1
  rm -f "$usb/install.sh"
  cat > "$usb/install.sh" << 'INST'
#!/usr/bin/env bash
set -euo pipefail
echo "Savia Offline Installer — see SPEC-017 for full implementation"
echo "Phase 2 TODO: Python venv, model placement, Ollama import, config"
INST
  chmod +x "$usb/install.sh"
  echo -e "  ${GREEN}✓${NC} Copied to $usb"
}
