# Rota interna negada no proxy. Regex case-insensitive para cobrir variações como
# /api/interno;x=1/diagnostico ou /api/INTERNO/..., que o Spring poderia normalizar.
# Locations regex têm precedência sobre o prefixo /api/. A variante V-proxy monta
# variantes/sem-restricao.inc no lugar deste arquivo.
location ~* ^/api/interno {
    return 403;
}
