#!/usr/bin/env bash
# Roda o verificador DENTRO do host cliente (netns), só com o que um cliente externo saberia.
# Uso: sudo lab/verificar.sh <diretorio_saida> [rotulo]      (ou: make verificar)
set -euo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RAIZ/lab/cliente/netns.env"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 3; }
ip netns list | grep -qw "^$NS_NOME" || { echo "Host cliente ausente: make cliente-up" >&2; exit 3; }
SAIDA="${1:?diretório de saída}"; ROTULO="${2:-}"
ARGS=(--alvo "$IP_HOST" --nome ecommerce.lab --ca "$RAIZ/lab/certs/ca.crt"
      --origem-esperada "$IP_NS" --saida "$SAIDA")
[[ -n $ROTULO ]] && ARGS+=(--rotulo "$ROTULO")
exec ip netns exec "$NS_NOME" python3 -I "$RAIZ/verificador/verificador.py" "${ARGS[@]}"
