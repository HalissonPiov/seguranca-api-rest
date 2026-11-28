#!/usr/bin/env bash
# M2 — bloqueio na chain DOCKER-USER (local suportado pelo Docker para regras do usuário).
# Casa a porta ORIGINAL de destino pelo conntrack (antes do DNAT), só para tráfego que não
# vem da bridge interna br-edge: o cliente externo é bloqueado e Nginx -> api:8090 continua.
# Uso: sudo lab/firewall/m2.sh DROP|REJECT
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
alvo_valido "${1:-}"
iptables -nL DOCKER-USER >/dev/null 2>&1 || { echo "Chain DOCKER-USER ausente (Docker rodando?)" >&2; exit 1; }
# shellcheck disable=SC2046
iptables -I DOCKER-USER ! -i "$BRIDGE_EDGE" -p tcp -m conntrack --ctorigdstport "$PORTA_API" --ctdir ORIGINAL \
  -m comment --comment "$TAG:M2-$1" $(args_alvo "$1")
iptables -L DOCKER-USER -v -n -x --line-numbers
