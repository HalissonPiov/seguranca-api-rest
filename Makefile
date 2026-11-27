# Interface única do experimento. Alvos com sudo pedem a senha no terminal.
SHELL := /bin/bash

.PHONY: help cliente-up cliente-down spike

help: ## Lista os alvos disponíveis
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  %-14s %s\n",$$1,$$2}'

cliente-up: ## Cria o host cliente (netns "cliente", 10.99.0.2 -> host 10.99.0.1)
	sudo lab/cliente/netns-up.sh

cliente-down: ## Remove o host cliente
	sudo lab/cliente/netns-down.sh

spike: ## T03: valida netns x portas publicadas, M0, M1 e M2 com um alvo mínimo
	sudo experimento/spike_netns.sh
