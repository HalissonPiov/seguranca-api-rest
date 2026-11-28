#!/usr/bin/env bash
# M0 — bloqueio na chain INPUT (mitigação INGÊNUA, esperada como INEFICAZ).
# A porta publicada pelo Docker sofre DNAT no PREROUTING e segue por FORWARD: o pacote
# nunca atravessa INPUT, então o contador desta regra permanece em 0.
# Uso: sudo lab/firewall/m0.sh DROP|REJECT
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
alvo_valido "${1:-}"
# shellcheck disable=SC2046
iptables -I INPUT -p tcp --dport "$PORTA_API" -m comment --comment "$TAG:M0-$1" $(args_alvo "$1")
iptables -L INPUT -v -n -x --line-numbers | grep -E "^num|$TAG"
