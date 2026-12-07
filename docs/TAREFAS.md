# Controle de tarefas

> Marque `[x]` ao concluir e anote a data. Detalhes de cada item: [PLANEJAMENTO.md](PLANEJAMENTO.md).
> Legenda: 🔒 precisa de `sudo` (você executa) · ⭐ caminho crítico para a demo.

## F0 — Preparação (26–27/11)
- [x] T01 ⭐ Copiar o sistema-alvo para o repositório: remover `sistema-alvo/loja-eletronicos/.git`, registrar a origem (commit `8998034`) e fazer o commit do código original — 26/11 (`9fa78e6`)
- [x] T01b A0: portas API 8090 / frontend 8091 no sistema-alvo — 26/11 (`d465e4e`, branch `feat/portas-8090-8091`)
- [x] T02 🔒 Instalar ferramentas: `sudo apt install nmap tshark` — 26/11 (nmap 7.94, tshark 4.2.2)
- [x] T03 ⭐🔒 **Spike do netns**: criar `cliente` + veth, publicar um alvo na 8090 e confirmar acesso a partir do netns. Testar M0 (contador = 0) e M2 (bloqueia). Registrar `br_netfilter` e a interação com o UFW — 26/11 (todas as hipóteses confirmadas, PLANEJAMENTO §13)
- [x] T04 Criar o esqueleto de diretórios (`lab/`, `verificador/`, `experimento/`, `resultados/`, `Makefile`, `.gitignore`)

## F1 — Laboratório (28/11–01/12)
- [x] T05 ⭐ A2: `DiagnosticoController` (`GET /interno/diagnostico` com marcador fictício) — 27/11
- [x] T06 ⭐ A3: `api.js` com `baseURL` `/api` (via `VITE_API_BASE_URL`) — 27/11
- [x] T07 ⭐ A4: Dockerfile do backend + `.dockerignore` (build com `-DskipTests`, `-Xmx384m`) — 27/11
- [x] T08 ⭐ A5: Dockerfile do Nginx com estágio de build do frontend — 27/11
- [x] T09 ⭐ `lab/certs/gerar-certs.sh`: CA do laboratório, `ecommerce.lab` (SAN) e `outro.lab` (para C3) — 27/11
- [x] T10 ⭐ `lab/nginx`: 443 com TLS, SPA, `/api/` → `api:8090`, `deny` em `/api/interno` (regex) — 27/11
- [x] T11 ⭐ `lab/compose.yaml` (C0): redes `br-edge`/`br-interna`, postgres com healthcheck, api com A1 (env), sonda, IPv6 desligado — 27/11
- [x] T12 ⭐ Validar a loja via `https://ecommerce.lab` no navegador: login, listagem, carrinho, compra — 28/11 (após A6)

## F2 — Cenários e mitigações (01–03/12)
- [x] T13 ⭐ `lab/cliente/netns-up.sh` / `netns-down.sh` (a partir do spike) — 26/11
- [x] T14 ⭐ Overrides: `compose.c1.yaml`, `compose.m1.yaml`, `compose.c2.yaml`, `compose.c3.yaml`; C4 = `docker compose stop api`; V-proxy = config do Nginx sem `deny` — 28/11 (`lab/aplicar.sh` seleciona as 12 configurações)
- [x] T15 ⭐ `lab/firewall/m0.sh`, `m2.sh` (parâmetro `DROP|REJECT`), `limpar.sh` (idempotente) — 28/11 (+ `estado.sh`; conferência pelo netns: `make validar-cenarios`)
- [~] T16 Opcionais (decisão 29/11): bypass do parser em R5 → **incorporado ao verificador (F3)**; M0-ufw → **adiado** para depois da F4, se houver folga; M2-mal-escopada e C3b → **não realizados** (sem `br_netfilter` a M2 ampla não quebra nada, ver §13; C3b daria o mesmo resultado do C3)

## F3 — Verificador (02–05/12)
- [x] T17 ⭐ Coleta: Nmap (XML) e chamadas curl (status, exit code, corpo, tempo) — 29/11 (coleta.py)
- [x] T18 ⭐ Regras R1–R5, pré-condições e classificação global (§6.3) — 29/11 (regras.py (+ bypass no R5))
- [x] T19 ⭐ Relatório JSON (metadados, versões das ferramentas, evidências por requisito, duração) — 29/11 (relatorio.json)
- [x] T20 Testes unitários (`unittest`) com XMLs de fixture: open/closed/filtered, varredura incompleta, exit 60, 502, divergência — 29/11 (24 testes, gabarito sintético)

## F4 — Orquestração e evidências (05–06/12)
- [x] T21 ⭐ `experimento/coletar_gabarito.sh` (antes/depois, contadores do iptables)
- [x] T22 ⭐ `experimento/executar_matriz.sh` (12 configurações × N repetições, limpeza entre configurações)
- [x] T23 ⭐ `experimento/comparar_gabarito.py` → `resumo.csv`, `resumo.md`, `metricas.json`
- [x] T24 `experimento/capturar.sh` (pcaps de C0/443, C1/8090, M2 DROP × REJECT)
- [x] T25 ⭐ `experimento/demo_ao_vivo.sh` (passos com pausa) + alvos no `Makefile`

