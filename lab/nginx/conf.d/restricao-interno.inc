# Restrição da rota interna (R5). A variante V-proxy monta um arquivo vazio no lugar deste.
location ~* ^/api/interno {
    return 403;
}
