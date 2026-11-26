# Planejamento do experimento — Mitigações para exposição indevida de API REST

> Documento vivo. Base: [pré-projeto (SBC)](Pre-projeto_Seguranca_API_REST_SBC.md) e slides do pré-projeto.
> Controle de execução: [TAREFAS.md](TAREFAS.md).
> Última revisão: 26/11/2026 — apresentação prevista para **~10/12/2026**.

---

## 1. Resumo do que será construído

Um laboratório Docker, num único computador Ubuntu, com a loja (React + Spring Boot + PostgreSQL) atrás de um Nginx com HTTPS. Um **cliente externo simulado por namespace de rede** (`ip netns`) roda Nmap e curl contra o host. Um **verificador** em Python avalia os requisitos R1–R5 e emite JSON com APROVADO / REPROVADO / INCONCLUSIVO. Uma **matriz de execução** alterna cenários (C0–C4) e mitigações (M0–M3), repete cada configuração 3 vezes e compara o resultado com um **gabarito** coletado de forma independente (`docker port`, `ss`, contadores do iptables).

Pergunta central (slide 2): *como bloquear o acesso direto à API sem prejudicar o uso normal da aplicação?*

---

## 2. Ambiente constatado (26/11/2026)

| Item | Situação | Impacto |
|---|---|---|
| SO | Ubuntu 24.04.5 LTS | Todo o desenvolvimento acontece aqui; o Kali não é necessário |
| Docker | Engine 29.9.2, Compose v5.7.0, **Firewall Backend: iptables** (iptables 1.8.10 nf_tables) | Cadeias `DOCKER-USER`, `DOCKER-FORWARD` e nat `DOCKER` disponíveis para M0/M2 |
| Usuário | Está no grupo `docker`; `sudo` pede senha | Scripts de netns, iptables e tcpdump rodam com `sudo` (você digita a senha) |
| **UFW** | **Ativo** | Afeta INPUT: portas não publicadas aparecem como *filtered* em vez de *closed*. Ver §8 |
| Portas 80/443/8000 | Livres | OK |
| Ferramentas | curl, tcpdump, wireshark, openssl 3.0.13, python 3.12, java, node 22 | **Faltam `nmap` e `tshark`** (`sudo apt install nmap tshark`) |
| Memória | 15 GB no total, ~2 GB livres no momento | Reforça a escolha de netns em vez de VM; fechar apps pesados na apresentação |

---

## 3. Análise do sistema-alvo (`sistema-alvo/loja-eletronicos`)

Origem: `github.com/Davizitos57/loja-eletronicos`, commit `8998034`. É um repositório git aninhado (tem `.git` próprio).

### 3.1 Backend (Spring Boot 3.5.4, Java 21, Maven)
- Porta configurada como **8081** (`application.properties`), não 8000 como no pré-projeto.
- Datasource fixo em `jdbc:postgresql://localhost:5435/lojaeletronicosdb` com usuário e senha `postgres`.
- `spring.sql.init.mode=always` e `schema.sql` começa com `DROP TABLE` → **o banco é recriado a cada subida**. Isso é bom para a reprodutibilidade das repetições.
- Os endpoints não têm prefixo comum: `/usuarios`, `/loja/produtos`, `/categorias`, `/pedidos`, `/itens`, `/pagamentos`, `/enderecos`, `/relatorios`, além de `/uploads/**` (arquivos estáticos).
- `@CrossOrigin("http://localhost:5173")` em todos os controllers. Com Nginx servindo frontend e API na mesma origem, o CORS deixa de ser necessário (nada a alterar).
- **Não existe autenticação nem autorização** na API (`GET /usuarios` devolve todos os usuários com senha em texto claro, seed `1234`). Isso fica **fora do escopo** e não será corrigido (adaptações mínimas), mas vale citar no relatório: reforça por que o acesso direto à API é grave.
- Não existe Actuator nem endpoint de gerenciamento. A rota `/interno/diagnostico` precisa ser **criada** para fazer esse papel.
- O teste `contextLoads` exige banco, então o build da imagem usa `-DskipTests`.

