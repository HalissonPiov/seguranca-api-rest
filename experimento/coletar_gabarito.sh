#!/usr/bin/env bash
# Gabarito (T21): fotografa o ESTADO REAL do host Docker, pelo lado de dentro. Nunca é
# passado ao verificador; serve só para conferir as conclusões dele (PLANEJAMENTO §6.4).
#
# Uso: sudo experimento/coletar_gabarito.sh <diretorio> [--ambiente]
#   <diretorio>  recebe docker inspect, portas, ss, regras e contadores do iptables
#   --ambiente   coleta também os dados estáticos do host (uma vez por matriz):
#                versões, backend de firewall do Docker, UFW, br_netfilter
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
D="${1:?diretório de saída}"; mkdir -p "$D"
PROJETO=ecommerce-lab

# ---------------------------------------------------------------- estado do laboratório
date -u +%Y-%m-%dT%H:%M:%SZ > "$D/coletado_em.txt"
cp "$RAIZ/lab/.config_atual" "$D/config_atual.txt" 2>/dev/null || echo "desconhecida" > "$D/config_atual.txt"

ids=$(docker ps -aq --filter "label=com.docker.compose.project=$PROJETO")
# shellcheck disable=SC2086
[[ -n $ids ]] && docker inspect $ids > "$D/docker_inspect.json" || echo "[]" > "$D/docker_inspect.json"
for id in $ids; do
  nome=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$id")
  echo "## $nome"; docker port "$id" 2>/dev/null
done > "$D/docker_port.txt"

if [[ -s $RAIZ/lab/.config_atual ]]; then
  read -ra arqs < <(sed -n 2p "$RAIZ/lab/.config_atual")
  (cd "$RAIZ/lab" && docker compose "${arqs[@]}" config) > "$D/compose_config.yaml" 2>&1
fi

ss -tlnp > "$D/ss_tlnp.txt" 2>&1

# ---------------------------------------------------------------- firewall (com contadores)
# -S -v imprime cada regra com "-c <pacotes> <bytes>": formato estável para o comparador.
for chain in INPUT DOCKER-USER FORWARD; do
  iptables -S "$chain" -v > "$D/iptables_${chain}.txt" 2>&1
done
iptables -L DOCKER-USER -v -n -x --line-numbers > "$D/iptables_DOCKER-USER_tabela.txt" 2>&1
iptables -L INPUT -v -n -x --line-numbers > "$D/iptables_INPUT_tabela.txt" 2>&1
iptables -t nat -S DOCKER -v > "$D/iptables_nat_DOCKER.txt" 2>&1

# ---------------------------------------------------------------- ambiente (uma vez)
if [[ ${2:-} == --ambiente ]]; then
  {
    echo "## uname";            uname -a
    echo "## os-release";       grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
    echo "## docker version";   docker version --format 'cliente {{.Client.Version}} / servidor {{.Server.Version}}'
    echo "## docker compose";   docker compose version
    echo "## iptables";         iptables --version
    echo "## nmap";             nmap --version | head -1
    echo "## curl";             curl --version | head -1
    echo "## tcpdump";          tcpdump --version 2>&1 | head -1
    echo "## python";           python3 --version
  } > "$D/versoes.txt" 2>&1
  docker info > "$D/docker_info.txt" 2>&1
  grep -iE 'firewall|iptables|backend' "$D/docker_info.txt" > "$D/docker_firewall_backend.txt" || true
  { ufw status verbose 2>&1 || echo "ufw ausente"; } > "$D/ufw_status.txt"
  { lsmod | grep br_netfilter || echo "br_netfilter NÃO carregado"; } > "$D/br_netfilter.txt"
  { sysctl net.bridge.bridge-nf-call-iptables 2>&1 || true; } >> "$D/br_netfilter.txt"
fi
exit 0
