#!/usr/bin/env bash
# T03 — Spike: valida, com um alvo mínimo, as hipóteses de rede do experimento antes de montar o laboratório.
#
#   1. O host cliente (netns) alcança uma porta publicada pelo Docker?             (fase A)
#   2. M0 (regra em INPUT) é ineficaz? O contador da regra fica em 0?              (fase B)
#   3. M2 (DOCKER-USER + conntrack) bloqueia o externo e preserva o tráfego interno? (fases C, E)
#   4. M2 sem escopo de interface também bloqueia o tráfego entre contêineres
#      da mesma bridge (efeito do br_netfilter)?                                    (fase D)
#   5. M1 (publicar em 127.0.0.1) bloqueia o externo?                              (fase F)
#
# Alvo: busybox httpd na porta 8090 (mesma porta da API), publicado 8090:8090 numa bridge "br-spike".
# Um segundo contêiner na mesma rede faz o papel do Nginx (tráfego interno legítimo).
#
# Uso: sudo experimento/spike_netns.sh     (ou: make spike)
# Saída: resultados/spike_<data>/ (log.txt, resumo.tsv, nmap_*.xml, ambiente/)
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RAIZ/lab/cliente/netns.env"

[[ $EUID -eq 0 ]] || { echo "Execute com sudo: sudo $0" >&2; exit 1; }

PORTA=8090
REDE=spike-edge
BRIDGE=br-spike
ALVO=spike-api
VIZINHO=spike-vizinho
IMG_ALVO=busybox:1.36.1
IMG_CURL=curlimages/curl:8.10.1
MARCADOR="SPIKE-MARCADOR-FICTICIO"

OUT="$RAIZ/resultados/spike_$(date +%Y-%m-%d_%H%M%S)"
mkdir -p "$OUT/ambiente"
exec > >(tee "$OUT/log.txt") 2>&1

# Regras avaliadas (iptables -I/-D/-C recebem exatamente estes argumentos)
M0=(INPUT -p tcp --dport "$PORTA" -j DROP)
M2_ESC=(DOCKER-USER ! -i "$BRIDGE" -p tcp -m conntrack --ctorigdstport "$PORTA" --ctdir ORIGINAL -j DROP)
M2_SEM=(DOCKER-USER -p tcp -m conntrack --ctorigdstport "$PORTA" --ctdir ORIGINAL -j DROP)
M2_REJ=(DOCKER-USER ! -i "$BRIDGE" -p tcp -m conntrack --ctorigdstport "$PORTA" --ctdir ORIGINAL -j REJECT --reject-with tcp-reset)

CRIEI_NETNS=0

remover_regra() { while iptables -C "$@" 2>/dev/null; do iptables -D "$@"; done; }

limpar() {
  echo; echo "== Limpeza =="
  remover_regra "${M0[@]}";  remover_regra "${M2_ESC[@]}"
  remover_regra "${M2_SEM[@]}"; remover_regra "${M2_REJ[@]}"
  docker rm -f "$ALVO" "$VIZINHO" >/dev/null 2>&1 || true
  docker network rm "$REDE" >/dev/null 2>&1 || true
  [[ $CRIEI_NETNS -eq 1 ]] && "$RAIZ/lab/cliente/netns-down.sh" || true
  [[ -n "${SUDO_USER:-}" ]] && chown -R "$SUDO_USER:$SUDO_USER" "$OUT" || true
  echo "Resultados em: $OUT"
}
trap limpar EXIT

titulo() { echo; echo "================ $* ================"; }

coletar_ambiente() {
  local d="$OUT/ambiente"
  docker version --format 'server={{.Server.Version}} client={{.Client.Version}}' >"$d/docker_version.txt"
  docker info 2>/dev/null | grep -iE 'Server Version|Firewall Backend|Kernel Version|Operating System' >"$d/docker_info.txt"
  iptables --version >"$d/iptables_version.txt"
  nmap --version | head -1 >"$d/nmap_version.txt"
  curl --version | head -1 >"$d/curl_version.txt"
  uname -r >"$d/kernel.txt"
  ufw status verbose >"$d/ufw.txt" 2>&1 || true
  { lsmod | grep -E '^br_netfilter' || echo "br_netfilter: NÃO carregado"; } >"$d/br_netfilter.txt"
  { sysctl net.bridge.bridge-nf-call-iptables 2>&1 || true; } >>"$d/br_netfilter.txt"
  sysctl net.ipv4.ip_forward net.ipv4.conf.all.rp_filter >"$d/sysctl.txt" 2>&1 || true
  iptables -S >"$d/iptables_filter_$1.txt"
  iptables -t nat -S >"$d/iptables_nat_$1.txt"
}

subir_alvo() {  # $1 = especificação -p (ex.: 8090:8090 ou 127.0.0.1:8090:8090)
  docker rm -f "$ALVO" >/dev/null 2>&1 || true
  docker run -d --name "$ALVO" --network "$REDE" -p "$1" "$IMG_ALVO" \
    sh -c "mkdir -p /www && echo '$MARCADOR' >/www/index.html && httpd -f -p $PORTA -h /www" >/dev/null
  sleep 1
  echo "[alvo] publicado como -p $1  →  $(docker port "$ALVO" | tr '\n' ' ')"
}

