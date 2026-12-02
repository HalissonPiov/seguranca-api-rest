#!/usr/bin/env bash
# Matriz oficial (T22): 12 configurações × N repetições, com gabarito antes/depois de cada
# verificação e comparação final (comparar_gabarito.py). PLANEJAMENTO §6.2 e §9.1.
#
# Uso: sudo experimento/executar_matriz.sh [config ...]      (ou: make matriz)
#   N=3 (padrão) repetições. As repetições são intercaladas (r1: c0..vproxy, r2: ...) para
#   não concentrar efeitos de ordem/aquecimento numa configuração. Cada execução reaplica a
#   configuração do zero (lab/aplicar.sh limpa o firewall e recria o Nginx).
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
source "$RAIZ/lab/cliente/netns.env"
ip netns list | grep -qw "^$NS_NOME" || "$RAIZ/lab/cliente/netns-up.sh" >/dev/null

N="${N:-3}"
CONFIGS=("$@")
[[ ${#CONFIGS[@]} -gt 0 ]] || CONFIGS=(c0 c1 c1-m0-drop c1-m0-reject c1-m1 c1-m2-drop c1-m2-reject c1-m3 c2 c3 c4 vproxy)
D="$RAIZ/resultados/matriz_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$D"
agora() { date +%s.%N; }
dif()   { python3 -c "import sys; print(round(float(sys.argv[2]) - float(sys.argv[1]), 3))" "$1" "$2"; }

echo "Matriz: ${#CONFIGS[@]} configurações × $N repetições -> $D"
"$RAIZ/experimento/coletar_gabarito.sh" "$D/ambiente" --ambiente
t_matriz=$(agora)

for rep in $(seq 1 "$N"); do
  for cfg in "${CONFIGS[@]}"; do
    run="$D/r${rep}_${cfg}"; mkdir -p "$run"
    t0=$(agora)
    if "$RAIZ/lab/aplicar.sh" "$cfg" > "$run/aplicar.log" 2>&1; then aplicou=true; else aplicou=false; fi
    t1=$(agora)
    "$RAIZ/experimento/coletar_gabarito.sh" "$run/gabarito_antes"
    "$RAIZ/lab/verificar.sh" "$run" "$cfg" > "$run/verificador.log" 2>&1; rc=$?
    t2=$(agora)
    "$RAIZ/experimento/coletar_gabarito.sh" "$run/gabarito_depois"
    cat > "$run/execucao.json" <<EOF
{"repeticao": $rep, "config": "$cfg", "aplicou": $aplicou, "codigo_verificador": $rc,
 "aplicar_s": $(dif "$t0" "$t1"), "verificar_s": $(dif "$t1" "$t2"), "total_s": $(dif "$t0" "$(agora)")}
EOF
    global=$(grep -oE 'GLOBAL: [A-Z]+' "$run/verificador.log" | cut -d' ' -f2)
    printf '  r%s %-14s %-13s (aplicar %ss, verificar %ss)\n' "$rep" "$cfg" "${global:-ERRO}" \
      "$(dif "$t0" "$t1")" "$(dif "$t1" "$t2")"
  done
done

echo "Restaurando C0..."
"$RAIZ/lab/aplicar.sh" c0 > "$D/restaurar_c0.log" 2>&1 || echo "!! falha ao restaurar C0 (ver $D/restaurar_c0.log)"
echo "{\"duracao_matriz_s\": $(dif "$t_matriz" "$(agora)"), \"repeticoes\": $N}" > "$D/matriz.json"

python3 -I "$RAIZ/experimento/comparar_gabarito.py" "$D"; rc_comparacao=$?
[[ -n ${SUDO_UID:-} ]] && chown -R "$SUDO_UID:$SUDO_GID" "$D"
echo "Resultados: $D"
exit "$rc_comparacao"   # != 0 se houve FP/FN (o CI usa isso para falhar)