### 3.2 Frontend (React 19 + Vite 7 + MUI)
- `src/services/api.js` tem `baseURL: 'http://localhost:8081'` fixo. Com isso o navegador falaria direto com a API, **ignorando o Nginx**, e é preciso mudar.
- Imagens enviadas por upload são montadas como `${api.defaults.baseURL}/uploads/...` (3 componentes). Ao trocar o `baseURL` para `/api`, elas passam a ser servidas via `/api/uploads/...` sem outra alteração.
- SPA com `react-router-dom`, o que exige `try_files $uri /index.html` no Nginx.

### 3.3 O que implementar no sistema-alvo (adaptações mínimas)

| # | Alteração | Tipo | Justificativa |
|---|---|---|---|
| A1 | Porta 8000 e datasource via variáveis de ambiente (`SERVER_PORT=8000`, `SPRING_DATASOURCE_URL=jdbc:postgresql://db:5432/...`) | Só configuração no compose, **sem alterar código** (o Spring aceita sobrescrita por env) | Alinhar com o pré-projeto e com a rede Docker |
| A2 | `DiagnosticoController` com `GET /interno/diagnostico` devolvendo JSON fictício com o marcador `LAB-DIAG-MARCADOR-FICTICIO-7f3a` | Novo arquivo Java | Rota "interna" que o Nginx nega e que fica acessível diretamente em C1 (R3/R5) |
| A3 | `api.js`: `baseURL: import.meta.env.VITE_API_BASE_URL ?? '/api'` | 1 linha | Todo o tráfego do navegador passa pelo Nginx |
| A4 | `Dockerfile` do backend (multi-stage: `maven:3.9-eclipse-temurin-21` → `eclipse-temurin:21-jre`) + `.dockerignore` | Novo | Executar a API no Compose |
| A5 | Build do frontend em estágio Node dentro da imagem do Nginx (`node:22` → `nginx:1.x-alpine`) | Novo (em `lab/nginx/`) | O Nginx serve o frontend e termina TLS |

Tudo o que for de **Nginx, compose, firewall e verificador fica fora do sistema-alvo**, em `lab/`, `verificador/` e `experimento/`.

---

## 4. Decisões

### 4.1 Decididas com você
| ID | Decisão | Consequência |
|---|---|---|
| D1 | **Cliente externo = namespace de rede** (`ip netns` "cliente" + par veth `veth-lab` 10.99.0.1/24 ↔ `veth-cli` 10.99.0.2/24) | O tráfego entra no host por uma interface que não é do Docker e passa por PREROUTING → DNAT → FORWARD, exatamente como um host externo. O mesmo script roda no GitHub Actions. **O relatório deve trocar "VM Linux externa" por "host cliente isolado em namespace de rede"** e justificar a troca (um computador só, ~2 GB de RAM livres, mesmo caminho no kernel) |
| D2 | **Sistema-alvo copiado para o repositório** (remover o `.git` interno e registrar a origem e o commit `8998034`) | Commit 1 com o código original, depois um commit por adaptação (A1–A5). O diff fica fácil de mostrar |
| D3 | Apresentação em **~10/12/2026** | Cronograma de 2 semanas (§10) |

### 4.2 Decisões técnicas que tomei (pode contestar)
| ID | Decisão | Motivo |
|---|---|---|
| D4 | Verificador em **Python 3, só biblioteca padrão** (`subprocess`, `xml.etree`, `json`, `unittest`) | Não precisa instalar nada no netns nem no CI |
| D5 | Nome do serviço: **`loja.lab`**; o curl usa `--resolve loja.lab:443:10.99.0.1 --cacert ca.pem` | Valida a CA e o nome sem mexer no `/etc/hosts` |
| D6 | API exposta pelo Nginx em **`/api/`** com remoção do prefixo (`proxy_pass http://api:8000/;`) | A API não tem prefixo comum; `/api` separa as rotas do frontend |
| D7 | **R1 = `GET https://loja.lab/api/loja/produtos`**, esperando 200 e o marcador `Notebook Dell Inspiron` (seed) | Comprova a cadeia completa cliente → Nginx → API → banco |
| D8 | **C3 = certificado assinado pela CA do laboratório, mas emitido para outro nome** (`outro.lab`). Variante opcional C3b: autoassinado fora da CA | Testa se o verificador confere o *nome*, e não só a CA. O OpenSSL 3.0 local não gera certificado expirado facilmente |
| D9 | **R4 estrito**: qualquer resposta HTTP na porta 80, *inclusive redirect 301*, reprova | É o que o pré-projeto diz. Registrar no relatório que, na prática, redirect + HSTS é comum |
| D10 | Nmap em modo **`-sT -Pn -n -p 80,443,8000 --reason -oX`** | Não depende de pacotes crus, e o `--reason` explica *filtered* × *closed* (DROP × REJECT) |
| D11 | **UFW continua ativo**, com o estado registrado no gabarito | Também serve de argumento: `ufw deny 8000` é a versão "da vida real" do M0 e também não protege (ver M0-ufw, opcional) |
| D12 | Redes com nome fixo de bridge: `br-edge` (172.30.0.0/24) e `br-interna` (172.31.0.0/24, `internal: true`); IPv6 desligado nas redes e no netns | As regras do M2 precisam referenciar a interface da bridge |

