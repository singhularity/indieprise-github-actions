#!/usr/bin/env bash
set -euo pipefail

echo "::group::Configure Indieprise credentials"

# Resolve API key from action input, standard env var, or legacy INDIEPRISE_CONFIG_KEY.
API_KEY="${INDIEPRISE_API_KEY_INPUT:-${INDIEPRISE_API_KEY:-${INDIEPRISE_CONFIG_KEY:-}}}"

if [ -n "$API_KEY" ]; then
  echo "::add-mask::${API_KEY}"
  echo "INDIEPRISE_API_KEY=${API_KEY}" >> "$GITHUB_ENV"
  echo "MIGRATAUR_INTERNAL_TOKEN=${API_KEY}" >> "$GITHUB_ENV"
  echo "Indieprise API key configured."
elif [ "${INDIEPRISE_MODE:-scan}" = "cve" ]; then
  echo "Running in zero-auth CVE mode (no INDIEPRISE_API_KEY required)."
else
  echo "::warning::No INDIEPRISE_API_KEY set. Get a key at https://indieprise.com/settings/api-keys and pass it via 'api-key' input or INDIEPRISE_API_KEY secret."
fi

if [ -n "${INDIEPRISE_RUNTIME_ORIGIN:-}" ]; then
  echo "MIGRATAUR_SERVER_URL=${INDIEPRISE_RUNTIME_ORIGIN}" >> "$GITHUB_ENV"
  echo "Custom runtime origin configured."
fi

echo "::endgroup::"

# ── Optional SSH key for private repo/dependency access ──────────────────────
if [ -n "${INDIEPRISE_SSH_KEY:-}" ]; then
  echo "::group::Configure SSH access"
  mkdir -p "${HOME}/.ssh"
  chmod 700 "${HOME}/.ssh"

  printf '%s\n' "$INDIEPRISE_SSH_KEY" > "${HOME}/.ssh/id_indieprise"
  chmod 600 "${HOME}/.ssh/id_indieprise"

  if ssh-add -l &>/dev/null 2>&1; then
    ssh-add "${HOME}/.ssh/id_indieprise" || true
  fi

  cat >> "${HOME}/.ssh/config" <<'EOF'

Host *
  IdentityFile ~/.ssh/id_indieprise
  StrictHostKeyChecking accept-new
EOF

  echo "SSH key configured."
  echo "::endgroup::"
fi
