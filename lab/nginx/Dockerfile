# Nginx do laboratório: serve o build do frontend e faz proxy reverso para a API.
# A configuração (conf.d) e os certificados são montados pelo compose, para que os
# cenários troquem de configuração sem reconstruir a imagem.
# Contexto adicional "frontend" = sistema-alvo/loja-eletronicos/lojaeletronicos/frontend/react
FROM node:22.12-alpine AS build
WORKDIR /app
COPY --from=frontend package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY --from=frontend . .
# Todo o tráfego do navegador passa pelo Nginx: a API fica em /api (mesma origem)
ARG VITE_API_BASE_URL=/api
ENV VITE_API_BASE_URL=${VITE_API_BASE_URL}
RUN npm run build

FROM nginx:1.27.3-alpine
RUN rm -f /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