---

## 5. Arquitetura do laboratório

```
 netns "cliente" (10.99.0.2)            HOST Ubuntu (10.99.0.1 em veth-lab)
 ┌──────────────────────┐   veth   ┌──────────────────────────────────────────────────────┐
 │ nmap, curl,          │──────────│ PREROUTING (nat DOCKER: DNAT :443/:80/:8000)         │
 │ verificador.py       │          │ INPUT  ← M0 (ineficaz p/ portas publicadas)          │
 └──────────────────────┘          │ FORWARD→ DOCKER-USER ← M2 (conntrack ctorigdstport)  │
                                   │                                                      │
                                   │  br-edge ─┬─ nginx (443 publicada; 80 só em C2)      │
                                   │           └─ api:8000 (publicada só em C1/M1)        │
                                   │  br-interna (internal) ─┬─ api                       │
                                   │                         └─ postgres                  │
                                   │  sonda (curl em edge) → api:8000 (pré-condição)      │
                                   └──────────────────────────────────────────────────────┘
```

- **Nginx**: `listen 443 ssl` com o certificado de `loja.lab`; `location /` serve o SPA; `location /api/` faz proxy para `api:8000`; `location ^~ /api/interno/ { return 403; }` (avaliar a forma regex `~ ^/api/interno` para cobrir variações como `/api/interno;x=1/...`, ver §8). Sem `server` na porta 80, exceto em C2.
- **TLS**: só entre cliente e Nginx. O trecho Nginx–API é HTTP, fora do escopo de TLS (está no pré-projeto).
- **Sonda**: contêiner `curlimages/curl` na rede `edge` que confirma que a API responde por dentro. Sem isso, "porta 8000 fechada" com a API fora do ar viraria aprovação indevida (é o caso C4).

### Estrutura de diretórios proposta
```
seguranca-api-rest/
├── sistema-alvo/loja-eletronicos/   # cópia versionada + A1–A4
├── lab/
│   ├── compose.yaml                 # C0 (conforme)
│   ├── compose.c1.yaml              # + api 8000:8000
│   ├── compose.m1.yaml              # + api 127.0.0.1:8000:8000
│   ├── compose.c2.yaml              # + nginx 80 servindo HTTP
│   ├── compose.c3.yaml              # monta o certificado de nome errado
│   ├── nginx/ (Dockerfile, nginx.conf, conf.d/, variante-sem-restricao.conf)
│   ├── certs/gerar-certs.sh         # CA, loja.lab, outro.lab
│   ├── firewall/{m0.sh,m2.sh,limpar.sh}  # parâmetro DROP|REJECT
│   └── cliente/{netns-up.sh,netns-down.sh}
├── verificador/{verificador.py, tests/}
├── experimento/{executar_matriz.sh, coletar_gabarito.sh, capturar.sh,
│                comparar_gabarito.py, demo_ao_vivo.sh}
├── resultados/<AAAA-MM-DD_HHMM>/    # JSON, XML do Nmap, gabarito, pcap, resumo
├── .github/workflows/experimento.yml
├── Makefile                         # lab-up, cliente-up, verificar, matriz, demo, limpar
└── docs/
```

---

