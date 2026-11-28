# Conteúdo comum aos servidores do Nginx: SPA, proxy da API e restrição da rota interna.
# Incluído pelo server 443 (conf.d/ecommerce.conf) e, no cenário C2, também pelo server 80.
root /usr/share/nginx/html;

# DNS embutido do Docker. Com o upstream em variável, o nome "api" é resolvido a cada
# requisição (cache de 5 s): a API pode ser recriada com outro IP (C1/M1) sem recarregar
# o Nginx, e com ela parada (C4) o Nginx responde 502 de imediato.
resolver 127.0.0.11 valid=5s ipv6=off;
resolver_timeout 2s;

include /etc/nginx/snippets/restricao-interno.inc;

location /api/ {
    set $api_upstream api:8090;
    rewrite ^/api/(.*)$ /$1 break;             # remove o prefixo /api
    proxy_pass http://$api_upstream;
    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;       # A6: o Spring vê a origem real
    proxy_set_header X-Forwarded-Port  $server_port;
    proxy_connect_timeout 3s;
    proxy_read_timeout    30s;
    client_max_body_size  10m;                 # upload de imagens de produto
}

location / {
    try_files $uri $uri/ /index.html;          # SPA (react-router)
}
