#!/usr/bin/env bash
# Capturas para a apresentação (T24, PLANEJAMENTO §6.5). Captura em veth-lab (lado do host
# do enlace com o cliente), ou seja, exatamente o que trafega entre o "externo" e o host.
#
#   c0_443_tls.pcap        C0: operação legítima e login por HTTPS -> só TLS cifrado (SNI visível)
#   c1_8090_direto.pcap    C1: GET direto na API -> marcador e "token" fictícios em texto claro
#   c2_80_login.pcap       C2: login por HTTP na 80 -> credenciais (fictícias) em texto claro
#   m2_drop_8090.pcap      C1+M2 DROP:   SYNs retransmitidos sem resposta  (Nmap: filtered)
#   m2_reject_8090.pcap    C1+M2 REJECT: RST imediato                      (Nmap: closed)
#
# Uso: sudo experimento/capturar.sh        (ou: make capturas). Abrir os .pcap no Wireshark.
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
source "$RAIZ/lab/cliente/netns.env"
ip netns list | grep -qw "^$NS_NOME" || "$RAIZ/lab/cliente/netns-up.sh" >/dev/null

D="$RAIZ/resultados/capturas_$(date +%Y%m%d_%H%M%S)"; mkdir -p "$D"
CA="$RAIZ/lab/certs/ca.crt"; NOME=ecommerce.lab
NS=(ip netns exec "$NS_NOME")
LOGIN='{"email":"maria@gmail.com","senha":"1234"}'     # usuário fictício do seed

capturar() {  # capturar <arquivo> <filtro BPF> <comando de tráfego...>
  local arq="$D/$1" filtro="$2"; shift 2
  # dumpcap (Wireshark) em vez de tcpdump: no Ubuntu 24.04 o tcpdump roda confinado pelo AppArmor
  # (perfil usr.bin.tcpdump sem regra de signal) e nem o root consegue encerrá-lo com kill -INT.
  # Saída por stdout: como root, o dumpcap abre a interface e descarta as demais capabilities
  # (inclusive DAC_OVERRIDE), então não consegue gravar dentro de um $HOME 750. Quem grava é o shell.
  dumpcap -q -P -i "$VETH_HOST" -f "$filtro" -w - >"$arq" 2>"$arq.err" & local pid=$!
  sleep 1
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "   !! dumpcap não ficou capturando ($1):"; sed 's/^/      /' "$arq.err"; return 1
  fi
  "$@" >/dev/null 2>&1 || true
  sleep 1; kill -INT "$pid"; wait "$pid" 2>/dev/null
  rm -f "$arq.err"   # só fica em caso de falha (acima)
  echo "   $(basename "$arq"): $(tshark -r "$arq" 2>/dev/null | wc -l) pacotes"
}
ts() { tshark -r "$D/$1" "${@:2}" 2>/dev/null; }

{
echo "== C0: HTTPS na 443"
"$RAIZ/lab/aplicar.sh" c0 >/dev/null 2>&1
capturar c0_443_tls.pcap "tcp port 443" bash -c "
  ${NS[*]} curl -sS --cacert $CA --resolve $NOME:443:$IP_HOST https://$NOME/api/loja/produtos
  ${NS[*]} curl -sS --cacert $CA --resolve $NOME:443:$IP_HOST -H 'Content-Type: application/json' -d '$LOGIN' https://$NOME/api/usuarios/login"
echo "   SNI: $(ts c0_443_tls.pcap -Y tls.handshake.extensions_server_name -T fields -e tls.handshake.extensions_server_name | sort -u | tr '\n' ' ')"
echo "   marcador/senha em texto claro? $(ts c0_443_tls.pcap -q -z follow,tcp,ascii,0 | grep -cE 'Notebook|senha' || true) ocorrências (esperado 0)"

echo "== C1: API direta na 8090"
"$RAIZ/lab/aplicar.sh" c1 >/dev/null 2>&1
capturar c1_8090_direto.pcap "tcp port 8090" "${NS[@]}" curl -sS -m 5 "http://$IP_HOST:8090/interno/diagnostico"
echo "   requisição: $(ts c1_8090_direto.pcap -Y http.request -T fields -e http.request.method -e http.request.uri)"
echo "   em texto claro: $(ts c1_8090_direto.pcap -q -z follow,tcp,ascii,0 | grep -oE 'LAB-DIAG-MARCADOR[A-Za-z0-9-]*|TOKEN-FICTICIO-[0-9]+' | sort -u | tr '\n' ' ')"

echo "== C2: login por HTTP na 80"
"$RAIZ/lab/aplicar.sh" c2 >/dev/null 2>&1
capturar c2_80_login.pcap "tcp port 80" "${NS[@]}" curl -sS -m 5 --resolve "$NOME:80:$IP_HOST" \
  -H 'Content-Type: application/json' -d "$LOGIN" "http://$NOME/api/usuarios/login"
echo "   corpo do POST: $(ts c2_80_login.pcap -Y 'http.request.method==POST' -T fields -e http.file_data | head -1 | xxd -r -p)"

echo "== C1+M2 DROP x REJECT na 8090"
"$RAIZ/lab/aplicar.sh" c1-m2-drop >/dev/null 2>&1
capturar m2_drop_8090.pcap "tcp port 8090" "${NS[@]}" curl -sS -m 6 "http://$IP_HOST:8090/interno/diagnostico"
echo "   DROP:   SYN=$(ts m2_drop_8090.pcap -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' | wc -l)  RST=$(ts m2_drop_8090.pcap -Y 'tcp.flags.reset==1' | wc -l)  (esperado: vários SYN, 0 RST)"
"$RAIZ/lab/aplicar.sh" c1-m2-reject >/dev/null 2>&1
capturar m2_reject_8090.pcap "tcp port 8090" "${NS[@]}" curl -sS -m 6 "http://$IP_HOST:8090/interno/diagnostico"
echo "   REJECT: SYN=$(ts m2_reject_8090.pcap -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' | wc -l)  RST=$(ts m2_reject_8090.pcap -Y 'tcp.flags.reset==1' | wc -l)  (esperado: 1 SYN, 1 RST)"

echo "== Restaurando C0"
"$RAIZ/lab/aplicar.sh" c0 >/dev/null 2>&1 && echo "   ok"
} 2>&1 | tee "$D/capturas.log"
[[ -n ${SUDO_UID:-} ]] && chown -R "$SUDO_UID:$SUDO_GID" "$D"
echo "Capturas: $D"