contadores() {
  echo "-- contadores INPUT (porta $PORTA):"
  iptables -L INPUT -v -n -x --line-numbers | grep -E "dpt:$PORTA" || echo "   (nenhuma regra)"
  echo "-- contadores DOCKER-USER:"
  iptables -L DOCKER-USER -v -n -x --line-numbers | sed 's/^/   /'
}

# Executa os testes e grava uma linha no resumo.
testar() {
  local rot="$1" esperado="$2"
  local corpo="$OUT/corpo_$rot.txt" cod rc estado razao intra marc
  set +e
  cod=$(ip netns exec "$NS_NOME" curl -sS -m 5 -o "$corpo" -w '%{http_code}' "http://$IP_HOST:$PORTA/" 2>"$OUT/curl_err_$rot.txt"); rc=$?
  ip netns exec "$NS_NOME" nmap -Pn -n -sT -p "$PORTA" --reason -oX "$OUT/nmap_$rot.xml" "$IP_HOST" >/dev/null 2>&1
  intra=$(docker exec "$VIZINHO" curl -sS -m 5 -o /dev/null -w '%{http_code}' "http://$ALVO:$PORTA/" 2>/dev/null)
  set -e
  estado=$(grep -o 'state state="[a-z|]*"' "$OUT/nmap_$rot.xml" | head -1 | cut -d'"' -f2 || true)
  razao=$(grep -o '<state state="[a-z|]*" reason="[a-z-]*"' "$OUT/nmap_$rot.xml" | head -1 | cut -d'"' -f4 || true)
  marc=$(grep -q "$MARCADOR" "$corpo" 2>/dev/null && echo sim || echo nao)
  printf '%-22s externo_http=%s (curl rc=%s) marcador=%s nmap=%s/%s interno_http=%s | esperado: %s\n' \
    "$rot" "$cod" "$rc" "$marc" "${estado:-?}" "${razao:-?}" "${intra:-000}" "$esperado"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$rot" "$cod" "$rc" "$marc" "${estado:-?}" "${razao:-?}" "${intra:-000}" "$esperado" >>"$OUT/resumo.tsv"
}

# ---------------------------------------------------------------------------
titulo "Pré-condições"
for p in 80 443 "$PORTA"; do
  if ss -tlnH "( sport = :$p )" | grep -q .; then echo "Porta $p já está em uso no host; libere antes do spike." >&2; exit 1; fi
done
docker image inspect "$IMG_ALVO" "$IMG_CURL" >/dev/null 2>&1 || { docker pull -q "$IMG_ALVO"; docker pull -q "$IMG_CURL"; }
coletar_ambiente antes
cat "$OUT/ambiente/docker_version.txt" "$OUT/ambiente/docker_info.txt" "$OUT/ambiente/br_netfilter.txt"
head -3 "$OUT/ambiente/ufw.txt"

if ! ip netns list | grep -qw "^$NS_NOME"; then "$RAIZ/lab/cliente/netns-up.sh"; CRIEI_NETNS=1; fi

docker network create -d bridge -o com.docker.network.bridge.name="$BRIDGE" "$REDE" >/dev/null
docker run -d --name "$VIZINHO" --network "$REDE" "$IMG_CURL" sleep infinity >/dev/null
printf 'fase\texterno_http\tcurl_rc\tmarcador\tnmap_estado\tnmap_razao\tinterno_http\tesperado\n' >"$OUT/resumo.tsv"

# ---------------------------------------------------------------------------
titulo "A) C1 sem mitigação (-p $PORTA:$PORTA)"
subir_alvo "$PORTA:$PORTA"
testar A_sem_mitigacao "externo 200 + open; interno 200"
coletar_ambiente c1   # registra o DNAT criado pelo Docker
echo "-- DNAT do Docker para a porta $PORTA:"; grep -- "--dport $PORTA" "$OUT/ambiente/iptables_nat_c1.txt" || true

titulo "B) M0: ${M0[*]}"
iptables -I "${M0[@]}"
testar B_M0_INPUT_DROP "INEFICAZ: externo 200 + open; contador INPUT = 0"
contadores
remover_regra "${M0[@]}"

titulo "C) M2 escopada: ${M2_ESC[*]}"
iptables -I "${M2_ESC[@]}"
testar C_M2_DROP_escopada "externo 000 + filtered; interno 200"
contadores
remover_regra "${M2_ESC[@]}"

titulo "D) M2 SEM escopo de interface: ${M2_SEM[*]}"
iptables -I "${M2_SEM[@]}"
testar D_M2_DROP_sem_escopo "externo 000; interno 000 se br_netfilter ativo, 200 caso contrário"
contadores
remover_regra "${M2_SEM[@]}"

titulo "E) M2 REJECT escopada: ${M2_REJ[*]}"
iptables -I "${M2_REJ[@]}"
testar E_M2_REJECT_escopada "externo 000 + closed (reset); interno 200"
contadores
remover_regra "${M2_REJ[@]}"

titulo "F) M1: publicar só em 127.0.0.1 (-p 127.0.0.1:$PORTA:$PORTA)"
subir_alvo "127.0.0.1:$PORTA:$PORTA"
testar F_M1_loopback "externo 000 + closed/filtered; interno 200"
echo "-- a partir do próprio host (loopback): HTTP $(curl -sS -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORTA/" || true)"

coletar_ambiente depois
titulo "Resumo"
column -t -s $'\t' "$OUT/resumo.tsv"
