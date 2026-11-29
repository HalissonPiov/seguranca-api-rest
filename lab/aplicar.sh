#!/usr/bin/env bash
# Leva o laboratório a uma das 12 configurações da matriz (PLANEJAMENTO §6.2).
# Fonte única da definição de cada configuração: usado pela matriz (F4) e pela demo.
#
# Uso: lab/aplicar.sh <config>        (sem argumento: lista as configurações)
#   Roda como usuário comum (grupo docker); pede sudo só para o firewall.
#
# Passos: limpa regras do laboratório -> compose up com os overrides da configuração ->
# espera a API responder pela rede interna -> ajustes finais (C4 para a API; M0/M2 aplicam
# regras). Não avalia nada: quem avalia é o verificador, a partir do host cliente.
set -euo pipefail
LAB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB"

declare -A OVERRIDES=(
  [c0]=""            [c1]="c1"          [c1-m0-drop]="c1"   [c1-m0-reject]="c1"
  [c1-m1]="m1"       [c1-m2-drop]="c1"  [c1-m2-reject]="c1" [c1-m3]="m1"
  [c2]="c2"          [c3]="c3"          [c4]=""             [vproxy]="vproxy"
)
declare -A FIREWALL=(
  [c1-m0-drop]="m0.sh DROP" [c1-m0-reject]="m0.sh REJECT"
  [c1-m2-drop]="m2.sh DROP" [c1-m2-reject]="m2.sh REJECT" [c1-m3]="m2.sh DROP"
)
ORDEM=(c0 c1 c1-m0-drop c1-m0-reject c1-m1 c1-m2-drop c1-m2-reject c1-m3 c2 c3 c4 vproxy)

CFG="${1:-}"
if [[ -z $CFG || -z ${OVERRIDES[$CFG]+x} ]]; then
  echo "Uso: $0 <config>"; echo "Configurações: ${ORDEM[*]}"; [[ -z $CFG ]] && exit 0 || exit 2
fi

ARQS=(-f compose.yaml)
[[ -n ${OVERRIDES[$CFG]} ]] && ARQS+=(-f "compose.${OVERRIDES[$CFG]}.yaml")
COMPOSE=(docker compose "${ARQS[@]}")
# Registro da configuração ativa (lido por experimento/coletar_gabarito.sh). Escrita via
# arquivo temporário + mv para funcionar mesmo se o anterior foi criado por root.
printf '%s\n%s\n' "$CFG" "${ARQS[*]}" > "$LAB/.config_atual.tmp" && mv -f "$LAB/.config_atual.tmp" "$LAB/.config_atual"
SUDO=(); [[ $EUID -eq 0 ]] || SUDO=(sudo)

echo "== [$CFG] limpando regras do laboratório"
"${SUDO[@]}" "$LAB/firewall/limpar.sh"

echo "== [$CFG] compose: ${ARQS[*]}"
# --force-recreate só no nginx: volumes trocados (cert, restrição, server 80) exigem
# recriar o contêiner; a api é recriada pelo próprio compose quando as portas mudam.
"${COMPOSE[@]}" up -d --wait --remove-orphans
"${COMPOSE[@]}" up -d --wait --force-recreate --no-deps nginx

echo "== [$CFG] aguardando a API responder pela rede interna (sonda -> api:8090)"
for _ in $(seq 1 60); do
  if "${COMPOSE[@]}" exec -T sonda curl -fsS -o /dev/null -m 3 http://api:8090/loja/produtos 2>/dev/null; then
    pronto=1; break
  fi
  sleep 2
done
[[ ${pronto:-0} == 1 ]] || { echo "API não respondeu em 120 s" >&2; exit 1; }

if [[ $CFG == c4 ]]; then
  echo "== [$CFG] parando a API (Nginx deve responder 502)"
  "${COMPOSE[@]}" stop api
fi
if [[ -n ${FIREWALL[$CFG]:-} ]]; then
  echo "== [$CFG] firewall: ${FIREWALL[$CFG]}"
  # shellcheck disable=SC2086
  "${SUDO[@]}" "$LAB/firewall/"${FIREWALL[$CFG]}
fi

echo "== [$CFG] pronto. Portas publicadas:"
"${COMPOSE[@]}" ps --format 'table {{.Service}}\t{{.State}}\t{{.Ports}}'