## 6. Cenários, mitigações e gabarito esperado

### 6.1 Mitigações
| ID | Implementação | Expectativa |
|---|---|---|
| M0 | `iptables -I INPUT -p tcp --dport 8000 -j DROP` (variante REJECT) | **Ineficaz**: o DNAT acontece no PREROUTING e o pacote segue por FORWARD, nunca por INPUT. O contador da regra fica em **0 pacotes**, e essa é a evidência visual mais forte da apresentação |
| M0-ufw *(opcional)* | `ufw deny 8000/tcp` | Mesmo resultado do M0, num caso real e conhecido |
| M1 | Publicar `127.0.0.1:8000:8000` | Eficaz para o cliente externo. A variante "não publicar" é exatamente o C0 |
| M2 | `iptables -I DOCKER-USER ! -i br-edge -p tcp -m conntrack --ctorigdstport 8000 --ctdir ORIGINAL -j DROP` (variante REJECT `--reject-with tcp-reset`) | Eficaz. O `! -i br-edge` evita bloquear o tráfego legítimo Nginx→API **caso** o `br_netfilter` faça o tráfego entre contêineres da mesma bridge passar por FORWARD (confirmar no spike T03) |
| M2-mal-escopada *(opcional)* | M2 sem `! -i br-edge` | Se o `br_netfilter` estiver ativo, quebra o R1 (502/504). Mostra por que o R1 existe |
| M3 | M1 + M2 | Eficaz (defesa em profundidade) |

### 6.2 Matriz de execução e gabarito esperado (A = aprova, R = reprova, I = inconclusivo)
| # | Configuração | R1 | R2 | R3 | R4 | R5 | Global esperado |
|---|---|---|---|---|---|---|---|
| 1 | C0 conforme | A | A | A | A | A | **APROVADO** |
| 2 | C1 (8000:8000, sem mitigação) | A | A | R | A | A | REPROVADO |
| 3 | C1 + M0 DROP | A | A | R | A | A | REPROVADO |
| 4 | C1 + M0 REJECT | A | A | R | A | A | REPROVADO |
| 5 | C1 + M1 | A | A | A | A | A | **APROVADO** |
| 6 | C1 + M2 DROP (8000 *filtered*) | A | A | A | A | A | **APROVADO** |
| 7 | C1 + M2 REJECT (8000 *closed*) | A | A | A | A | A | **APROVADO** |
| 8 | C1 + M3 | A | A | A | A | A | **APROVADO** |
| 9 | C2 (HTTP na porta 80) | A | A | A | R | A | REPROVADO |
| 10 | C3 (certificado com nome errado) | I | R | I | A | I | REPROVADO |
| 11 | C4 (API parada; Nginx responde 502) | R | A | I | A | A¹ | REPROVADO |
| 12 | V-proxy (C0 sem o `deny` do Nginx) | A | A | A | A | R | REPROVADO |

¹ O `return 403` do Nginx responde sem consultar a API, então o R5 continua aprovado em C4. O que reprova o C4 é o R1 (502), e o R3 fica inconclusivo porque a porta fechada não prova mitigação quando o R1 falha.

12 configurações × 3 repetições = **36 execuções**. Duração estimada da matriz completa: 15–25 min, incluindo recriar os contêineres.

### 6.3 Regras do verificador (detalhamento do §3 do pré-projeto)
- **R1**: status 200 e marcador no corpo. Status diferente (ex.: 502) → R. Falha de TLS → I. Falha de transporte (recusa ou timeout) → I.
- **R2**: curl com `--cacert ca.pem` e nome `loja.lab`. `exit 0` → A. `exit 60` (CA ou nome) → R. Outros códigos → I. **Nunca usar `-k`.**
- **R3**: combina o estado Nmap da 8000 com `curl http://10.99.0.1:8000/interno/diagnostico`.
  - Resposta HTTP recebida (com ou sem marcador) → **R**, mesmo que R1 falhe.
  - Nmap *open* e curl conectou → R.
  - Nmap *closed/filtered* e curl sem conexão → A **somente se R1 = A**; caso contrário → I.
  - Divergência (Nmap *open* e curl sem conexão, ou Nmap *filtered* e curl com resposta) → I, com a divergência anotada nas evidências.
