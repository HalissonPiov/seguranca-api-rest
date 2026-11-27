#!/usr/bin/env bash
# Teste rápido do laboratório a partir do host cliente (netns). NÃO é o verificador:
# só mostra as respostas, sem classificar. Uso: sudo lab/smoke.sh   (ou: make smoke)
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RAIZ/lab/cliente/netns.env"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
ip netns list | grep -qw "^$NS_NOME" || { echo "Host cliente ausente: make cliente-up" >&2; exit 1; }

NOME=ecommerce.lab
CA="$RAIZ/lab/certs/ca.crt"
NS=(ip netns exec "$NS_NOME")
HTTPS=(curl -sS -m 8 --cacert "$CA" --resolve "$NOME:443:$IP_HOST" -o /dev/stderr -w '\n   -> HTTP %{http_code} (verificação TLS=%{ssl_verify_result})\n')

passo() { echo; echo "== $*"; }

passo "R1  GET https://$NOME/api/loja/produtos (trecho do corpo)"
"${NS[@]}" curl -sS -m 8 --cacert "$CA" --resolve "$NOME:443:$IP_HOST" "https://$NOME/api/loja/produtos" \
  -w '\n   -> HTTP %{http_code}\n' | grep -oE 'Notebook Dell Inspiron|-> HTTP [0-9]+' | sort -u

passo "Frontend  GET https://$NOME/ (título da página)"
"${NS[@]}" curl -sS -m 8 --cacert "$CA" --resolve "$NOME:443:$IP_HOST" "https://$NOME/" | grep -o '<title>[^<]*</title>'

passo "R5  GET https://$NOME/api/interno/diagnostico (esperado 403 sem marcador)"
"${NS[@]}" "${HTTPS[@]}" "https://$NOME/api/interno/diagnostico" 2>&1 | grep -oE 'LAB-DIAG[A-Z0-9-]*|-> HTTP .*|<title>[^<]*' || true

passo "R3  GET http://$IP_HOST:8090/interno/diagnostico direto na API (esperado: sem conexão em C0)"
"${NS[@]}" curl -sS -m 5 "http://$IP_HOST:8090/interno/diagnostico" -w '\n   -> HTTP %{http_code}\n' 2>&1 | tail -3

passo "R4  GET http://$IP_HOST:80/ (esperado: sem conexão)"
"${NS[@]}" curl -sS -m 5 -o /dev/null "http://$IP_HOST:80/" -w '   -> HTTP %{http_code}\n' 2>&1 | tail -2

passo "Nmap 80,443,8090"
"${NS[@]}" nmap -Pn -n -sT -p 80,443,8090 --reason "$IP_HOST" | grep -E '^[0-9]+/tcp'
