#!/usr/bin/env bash
# Mostra as regras do laboratório com contadores (pacotes/bytes). Não altera nada.
# Uso: sudo lab/firewall/estado.sh
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
for chain in INPUT DOCKER-USER; do
  echo "-- $chain"
  iptables -L "$chain" -v -n -x --line-numbers | grep -E "^num|$TAG" || true
done
