#!/usr/bin/env bash
# Gera a PKI do laboratório (não usar fora dele):
#   ca.crt/ca.key                    CA do laboratório (o cliente confia só nela: curl --cacert)
#   ecommerce.lab.crt/.key           certificado válido do serviço (C0)       SAN DNS:ecommerce.lab
#   outro.lab.crt/.key               assinado pela mesma CA, nome errado (C3)  SAN DNS:outro.lab
#   autoassinado.crt/.key            fora da CA, nome certo (C3b, opcional)
# Uso: lab/certs/gerar-certs.sh [--forcar]
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

if [[ -f ca.crt && "${1:-}" != "--forcar" ]]; then
  echo "[certs] já existem em $DIR (use --forcar para recriar)"; exit 0
fi
umask 077

openssl req -x509 -new -nodes -newkey rsa:2048 -sha256 -days 365 \
  -keyout ca.key -out ca.crt -subj "/O=Laboratorio CSI308/CN=CA Laboratorio CSI308" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

emitir() {  # $1 = nome (CN e SAN)  $2 = arquivo base
  local ext; ext="$(mktemp)"
  printf 'subjectAltName=DNS:%s\nbasicConstraints=CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n' "$1" >"$ext"
  openssl req -new -nodes -newkey rsa:2048 -keyout "$2.key" -out "$2.csr" -subj "/O=Laboratorio CSI308/CN=$1" 2>/dev/null
  openssl x509 -req -sha256 -days 90 -in "$2.csr" -CA ca.crt -CAkey ca.key -CAcreateserial -out "$2.crt" -extfile "$ext" 2>/dev/null
  rm -f "$2.csr" "$ext"
}
emitir ecommerce.lab ecommerce.lab
emitir outro.lab outro.lab

openssl req -x509 -new -nodes -newkey rsa:2048 -sha256 -days 90 \
  -keyout autoassinado.key -out autoassinado.crt -subj "/CN=ecommerce.lab" \
  -addext "subjectAltName=DNS:ecommerce.lab" 2>/dev/null

chmod 644 ./*.crt; chmod 640 ./*.key
for c in ecommerce.lab outro.lab; do
  printf '[certs] %-14s ' "$c"; openssl verify -CAfile ca.crt "$c.crt" | cut -d: -f2-
done
echo "[certs] gerados em $DIR"
