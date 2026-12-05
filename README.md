# Mitigações para exposição indevida de API REST atrás de Nginx

Trabalho de Segurança em Redes (CSI308). Um laboratório Docker compara formas de impedir o **acesso direto a uma API REST** (Spring Boot) que deveria ser alcançada só pelo proxy reverso (Nginx com HTTPS), sem prejudicar o uso legítimo da aplicação.

Um **cliente externo simulado** (namespace de rede) roda Nmap e curl contra o host. Um **verificador** classifica cada configuração pelos requisitos R1–R5, e o resultado é conferido contra um **gabarito** coletado à parte.

- Pré-projeto: [docs/Pre-projeto_Seguranca_API_REST_SBC.md](docs/Pre-projeto_Seguranca_API_REST_SBC.md)
- Planejamento, decisões e resultados: [docs/PLANEJAMENTO.md](docs/PLANEJAMENTO.md) (desvios do pré-projeto no §11)
- Controle de tarefas: [docs/TAREFAS.md](docs/TAREFAS.md)

## Resultado

Matriz oficial: 12 configurações × 3 repetições = 36 execuções.

| Configuração | Global | R1..R5 | Pacotes na regra |
|---|---|---|---|
| C0 conforme (só 443) | APROVADO | AAAAA | — |
| C1 API publicada (8090:8090) | REPROVADO | AARAA | — |
| C1 + M0 (regra em INPUT, DROP/REJECT) | REPROVADO | AARAA | **0** |
| C1 + M1 (publicar em 127.0.0.1) | APROVADO | AAAAA | — |
| C1 + M2 (DOCKER-USER + conntrack, DROP/REJECT) | APROVADO | AAAAA | 6 / 2 |
| C1 + M3 (M1 + M2) | APROVADO | AAAAA | 0 |
| C2 HTTP na porta 80 | REPROVADO | AAARA | — |
| C3 certificado com nome errado | REPROVADO | IRIAI | — |
| C4 API parada (Nginx 502) | REPROVADO | RAIAA | — |
| V-proxy (restrição removida do Nginx) | REPROVADO | AAAAR | — |

- **Falsos positivos 0, falsos negativos 0**; 180/180 requisitos iguais ao esperado; laboratório na configuração pretendida em 36/36 execuções. O CI no GitHub reproduziu o mesmo resultado.
- **M0 é ineficaz:** o Docker faz DNAT no PREROUTING e o pacote segue por FORWARD, nunca por INPUT. O contador da regra fica em 0 enquanto o dado interno vaza.
- **M2 resolve no lugar certo:** a cadeia `DOCKER-USER`, casando a porta original (`--ctorigdstport 8090`). DROP aparece como *filtered* no Nmap; REJECT, como *closed*.

R1 = operação legítima por HTTPS; R2 = certificado válido (CA e nome); R3 = API inacessível diretamente na 8090; R4 = nada respondendo HTTP na 80; R5 = rota interna negada pelo proxy (inclusive com 6 variantes de bypass). A = aprova, R = reprova, I = inconclusivo.

## Estrutura

| Caminho | Conteúdo |
|---|---|
| `sistema-alvo/` | Loja de eletrônicos (React + Spring Boot + PostgreSQL), com adaptações mínimas ([origem](https://github.com/Davizitos57/loja-eletronicos), commit `8998034`) |
| `lab/` | Compose do laboratório, overrides dos cenários, Nginx, certificados, regras de firewall (M0/M2), host cliente (netns) e `aplicar.sh <config>` |
| `verificador/` | Verificador em Python (só biblioteca padrão): coleta Nmap/curl, regras R1–R5, relatório JSON e testes unitários |
| `experimento/` | Matriz, gabarito, comparação, capturas (pcap) e demo ao vivo |
| `.github/workflows/` | CI: testes unitários + laboratório com a matriz (1 repetição) |
| `resultados/` | Saídas das execuções (ignoradas pelo git) |

## Requisitos

Ubuntu 24.04 (ou similar) com Docker Engine e Compose v2, `sudo`, `iproute2`, `iptables`, `nmap`, `curl`, `python3`, `openssl`, `jq` e, para as capturas, `tshark`/`dumpcap` (Wireshark). Portas 80, 443 e 8090 livres no host.

```bash
sudo apt install nmap tshark jq
```

## Como executar

Os alvos que precisam de `sudo` pedem a senha no terminal. `make help` lista todos.

```bash
make build          # certificados do laboratório + imagens (precisa de internet)
make lab-up         # sobe o laboratório em C0
make cliente-up     # cria o host cliente (netns 10.99.0.2 -> host 10.99.0.1)
make smoke          # teste rápido a partir do cliente
```

```bash
make cenario CFG=c1-m2-drop   # leva o laboratório a uma configuração (sem CFG: lista)
make verificar                # roda o verificador na configuração atual
make matriz                   # matriz oficial: 12 configurações × 3 (N=1 make matriz: rápida)
make capturas                 # pcaps: C0/443, C1/8090, C2/80 e M2 DROP × REJECT
make demo                     # demo ao vivo passo a passo (~6 min)
make testes                   # testes unitários do verificador (sem rede, sem root)
```

Para voltar ao estado conforme: `make cenario CFG=c0`. Para remover tudo: `make lab-down` e `make cliente-down`.

## Aviso

Laboratório acadêmico. Certificados, senhas e o marcador `LAB-DIAG-MARCADOR-FICTICIO-7f3a` são fictícios. As regras de firewall usam o comentário `lab-csi308:` e são removidas por `make fw-limpar`.
