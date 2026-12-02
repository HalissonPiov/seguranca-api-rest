#!/usr/bin/env bash
# Demo ao vivo (T25, PLANEJAMENTO §9.2): ~5–7 min, passo a passo com pausa.
# Cada comando é mostrado antes de rodar. Na pausa: [Enter] segue, "p" pula o passo, "q" sai.
#
# Roteiro: C0 aprovado -> C1 vaza -> M0 não adianta (contador 0) -> por quê (DNAT) ->
#          M2 resolve (filtered, contador > 0) -> [opcional] V-proxy -> volta ao C0.
#
# Uso: sudo experimento/demo_ao_vivo.sh       (ou: make demo)
# Antes: make build (imagens prontas) — a demo não baixa nada.
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
source "$RAIZ/lab/cliente/netns.env"
ip netns list | grep -qw "^$NS_NOME" || "$RAIZ/lab/cliente/netns-up.sh" >/dev/null

D="$RAIZ/resultados/demo_$(date +%Y%m%d_%H%M%S)"; mkdir -p "$D"
CLI="ip netns exec $NS_NOME"
cd "$RAIZ"   # comandos exibidos com caminho relativo (lab/..., não /home/...)
B=$'\e[1m'; C=$'\e[36m'; Y=$'\e[33m'; G=$'\e[32m'; N=$'\e[0m'
trap '[[ -n ${SUDO_UID:-} ]] && chown -R "$SUDO_UID:$SUDO_GID" "$D"' EXIT

pausa() {  # devolve 1 se o passo deve ser pulado
  local r; read -rp "${Y}[Enter] continuar · p = pular · q = sair ${N}" r
  [[ $r == q ]] && { echo "Saindo (laboratório fica como está; make cenario CFG=c0 restaura)."; exit 0; }
  [[ $r == p ]] && return 1; return 0
}
passo() { echo; echo "${B}━━━ $* ━━━${N}"; }
diga()  { echo "${C}» $*${N}"; }
rodar() { echo "${G}\$ $*${N}"; eval "$@"; }
aplicar() { diga "configurando o laboratório: $1 ..."; lab/aplicar.sh "$1" > "$D/aplicar_$1.log" 2>&1 || echo "!! falha (ver $D/aplicar_$1.log)"; }
verificar() { lab/verificar.sh "$D/$1" "$1" | grep -vE '^   relatório'; }

clear
passo "Laboratório: cliente externo (netns 10.99.0.2) -> host Docker (10.99.0.1)"
diga "Todo teste sai do host cliente, como se fosse outra máquina da rede."
rodar "$CLI ip -4 -br addr show $VETH_NS"
pausa

if passo "1. C0 conforme: só a 443 (Nginx/TLS) publicada" && pausa; then
  aplicar c0
  rodar "docker compose -f lab/compose.yaml ps --format 'table {{.Service}}\t{{.Ports}}'"
  diga "Verificador (cego: só sabe alvo, nome, CA e portas):"
  verificar c0
  pausa
fi

if passo "2. C1: alguém publicou a API direto (8090:8090)" && pausa; then
  aplicar c1
  diga "A rota interna, que o Nginx bloqueia, agora responde direto na 8090:"
  rodar "$CLI curl -sS -m 5 http://$IP_HOST:8090/interno/diagnostico | jq ."
  verificar c1
  pausa
fi

if passo "3. M0: a reação comum — bloquear a 8090 na chain INPUT" && pausa; then
  rodar "lab/firewall/m0.sh DROP >/dev/null; iptables -S INPUT | grep lab-csi308"
  diga "Tentando de novo pelo cliente externo:"
  rodar "$CLI curl -sS -m 5 http://$IP_HOST:8090/interno/diagnostico | jq ."
  diga "Continua vazando. Contador da regra (pacotes que passaram por ela):"
  rodar "lab/firewall/estado.sh"
  pausa
fi

if passo "4. Por quê? O Docker faz DNAT antes do INPUT" && pausa; then
  rodar "iptables -t nat -S DOCKER | grep 'dport 8090'"
  diga "PREROUTING troca o destino para o contêiner; o pacote segue por FORWARD -> DOCKER-USER."
  diga "Ele nunca passa por INPUT: por isso o contador ficou em 0."
  pausa
fi

if passo "5. M2: a regra no lugar certo — DOCKER-USER, casando a porta original (conntrack)" && pausa; then
  rodar "lab/firewall/limpar.sh"
  rodar "lab/firewall/m2.sh DROP >/dev/null; iptables -S DOCKER-USER | grep lab-csi308"
  rodar "$CLI curl -sS -m 4 http://$IP_HOST:8090/interno/diagnostico; echo"
  rodar "$CLI nmap -sT -Pn -n -p 443,8090 --reason $IP_HOST | grep tcp"
  rodar "lab/firewall/estado.sh"
  diga "A loja segue funcionando pela 443:"
  verificar c1-m2-drop
  pausa
fi

if passo "6. [opcional] V-proxy: sem a restrição no Nginx, o proxy entrega a rota interna" && pausa; then
  aplicar vproxy
  rodar "$CLI curl -sS -m 5 --cacert lab/certs/ca.crt --resolve ecommerce.lab:443:$IP_HOST https://ecommerce.lab/api/interno/diagnostico | jq ."
  verificar vproxy
  pausa
fi

passo "Fim: voltando ao C0"
aplicar c0
diga "Relatórios desta demo: ${D#"$RAIZ"/}"