## F5 — CI (06–07/12)
- [x] T26 Workflow: job de testes unitários (`.github/workflows/experimento.yml`)
- [x] T27 Workflow: job de laboratório (netns, matriz completa N=1, falha com FP/FN, upload de artifact)

## F6 — Execução final e apresentação (08–09/12)
- [x] T28 ⭐ Matriz completa com 3 repetições, conferida contra o gabarito
- [~] T29 ⭐ Prints do Wireshark e tabela final para os slides (prints prontos; falta o link do CI no §7)
- [ ] T30 ⭐ Vídeo de backup da demo ao vivo
- [x] T31 Atualizar o texto (relatório/README) com os desvios do §11 do planejamento
- [ ] T32 ⭐ Ensaio cronometrado da apresentação + checklist da véspera (§9.1)

## Registro de execução
| Data | Tarefa | Observação |
|---|---|---|
| 26/11/2026 | Planejamento | Análise do sistema-alvo, decisões D1–D12, plano e cronograma |
| 26/11/2026 | T01, T01b | Branch `feat/portas-8090-8091`: import do original, portas 8090/8091, nome `ecommerce.lab` (D14), §12 sobre a troca VM → netns. Backup do `.git` original em `../loja-eletronicos-git-original` |
| 26/11/2026 | T02, T03, T04, T13 | Esqueleto, scripts do netns e spike: netns alcança porta publicada; M0 com contador 0 e marcador vazando; M2 e M1 eficazes; `br_netfilter` ausente; UFW inativo; Docker 29.10.1 |
| 27/11/2026 | T05–T11 | Laboratório C0 no ar em ~21 s. Smoke a partir do netns: R1 200 + marcador do seed; R5 403 (também `;x=1`, `INTERNO`, `%69nterno`); 8090 e 80 *closed* (conn-refused); 443 *open*. Pendente T12 (navegador) |
| 28/11/2026 | T12 | Login no navegador falhava com 403 "Invalid CORS request". Corrigido com A6 (forward headers, só configuração). Origem estranha continua 403 . Validado pelo usuário: login, listagem, carrinho e compra OK |
| 28/11/2026 | T14, T15 | Overrides c1/m1/c2/c3/vproxy, `aplicar.sh`, firewall com comentário `lab-csi308:*`. Nginx com `resolver` do Docker (C4 = 502 imediato). Conferido pelo host: C0, C1, M1, C2, C3, C4, V-proxy como esperado. Conferência pelo netns: 12/12 conforme o gabarito; M0 com contador 0 e marcador vazando, M2 DROP filtered × REJECT closed, M3 com contador 0 (M1 já remove o DNAT) |
| 29/11/2026 | T16, T17–T20 | Verificador (coleta/regras/CLI) + 24 testes unitários OK. T16: bypass no R5; M0-ufw adiado; M2-mal-escopada e C3b descartados. Máquina reiniciada: lab e netns precisaram ser recriados (sem restart automático, de propósito) |
| 29/11/2026 | F3 (validação) | Verificador pelo netns nas 12 configurações: 12/12 iguais ao §6.2 (inclusive por requisito). M2 DROP é a mais lenta (5,6 s) |
| 29/11/2026 | T21–T23, T25 | Matriz oficial 12 × 3 (234 s): VP 21, VN 15, FP 0, FN 0; 180/180 requisitos iguais ao §6.2; estado real = tabela em 36/36. M0 com 0 pacotes em todas; M2 DROP 6, REJECT 2. Demo pronta (ensaio pendente, T32) |
| 30/11/2026 | T24 | Capturas OK: C0 só TLS (SNI visível), C1 marcador e token em texto claro, C2 senha fictícia no POST, M2 DROP 6 SYN sem resposta × REJECT RST em 70 µs. Troca tcpdump → dumpcap (AppArmor) e saída por stdout ($HOME 750) |
| 02/12/2026 | T25 (ajuste), T26–T27 | Demo ensaiada (6 min 31 s, tudo conforme); exibição com caminhos relativos e JSON via `jq`. Workflow do CI escrito (testes + laboratório com as 12 configurações N=1); `executar_matriz.sh` passa a sair ≠ 0 com FP/FN. §7, §9.1 e §9.2 atualizados. Pendente: push e execução no GitHub |
| 05/12/2026 | T26–T27 | CI verde no GitHub: matriz N=1 no runner com 12/12 conforme o gabarito (FP 0, FN 0), contadores iguais aos locais |
| 05/12/2026 | T31 | §11 reescrito (ambiente, sistema-alvo, regras/cenários, limitações, achados fora do escopo). README com objetivo, resultado, estrutura, requisitos e comandos |
| 07/12/2026 | T28, T29 | Matriz final 12 × 3 com o código final (209 s): resultado idêntico ao de 29/11 (FP 0, FN 0, 180/180, 36/36; M0 0, M2 DROP 6, REJECT 2). 6 prints do Wireshark em `docs/apresentacao/` (§17) |
