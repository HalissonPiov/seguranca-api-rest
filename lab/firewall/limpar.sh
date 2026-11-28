#!/usr/bin/env bash
# Remove TODAS as regras do laboratório (comentário lab-csi308:*) de INPUT e DOCKER-USER.
# Idempotente: sem regras, não faz nada e sai com 0.
# Uso: sudo lab/firewall/limpar.sh
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
removidas=0
for chain in INPUT DOCKER-USER; do
  iptables -nL "$chain" >/dev/null 2>&1 || continue
  # iptables -S imprime cada regra como "-A CHAIN ..."; trocando -A por -D obtém-se a remoção exata
  while read -r regra; do
    eval "iptables -D ${regra#-A }"
    removidas=$((removidas + 1))
  done < <(iptables -S "$chain" | grep -F -- "--comment \"$TAG:" || true)
done
echo "Regras do laboratório removidas: $removidas"
