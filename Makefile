# Interface única do experimento. Alvos com sudo pedem a senha no terminal.
SHELL := /bin/bash
COMPOSE := docker compose -f lab/compose.yaml

.PHONY: help certs build lab-up lab-down lab-status lab-logs smoke cliente-up cliente-down spike \
        cenario fw-limpar fw-estado validar-cenarios verificar testes \
        matriz comparar capturas demo

help: ## Lista os alvos disponíveis
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  %-14s %s\n",$$1,$$2}'

certs: ## Gera CA e certificados do laboratório (ecommerce.lab, outro.lab, autoassinado)
	lab/certs/gerar-certs.sh

build: certs ## Constrói as imagens da API e do Nginx (precisa de internet)
	$(COMPOSE) build

lab-up: certs ## Sobe o laboratório em C0 (somente 443 publicada) e espera ficar saudável
	$(COMPOSE) up -d --wait

lab-down: ## Derruba o laboratório (remove contêineres e redes)
	$(COMPOSE) down --remove-orphans

lab-status: ## Mostra contêineres, portas publicadas e saúde
	$(COMPOSE) ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'

lab-logs: ## Últimas linhas de log de todos os serviços
	$(COMPOSE) logs --tail 40

smoke: ## Teste rápido a partir do host cliente (precisa de make cliente-up)
	sudo lab/smoke.sh

cliente-up: ## Cria o host cliente (netns "cliente", 10.99.0.2 -> host 10.99.0.1)
	sudo lab/cliente/netns-up.sh

cliente-down: ## Remove o host cliente
	sudo lab/cliente/netns-down.sh

spike: ## T03: valida netns x portas publicadas, M0, M1 e M2 com um alvo mínimo
	sudo experimento/spike_netns.sh

cenario: certs ## Aplica uma configuração da matriz: make cenario CFG=c1-m2-drop (sem CFG: lista)
	lab/aplicar.sh $(CFG)

fw-limpar: ## Remove as regras de firewall do laboratório (idempotente)
	sudo lab/firewall/limpar.sh

fw-estado: ## Mostra as regras do laboratório com contadores
	sudo lab/firewall/estado.sh

validar-cenarios: ## Aplica as 12 configurações e roda o verificador em cada (resultados/)
	sudo experimento/validar_cenarios.sh $(CFG)

verificar: ## Roda o verificador no netns na configuração atual (relatório em resultados/)
	sudo lab/verificar.sh resultados/verificacao_$$(date +%Y%m%d_%H%M%S) $(CFG)

testes: ## Testes unitários do verificador (sem rede, sem root)
	python3 -m unittest discover -s verificador/tests -v

matriz: ## Matriz oficial: 12 configurações × N=3 (N=1 make matriz para teste rápido)
	sudo env N=$(or $(N),3) experimento/executar_matriz.sh $(CFG)

comparar: ## Recalcula resumo/métricas de uma matriz: make comparar DIR=resultados/matriz_...
	python3 -I experimento/comparar_gabarito.py $(DIR)

capturas: ## Gera os pcaps de C0/443, C1/8090, C2/80 (login) e M2 DROP × REJECT
	sudo experimento/capturar.sh

demo: ## Demo ao vivo passo a passo (C0 -> C1 -> M0 -> M2 -> V-proxy)
	sudo experimento/demo_ao_vivo.sh
