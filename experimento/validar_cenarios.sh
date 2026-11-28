#!/usr/bin/env bash
# Validação da F2: passa pelas 12 configurações (lab/aplicar.sh) e, em cada uma, roda o
# smoke a partir do host cliente e mostra os contadores das regras do laboratório.
# NÃO é a matriz oficial (sem verificador nem repetições): serve para conferir à mão que
# cada cenário/mitigação produz o efeito esperado antes da F3/F4.
# Uso: sudo experimento/validar_cenarios.sh [config ...]   (ou: make validar-cenarios)
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
source "$RAIZ/lab/cliente/netns.env"
ip netns list | grep -qw "^$NS_NOME" || "$RAIZ/lab/cliente/netns-up.sh"

CONFIGS=("$@")
[[ ${#CONFIGS[@]} -gt 0 ]] || CONFIGS=(c0 c1 c1-m0-drop c1-m0-reject c1-m1 c1-m2-drop c1-m2-reject c1-m3 c2 c3 c4 vproxy)
LOG="$RAIZ/resultados/validacao_cenarios_$(date +%Y%m%d_%H%M%S).log"

{
  for cfg in "${CONFIGS[@]}"; do
    echo; echo "################################################################ $cfg"
    t0=$(date +%s)
    "$RAIZ/lab/aplicar.sh" "$cfg" || { echo "!! falha ao aplicar $cfg"; continue; }
    "$RAIZ/lab/smoke.sh"
    echo; echo "== Regras do laboratório (contadores após o smoke)"
    "$RAIZ/lab/firewall/estado.sh"
    echo "== $cfg concluída em $(( $(date +%s) - t0 )) s"
  done
  echo; echo "################################################################ restaurando C0"
  "$RAIZ/lab/aplicar.sh" c0 >/dev/null && echo "C0 restaurado, regras do laboratório removidas"
} 2>&1 | tee "$LOG"
chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$LOG" 2>/dev/null || true
echo; echo "Log: $LOG"