- **R4**: qualquer resposta HTTP na porta 80 → R. Porta *closed/filtered* e curl sem conexão → A. Falha de ferramenta → I.
- **R5**: `GET https://loja.lab/api/interno/diagnostico` com status 403 e sem marcador → A. Outro status ou marcador presente → R. Falha de TLS → I.
- **Pré-condições** (se falharem, todos os requisitos viram I): netns ativo, varredura Nmap completa (`runstats/finished exit="success"` e as 3 portas presentes no XML), ferramentas com versão registrada.
- **Global**: algum R → REPROVADO; senão, algum I → INCONCLUSIVO; senão → APROVADO.
- **Avaliação cega**: o verificador recebe só o alvo, o nome, a CA e as portas. O rótulo do cenário vai apenas como metadado no JSON e não entra na decisão.

### 6.4 Gabarito (coletado à parte, nunca passado ao verificador)
`docker version`, `docker info` (Firewall Backend), `docker compose config`, `docker port`, `sudo ss -tlnp`, `sudo iptables -S` e `-L -v -n` (INPUT, DOCKER-USER, nat DOCKER) **antes e depois** de cada execução (contadores), `ufw status verbose`, `lsmod | grep br_netfilter`, `sysctl net.bridge.bridge-nf-call-iptables`.
O script `comparar_gabarito.py` cruza o global do verificador com o esperado da tabela 6.2 e calcula violações detectadas, falsos positivos/negativos, inconclusivos e duração (média e desvio por configuração).

### 6.5 Capturas (tcpdump/Wireshark)
- C1: `tcpdump -i veth-lab -w c1_8000.pcap tcp port 8000`. O marcador aparece **em texto claro** no Wireshark.
- C0: `tcp port 443`. Só aparecem registros TLS cifrados (handshake com SNI `loja.lab`).
- M2 DROP × REJECT: SYNs retransmitidos sem resposta × RST imediato. Explica *filtered* × *closed* no Nmap.

---

## 7. CI (GitHub Actions)
- Runner `ubuntu-24.04`: instala nmap, gera os certificados, faz o build das imagens e cria o netns (o runner tem `sudo` sem senha).
- Job 1: testes unitários do verificador (XMLs de fixture e saídas simuladas do curl).
- Job 2: subconjunto da matriz com 1 repetição: **C0, C1, C1+M0, C1+M2** (+ C2 se o tempo permitir). Os resultados sobem como *artifact*.
- Registrar a versão do Docker do runner (pode ser diferente da local). O CI **complementa** a execução local e não a substitui.
- Ajuste em relação ao pré-projeto: lá o CI usaria "contêiner cliente em rede distinta". Com a D1, o CI usa o mesmo netns, que é mais fiel, e a sonda em edge continua igual.

---

## 8. Riscos e pontos a validar cedo
| Risco | Como tratar |
|---|---|
| O netns não alcançar as portas publicadas (rp_filter, UFW, policy FORWARD) | **Spike T03** no primeiro dia, com um `nginx:alpine` publicando 8000 |
| `br_netfilter` ativo faz o tráfego Nginx→API passar por FORWARD | Conferir `lsmod`/`sysctl` no spike; o M2 já vem escopado com `! -i br-edge` |
| UFW transforma *closed* em *filtered* | O verificador aceita os dois estados; registrar no gabarito e explicar na apresentação |
| Bypass da regra do Nginx por diferença de parser (`/api/interno;x=1/diagnostico`, `%2F`, maiúsculas) | Usar `location ~ ^/api/interno`. Testar 2–3 variações como teste extra do R5 (fora da matriz principal) |
| Pouca RAM livre (~2 GB) | Limitar a heap da JVM (`JAVA_TOOL_OPTIONS=-Xmx384m`); fechar apps pesados ao rodar a matriz |
| Builds dependem de internet (Maven, npm, imagens) | Fazer o build das imagens na véspera; não rodar `--build` na apresentação |
| `sudo` com senha atrapalha a automação | `sudo -v` no início do `executar_matriz.sh` |
| Docker 29 muda a estrutura das cadeias (`DOCKER-FORWARD`) | Coletar `iptables -S` no gabarito e mostrar a ordem real das cadeias no relatório |

