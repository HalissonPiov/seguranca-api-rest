#!/usr/bin/env bash
# Cria o host cliente: namespace de rede ligado ao host por um par veth (somente IPv4).
# Uso: sudo lab/cliente/netns-up.sh
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/netns.env"

[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }

if ip netns list | grep -qw "^$NS_NOME"; then
  echo "[netns] '$NS_NOME' já existe; nada a fazer."
  exit 0
fi

# Se algo falhar no meio, desfaz o que foi criado.
trap 'echo "[netns] falha; desfazendo" >&2; "$DIR/netns-down.sh" >/dev/null 2>&1 || true' ERR

ip netns add "$NS_NOME"
ip link add "$VETH_HOST" type veth peer name "$VETH_NS"
ip link set "$VETH_NS" netns "$NS_NOME"

# Lado do host
sysctl -qw "net.ipv6.conf.$VETH_HOST.disable_ipv6=1"
ip addr add "$IP_HOST/$PREFIXO" dev "$VETH_HOST"
ip link set "$VETH_HOST" up

# Lado do cliente (IPv6 desligado: escopo do estudo é TCP/IPv4)
ip netns exec "$NS_NOME" sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip netns exec "$NS_NOME" sysctl -qw net.ipv6.conf.default.disable_ipv6=1
ip netns exec "$NS_NOME" ip link set lo up
ip netns exec "$NS_NOME" ip addr add "$IP_NS/$PREFIXO" dev "$VETH_NS"
ip netns exec "$NS_NOME" ip link set "$VETH_NS" up

trap - ERR

# Conectividade básica (ICMP pode ser bloqueado pelo UFW; não é fatal)
if ip netns exec "$NS_NOME" ping -c1 -W2 "$IP_HOST" >/dev/null 2>&1; then
  echo "[netns] '$NS_NOME' pronto: $IP_NS -> $IP_HOST (ping ok)"
else
  echo "[netns] '$NS_NOME' pronto: $IP_NS -> $IP_HOST (ping sem resposta; verificar UFW)"
fi
