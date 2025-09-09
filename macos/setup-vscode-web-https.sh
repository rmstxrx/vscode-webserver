#!/usr/bin/env bash
set -euo pipefail

# Sets up local HTTPS for VS Code Web on macOS using Caddy + mkcert,
# and installs/starts code-server. Intended for a LAN-only, trusted setup.

# Usage:
#   vscode-web-https-setup/macos/setup-vscode-web-https.sh 10.42.69.152 3100 "StrongPasswordHere" "$PWD"

LAN_IP="${1:-10.42.69.152}"
PORT="${2:-3100}"
PASSWORD="${3:-ChangeMe!}"
PROJECT_DIR="${4:-$PWD}"

# Choose HTTPS listen port. If not root, default to 8443 (no privileges required).
HTTPS_PORT="${HTTPS_PORT:-}"
if [[ -z "$HTTPS_PORT" ]]; then
  if [[ $(id -u) -eq 0 ]]; then
    HTTPS_PORT=443
  else
    HTTPS_PORT=8443
    echo "Not running as root; using HTTPS port $HTTPS_PORT (override with HTTPS_PORT=443 and run with sudo)."
  fi
fi

echo "LAN_IP=$LAN_IP PORT=$PORT PROJECT_DIR=$PROJECT_DIR"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script is for macOS only." >&2
  exit 1
fi

# Ensure Homebrew
if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew not found. Installing Homebrew..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv)"
fi

BREW_PREFIX="$(brew --prefix)"

echo "Installing mkcert, caddy, code-server via Homebrew..."
brew install mkcert caddy code-server

echo "Initializing mkcert root CA (if not already)..."
mkcert -install

# Certs directory within Caddy's etc
CERT_DIR="$BREW_PREFIX/etc/caddy/certs"
mkdir -p "$CERT_DIR"

echo "Generating certificate for $LAN_IP..."
(
  cd "$CERT_DIR"
  if [[ ! -f "$LAN_IP.pem" || ! -f "$LAN_IP-key.pem" ]]; then
    mkcert "$LAN_IP"
  else
    echo "Certificate already exists: $CERT_DIR/$LAN_IP.pem"
  fi
)

# Configure code-server with password and bind address
mkdir -p "$HOME/.config/code-server"
cat > "$HOME/.config/code-server/config.yaml" <<YAML
bind-addr: 127.0.0.1:$PORT
auth: password
password: $PASSWORD
cert: false
YAML

# Create/overwrite Caddyfile
CADDYFILE="$BREW_PREFIX/etc/caddy/Caddyfile"
cat > "$CADDYFILE" <<CADDY
https://$LAN_IP:$HTTPS_PORT {
    tls "$CERT_DIR/$LAN_IP.pem" "$CERT_DIR/$LAN_IP-key.pem"
    encode gzip zstd
    reverse_proxy 127.0.0.1:$PORT
}

http://$LAN_IP:8080 {
    redir https://$LAN_IP:$HTTPS_PORT{uri}
}
CADDY

echo "Validating Caddyfile..."
caddy validate --config "$CADDYFILE"

echo "Starting code-server and caddy via brew services..."
brew services restart code-server
brew services restart caddy

echo
echo "Done. Next steps:"
echo "- If macOS firewall prompts, allow incoming connections for caddy."
echo "- On iPad, trust this Mac's mkcert root CA if you haven't already:"
echo "    $(mkcert -CAROOT)/rootCA.pem"
echo "- Visit https://$LAN_IP:${HTTPS_PORT} and Add to Home Screen."