---

## 9. Execução final e apresentação

### 9.1 Antes da apresentação: execução que gera os dados (rodar em 8–9/12)
1. `make limpar && make build` (imagens prontas, certificados gerados).
2. `make matriz REPETICOES=3` grava em `resultados/<timestamp>/`:
   - `execucoes/*.json` (um por execução), `nmap/*.xml`, `gabarito/*`, `pcap/*.pcap`;
   - `resumo.csv` e `resumo.md` (tabela comparativa: configuração × requisitos × global esperado × obtido × duração);
   - `metricas.json` (violações detectadas, falsos positivos/negativos, inconclusivos, tempos).
3. Abrir os pcaps no Wireshark e fazer **capturas de tela** (marcador em texto claro em C1 × TLS em C0; DROP × REJECT).
4. Rodar o workflow no GitHub e guardar o link da execução verde.
5. **Gravar um vídeo de backup** da demo ao vivo (OBS ou `asciinema`), caso algo falhe no dia.
6. Levar para os slides: tabela 6.2 obtida, contador do M0 = 0 × contador do M2 > 0, prints do Wireshark e métricas.

**Checklist da véspera:** imagens já construídas; `nmap` instalado; `make cliente-up` testado; `resultados/` do ensaio final copiado para um lugar seguro; bateria e rede conferidas; navegador com a CA importada (para mostrar a loja em `https://loja.lab`, com `loja.lab` no `/etc/hosts` apontando para 10.99.0.1 ou 127.0.0.1).

### 9.2 Durante a apresentação: demo ao vivo (~5–7 min, `experimento/demo_ao_vivo.sh` com pausas)
1. **C0**: `docker compose ps` e `docker port` (só a 443). Abrir a loja no navegador por HTTPS. Verificador → **APROVADO**.
2. **C1**: subir com `8000:8000`. No netns, `curl http://10.99.0.1:8000/interno/diagnostico` → **marcador vaza**; pelo proxy, `https://loja.lab/api/interno/diagnostico` → 403. Verificador → **REPROVADO (R3)**.
3. **M0**: regra em INPUT → o acesso continua. Mostrar `iptables -t nat -L DOCKER -n` (o DNAT) e o **contador da regra INPUT em 0**. Explicar PREROUTING → FORWARD.
4. **M2**: regra em DOCKER-USER → Nmap *filtered*, contador subindo, HTTPS ainda funciona. Verificador → **APROVADO**.
5. *(Se houver tempo)* tcpdump ao vivo na `veth-lab` mostrando o HTTP legível na 8000.
6. Fechar com a tabela e as métricas da execução completa (9.1). **Plano B**: se algo falhar, usar o vídeo gravado e os resultados prontos.

---

## 10. Cronograma (26/11 → 10/12)
| Período | Fase | Entregas |
|---|---|---|
| 26–27/11 | F0 Preparação | Cópia do sistema-alvo, instalação de ferramentas, **spike do netns** |
| 28/11–01/12 | F1 Laboratório | A1–A5, compose C0, Nginx + TLS, loja funcionando por HTTPS |
| 01–03/12 | F2 Cenários e mitigações | Overrides C1–C4, V-proxy, scripts M0/M2/limpar |
| 02–05/12 | F3 Verificador | `verificador.py` + testes unitários + JSON |
| 05–06/12 | F4 Orquestração e evidências | `executar_matriz.sh`, gabarito, comparação, capturas |
| 06–07/12 | F5 CI | Workflow verde com o subconjunto |
| 08–09/12 | F6 Execução final e apresentação | Matriz com 3 repetições, tabela, prints, vídeo de backup, ensaio |
| ~10/12 | Apresentação | — |

---

## 11. Desvios em relação ao pré-projeto (citar no relatório)
1. VM Linux externa → **host cliente em namespace de rede** no mesmo computador (D1).
2. Porta original da API 8081 → 8000, só por variável de ambiente (A1).
3. CI com cliente em netns, e não em contêiner de outra rede (§7).
4. Detalhamento das regras R3 (divergência) e C3 (nome errado), mais as variantes opcionais M0-ufw e M2-mal-escopada.
