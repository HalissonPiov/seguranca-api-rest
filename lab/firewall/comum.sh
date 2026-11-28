# Definições comuns às mitigações de firewall (carregado com "source").
# Toda regra do laboratório leva o comentário "lab-csi308:<id>", o que permite ao
# limpar.sh removê-las sem tocar em regras do Docker, do UFW ou do usuário.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
PORTA_API=8090
BRIDGE_EDGE=br-edge          # bridge da rede "edge" do compose (Nginx, API, sonda)
TAG=lab-csi308

alvo_valido() {
  case "${1:-}" in DROP|REJECT) ;; *) echo "Uso: $0 DROP|REJECT" >&2; exit 2;; esac
}
# Argumentos do alvo: REJECT responde RST (porta "closed" no Nmap); DROP descarta (filtered)
args_alvo() {
  if [[ $1 == REJECT ]]; then echo "-j REJECT --reject-with tcp-reset"; else echo "-j DROP"; fi
}
