#!/usr/bin/env bash
set -euo pipefail

# Bootstrap verified Indieprise release binaries directly from Cloudflare R2
# (no private-repo GitHub PAT, no Ollama or Node/npm agent required).

BIN_DIR="${HOME}/.indieprise/bin"
LOG_DIR="/tmp/indieprise-bootstrap-logs"
mkdir -p "$BIN_DIR" "$LOG_DIR"

R2_URL="${INDIEPRISE_R2_URL:-https://pub-6960894e747c4eacaf9e78494e0c9286.r2.dev}"
PLATFORM="${INDIEPRISE_PLATFORM:-linux-amd64}"
MIG_VER="${MIGRATAUR_VERSION:-none}"
PREX_VER="${PREXPLAINER_VERSION:-none}"

download_r2_tool() {
  local tool="$1" ver="$2" check_bin="$3"
  if [ "$ver" = "none" ] || [ -z "$ver" ]; then
    return 0
  fi

  if [ -x "$BIN_DIR/$check_bin" ]; then
    echo "$tool $ver already cached at $BIN_DIR/$check_bin — skipping download"
    return 0
  fi

  local tarball="${tool}-${ver}-${PLATFORM}.tar.gz"
  local url="${R2_URL}/${tool}/${ver}/${tarball}"
  local sha_url="${url}.sha256"
  local tmp="/tmp/${tarball}"

  echo "Downloading ${tool} ${ver} (${PLATFORM}) from R2..."
  curl -fsSL "$url" -o "$tmp" 2>"$LOG_DIR/${tool}-download.stderr"

  local expected=""
  if expected=$(curl -fsSL "$sha_url" 2>/dev/null | awk '{print $1}'); then
    local actual
    actual=$(sha256sum "$tmp" | awk '{print $1}')
    if [ "$expected" != "$actual" ]; then
      echo "::error::SHA-256 mismatch for ${tarball} (expected ${expected}, got ${actual})"
      rm -f "$tmp"
      exit 1
    fi
    echo "  SHA-256 verified (${actual:0:12}...)"
  fi

  tar -xzf "$tmp" -C "$BIN_DIR"
  rm -f "$tmp"
  chmod +x "$BIN_DIR"/* 2>/dev/null || true
  echo "  Installed ${tool} ${ver} into ${BIN_DIR}"
}

echo "::group::Install Indieprise binaries from R2"
download_r2_tool "migrataur" "$MIG_VER" "migrataur"
download_r2_tool "prexplainer" "$PREX_VER" "prexplainer"
echo "$BIN_DIR" >> "$GITHUB_PATH"
echo "::endgroup::"

# ── Optional LLM provider auto-detection ─────────────────────────────────────
LLM_KEY="${INDIEPRISE_LLM_KEY:-}"
if [ -n "$LLM_KEY" ]; then
  echo "::group::Configure LLM provider"
  case "$LLM_KEY" in
    sk-ant-*|anthropic-*)
      echo "ANTHROPIC_API_KEY=$LLM_KEY" >> "$GITHUB_ENV"
      echo "Detected LLM provider: anthropic"
      ;;
    sk-or-*)
      echo "OPENROUTER_API_KEY=$LLM_KEY" >> "$GITHUB_ENV"
      echo "Detected LLM provider: openrouter"
      ;;
    sk-*)
      echo "OPENAI_API_KEY=$LLM_KEY" >> "$GITHUB_ENV"
      echo "Detected LLM provider: openai"
      ;;
    AIza*)
      echo "GEMINI_API_KEY=$LLM_KEY" >> "$GITHUB_ENV"
      echo "Detected LLM provider: google"
      ;;
    *)
      echo "ANTHROPIC_API_KEY=$LLM_KEY" >> "$GITHUB_ENV"
      echo "Detected LLM provider: anthropic (default)"
      ;;
  esac
  if [ -n "${INDIEPRISE_MODEL:-}" ]; then
    echo "MIGRATAUR_LLM_MODEL=${INDIEPRISE_MODEL}" >> "$GITHUB_ENV"
  fi
  echo "::endgroup::"
fi

# ── Verify installed binaries ────────────────────────────────────────────────
echo "::group::Bootstrap verification"
if [ -x "$BIN_DIR/migrataur" ]; then
  "$BIN_DIR/migrataur" --version 2>&1 || true
fi
if [ -x "$BIN_DIR/prexplainer" ]; then
  "$BIN_DIR/prexplainer" --version 2>&1 || true
fi
echo "::endgroup::"
