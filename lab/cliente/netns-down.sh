#!/usr/bin/env bash
# Remove o host cliente. Idempotente.
# Uso: sudo lab/cliente/netns-down.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/netns.env"

[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }

# Apagar um lado do veth remove o par inteiro.
ip link del "$VETH_HOST" 2>/dev/null || true
ip netns del "$NS_NOME" 2>/dev/null || true
echo "[netns] '$NS_NOME' removido."
