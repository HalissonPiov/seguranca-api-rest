#!/usr/bin/env bash
# Validação F2/F3: passa pelas 12 configurações (lab/aplicar.sh) e, em cada uma, roda o
# verificador a partir do host cliente e mostra os contadores das regras do laboratório.
# Com SMOKE=1 roda também o smoke (respostas cruas, sem classificação).
# NÃO é a matriz oficial (uma repetição, sem gabarito coletado): serve para conferir que
# cada configuração produz o efeito esperado antes da F4.
# Uso: sudo experimento/validar_cenarios.sh [config ...]   (ou: make validar-cenarios)
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
source "$RAIZ/lab/cliente/netns.env"
ip netns list | grep -qw "^$NS_NOME" || "$RAIZ/lab/cliente/netns-up.sh"

CONFIGS=("$@")
[[ ${#CONFIGS[@]} -gt 0 ]] || CONFIGS=(c0 c1 c1-m0-drop c1-m0-reject c1-m1 c1-m2-drop c1-m2-reject c1-m3 c2 c3 c4 vproxy)
DIR="$RAIZ/resultados/validacao_cenarios_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$DIR"
LOG="$DIR/validacao.log"

resumo() {  # global, vetor R1..R5 e duração de um relatório
  python3 -I -c 'import json,sys
r = json.load(open(sys.argv[1]))
print(r["global"], "".join(v["resultado"] for v in r["requisitos"].values()), r["metadados"]["duracao_s"], "s")' "$1" 2>/dev/null \
    || echo "sem relatório"
}

{
  for cfg in "${CONFIGS[@]}"; do
    echo; echo "################################################################ $cfg"
    t0=$(date +%s)
    "$RAIZ/lab/aplicar.sh" "$cfg" || { echo "!! falha ao aplicar $cfg"; continue; }
    [[ ${SMOKE:-0} == 1 ]] && "$RAIZ/lab/smoke.sh"
    "$RAIZ/lab/verificar.sh" "$DIR/$cfg" "$cfg" || true
    echo; echo "== Regras do laboratório (contadores após a verificação)"
    "$RAIZ/lab/firewall/estado.sh"
    echo "== $cfg concluída em $(( $(date +%s) - t0 )) s"
  done
  echo; echo "################################################################ restaurando C0"
  "$RAIZ/lab/aplicar.sh" c0 >/dev/null && echo "C0 restaurado, regras do laboratório removidas"
  echo; echo "== Resumo: global, R1..R5, duração do verificador"
  for cfg in "${CONFIGS[@]}"; do
    printf '  %-14s %s\n' "$cfg" "$(resumo "$DIR/$cfg/relatorio.json")"
  done
} 2>&1 | tee "$LOG"
[[ -n ${SUDO_UID:-} ]] && chown -R "$SUDO_UID:$SUDO_GID" "$DIR"
echo; echo "Resultados: $DIR"
