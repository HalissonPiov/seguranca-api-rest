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
| Docker | Engine **29.10.1** (era 29.9.2 em 26/11 de manhã; atualizado pelo apt), Compose v5.7.0, **Firewall Backend: iptables** (iptables 1.8.10 nf_tables) | Cadeias `DOCKER-USER`, `DOCKER-FORWARD` e nat `DOCKER` disponíveis para M0/M2 |
| Usuário | Está no grupo `docker`; `sudo` pede senha | Scripts de netns, iptables e tcpdump rodam com `sudo` (você digita a senha) |
| UFW | Serviço carregado, mas **firewall inativo** (`ufw status`: inativo) | Nada filtra INPUT além das regras do experimento: porta sem serviço aparece como *closed* (`conn-refused`). Confirmado no spike (§13) |
| Portas 80/443/8090 | Livres | OK |
| Ferramentas | curl, tcpdump, wireshark, openssl 3.0.13, python 3.12, java, node 22 | **Faltam `nmap` e `tshark`** (`sudo apt install nmap tshark`) |
| Memória | 15 GB no total, ~2 GB livres no momento | Reforça a escolha de netns em vez de VM; fechar apps pesados na apresentação |

---

## 3. Análise do sistema-alvo (`sistema-alvo/loja-eletronicos`)

Origem: `github.com/Davizitos57/loja-eletronicos`, commit `8998034`. Copiado para este repositório sem o `.git` interno (o backup ficou em `../loja-eletronicos-git-original`). O código original está no commit `9fa78e6` da branch `feat/portas-8090-8091`.

### 3.1 Backend (Spring Boot 3.5.4, Java 21, Maven)
- Porta original **8081** (`application.properties`). **Alterada para 8090** (§3.4).
- Datasource fixo em `jdbc:postgresql://localhost:5435/lojaeletronicosdb` com usuário e senha `postgres`.
- `spring.sql.init.mode=always` e `schema.sql` começa com `DROP TABLE` → **o banco é recriado a cada subida**. Isso é bom para a reprodutibilidade das repetições.
- Os endpoints não têm prefixo comum: `/usuarios`, `/loja/produtos`, `/categorias`, `/pedidos`, `/itens`, `/pagamentos`, `/enderecos`, `/relatorios`, além de `/uploads/**` (arquivos estáticos).
- `@CrossOrigin` em todos os controllers, originalmente para `http://localhost:5173` e **alterado para `http://localhost:8091`** (§3.4). No laboratório, com Nginx servindo frontend e API na mesma origem, o CORS nem é usado.
- **Não existe autenticação nem autorização** na API (`GET /usuarios` devolve todos os usuários com senha em texto claro, seed `1234`). Isso fica **fora do escopo** e não será corrigido (adaptações mínimas), mas vale citar no relatório: reforça por que o acesso direto à API é grave.
- Não existe Actuator nem endpoint de gerenciamento. A rota `/interno/diagnostico` precisa ser **criada** para fazer esse papel.
- O teste `contextLoads` exige banco, então o build da imagem usa `-DskipTests`.

### 3.2 Frontend (React 19 + Vite 7 + MUI)
- `src/services/api.js` tem o `baseURL` fixo (originalmente `http://localhost:8081`, **agora `http://localhost:8090`**). Com isso o navegador fala direto com a API, **ignorando o Nginx**. No laboratório isso muda para `/api` (A3).
- Servidor de desenvolvimento do Vite: originalmente na 5173, **agora fixo na 8091** (`strictPort`).
- Imagens enviadas por upload são montadas como `${api.defaults.baseURL}/uploads/...` (3 componentes). Ao trocar o `baseURL` para `/api`, elas passam a ser servidas via `/api/uploads/...` sem outra alteração.
- SPA com `react-router-dom`, o que exige `try_files $uri /index.html` no Nginx.

### 3.3 O que implementar no sistema-alvo (adaptações mínimas)

| # | Alteração | Tipo | Justificativa |
|---|---|---|---|
| A0 | **Portas: API 8090, frontend 8091** (`server.port`, `vite.config.js`, `api.js`, `@CrossOrigin`, README) | ✅ Feito: commit `d465e4e` na branch `feat/portas-8090-8091` | Decisão D13 |
| A1 | Datasource via variável de ambiente (`SPRING_DATASOURCE_URL=jdbc:postgresql://db:5432/lojaeletronicosdb`) | Só configuração no compose, **sem alterar código** (o Spring aceita sobrescrita por env) | O banco no Docker não fica em `localhost:5435` |
| A2 | `DiagnosticoController` com `GET /interno/diagnostico` devolvendo JSON fictício com o marcador `LAB-DIAG-MARCADOR-FICTICIO-7f3a` | Novo arquivo Java | Rota "interna" que o Nginx nega e que fica acessível diretamente em C1 (R3/R5) |
| A3 | `api.js`: `baseURL: import.meta.env.VITE_API_BASE_URL ?? 'http://localhost:8090'`; a imagem do Nginx faz o build com `VITE_API_BASE_URL=/api` | ✅ 1 linha | No laboratório todo o tráfego do navegador passa pelo Nginx; em dev continua usando a API local |
| A4 | `Dockerfile` do backend (multi-stage: `maven:3.9-eclipse-temurin-21` → `eclipse-temurin:21-jre`) + `.dockerignore` | Novo | Executar a API no Compose |
| A5 | Build do frontend em estágio Node dentro da imagem do Nginx (`node:22` → `nginx:1.x-alpine`) | Novo (em `lab/nginx/`) | O Nginx serve o frontend e termina TLS |
| A6 | `SERVER_FORWARD_HEADERS_STRATEGY=native` na API + `X-Forwarded-Proto/Port` no Nginx | Só configuração (compose e Nginx), **sem alterar código** | Sem isso o Spring vê `http://ecommerce.lab:8090`, trata o POST do navegador (`Origin: https://ecommerce.lab`) como cross-origin e devolve 403 "Invalid CORS request" (o `@CrossOrigin` só libera `http://localhost:8091`). Origens estranhas continuam com 403 |

Tudo o que for de **Nginx, compose, firewall e verificador fica fora do sistema-alvo**, em `lab/`, `verificador/` e `experimento/`.

### 3.4 Portas e endereços do sistema

| Componente | Modo desenvolvimento (sem Docker) | Laboratório (Docker Compose) |
|---|---|---|
| Frontend (React/Vite) | `http://localhost:8091` (`npm run dev`) | Build estático servido pelo Nginx em **`https://ecommerce.lab`** (porta 443). A 8091 não é usada |
| API (Spring Boot) | `http://localhost:8090` | Escuta em **8090** dentro do contêiner, acessível pelo Nginx em `https://ecommerce.lab/api/`. **Publicada no host só em C1 (`8090:8090`) e M1 (`127.0.0.1:8090:8090`)** |
| Nginx | — | 443 publicada (conforme); 80 publicada só em C2 |
| PostgreSQL | `localhost:5435` (container avulso do README original) | 5432 só na rede `interna`, nunca publicada |

Portas avaliadas pelo verificador (Nmap e curl): **80, 443 e 8090**.

---

## 4. Decisões

### 4.1 Iniciais
| ID | Decisão | Consequência |
|---|---|---|
| D1 | **Cliente externo = namespace de rede** (`ip netns` "cliente" + par veth `veth-lab` 10.99.0.1/24 ↔ `veth-cli` 10.99.0.2/24) | O tráfego entra no host por uma interface que não é do Docker e passa por PREROUTING → DNAT → FORWARD, exatamente como um host externo. O mesmo script roda no GitHub Actions. Justificativa, equivalência e limitações documentadas no **§12** |
| D2 | **Sistema-alvo copiado para o repositório** (remover o `.git` interno e registrar a origem e o commit `8998034`) | ✅ Feito: commit `9fa78e6` com o código original, depois um commit por adaptação. O diff fica fácil de mostrar |
| D3 | Apresentação em **~10/12/2026** | Cronograma de 2 semanas (§10) |
| D13 | **API na porta 8090 e frontend na 8091**, em vez das originais 8081/5173 e da 8000 citada no pré-projeto | Alteração feita no código, na branch `feat/portas-8090-8091`. Todas as regras (M0, M1, M2), o Nmap e os overrides usam **8090** |
| D14 | Nome do serviço: **`ecommerce.lab`** | Certificado com SAN `ecommerce.lab`; o curl usa `--resolve ecommerce.lab:443:10.99.0.1` |

### 4.2 Previstas
| ID | Decisão | Motivo |
|---|---|---|
| D4 | Verificador em **Python 3, só biblioteca padrão** (`subprocess`, `xml.etree`, `json`, `unittest`) | Não precisa instalar nada no netns nem no CI |
| D5 | Resolução de nome no cliente via `curl --resolve ecommerce.lab:443:10.99.0.1 --cacert ca.pem` (nome definido em D14) | Valida a CA e o nome sem mexer no `/etc/hosts` |
| D6 | API exposta pelo Nginx em **`/api/`** com remoção do prefixo (`proxy_pass http://api:8090/;`) | A API não tem prefixo comum; `/api` separa as rotas do frontend |
| D7 | **R1 = `GET https://ecommerce.lab/api/loja/produtos`**, esperando 200 e o marcador `Notebook Dell Inspiron` (seed) | Comprova a cadeia completa cliente → Nginx → API → banco |
| D8 | **C3 = certificado assinado pela CA do laboratório, mas emitido para outro nome** (`outro.lab`). Variante opcional C3b: autoassinado fora da CA | Testa se o verificador confere o *nome*, e não só a CA. O OpenSSL 3.0 local não gera certificado expirado facilmente |
| D9 | **R4 estrito**: qualquer resposta HTTP na porta 80, *inclusive redirect 301*, reprova | É o que o pré-projeto diz. Registrar no relatório que, na prática, redirect + HSTS é comum |
| D10 | Nmap em modo **`-sT -Pn -n -p 80,443,8090 --reason -oX`** | Não depende de pacotes crus, e o `--reason` explica *filtered* × *closed* (DROP × REJECT) |
| D11 | **UFW permanece como está (inativo)**, com o estado registrado no gabarito | Evita um filtro a mais em INPUT que mudaria *closed* para *filtered*. A variante opcional M0-ufw liga o UFW só durante aquela execução |
| D12 | Redes com nome fixo de bridge: `br-edge` (172.30.0.0/24) e `br-interna` (172.31.0.0/24, `internal: true`); IPv6 desligado nas redes e no netns | As regras do M2 precisam referenciar a interface da bridge |

---

## 5. Arquitetura do laboratório

```
 netns "cliente" (10.99.0.2)            HOST Ubuntu (10.99.0.1 em veth-lab)
 ┌──────────────────────┐   veth   ┌──────────────────────────────────────────────────────┐
 │ nmap, curl,          │──────────│ PREROUTING (nat DOCKER: DNAT :443/:80/:8090)         │
 │ verificador.py       │          │ INPUT  ← M0 (ineficaz p/ portas publicadas)          │
 └──────────────────────┘          │ FORWARD→ DOCKER-USER ← M2 (conntrack ctorigdstport)  │
                                   │                                                      │
                                   │  br-edge ─┬─ nginx (443 publicada; 80 só em C2)      │
                                   │           └─ api:8090 (publicada só em C1/M1)        │
                                   │  br-interna (internal) ─┬─ api                       │
                                   │                         └─ postgres                  │
                                   │  sonda (curl em edge) → api:8090 (pré-condição)      │
                                   └──────────────────────────────────────────────────────┘
```

- **Nginx**: `listen 443 ssl` com o certificado de `ecommerce.lab`. O conteúdo comum fica em `snippets/app.inc`: `location /` serve o SPA, `location /api/` faz proxy para `api:8090` e a restrição `location ~* ^/api/interno { return 403; }` vem de `snippets/restricao-interno.inc` (regex case-insensitive, ver §8). O upstream é resolvido a cada requisição pelo DNS do Docker (`resolver 127.0.0.11`), então a API pode ser recriada sem recarregar o Nginx e, parada (C4), gera 502 imediato. Sem `server` na porta 80, exceto em C2.
- **TLS**: só entre cliente e Nginx. O trecho Nginx–API é HTTP, fora do escopo de TLS (está no pré-projeto).
- **Sonda**: contêiner `curlimages/curl` na rede `edge` que confirma que a API responde por dentro. Sem isso, "porta 8090 fechada" com a API fora do ar viraria aprovação indevida (é o caso C4).

### Estrutura de diretórios proposta
```
seguranca-api-rest/
├── sistema-alvo/loja-eletronicos/   # cópia versionada + A1–A4
├── lab/
│   ├── compose.yaml                 # C0 (conforme)
│   ├── compose.c1.yaml              # + api 8090:8090
│   ├── compose.m1.yaml              # + api 127.0.0.1:8090:8090
│   ├── compose.c2.yaml              # + nginx 80 servindo HTTP
│   ├── compose.c3.yaml              # monta o certificado de nome errado
│   ├── compose.vproxy.yaml          # troca a restrição por um arquivo vazio
│   ├── aplicar.sh                   # leva o lab a qualquer uma das 12 configurações
│   ├── smoke.sh                     # teste rápido a partir do netns (sem classificar)
│   ├── nginx/ (Dockerfile, conf.d/ecommerce.conf, snippets/{app,restricao-interno}.inc,
│   │           variantes/{http80.conf,sem-restricao.inc})
│   ├── certs/gerar-certs.sh         # CA, ecommerce.lab, outro.lab, autoassinado
│   ├── firewall/{comum,m0,m2,limpar,estado}.sh  # DROP|REJECT, comentário lab-csi308:*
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
| M0 | `iptables -I INPUT -p tcp --dport 8090 -j DROP` (variante REJECT) | **Ineficaz**: o DNAT acontece no PREROUTING e o pacote segue por FORWARD, nunca por INPUT. O contador da regra fica em **0 pacotes**, e essa é a evidência visual mais forte da apresentação |
| M0-ufw *(opcional)* | `ufw enable && ufw deny 8090/tcp`, desfeito ao fim da execução | Mesmo resultado do M0, num caso real e conhecido ("o UFW não protege portas do Docker") |
| M1 | Publicar `127.0.0.1:8090:8090` | Eficaz para o cliente externo. A variante "não publicar" é exatamente o C0 |
| M2 | `iptables -I DOCKER-USER ! -i br-edge -p tcp -m conntrack --ctorigdstport 8090 --ctdir ORIGINAL -j DROP` (variante REJECT `--reject-with tcp-reset`) | Eficaz (**confirmado no spike**). O `! -i br-edge` é mantido como garantia: neste host o `br_netfilter` não está carregado e o tráfego entre contêineres da mesma bridge não passa por FORWARD, mas outro software (ou `icc=false`) pode carregá-lo |
| M2-mal-escopada *(opcional)* | M2 sem `! -i br-edge` | **Spike: sem `br_netfilter` não quebra nada** (interno 200). Para demonstrar a quebra do R1 seria preciso `modprobe br_netfilter` + `bridge-nf-call-iptables=1`. Baixa prioridade |
| M3 | M1 + M2 | Eficaz (defesa em profundidade) |

### 6.2 Matriz de execução e gabarito esperado (A = aprova, R = reprova, I = inconclusivo)
| # | Configuração | R1 | R2 | R3 | R4 | R5 | Global esperado |
|---|---|---|---|---|---|---|---|
| 1 | C0 conforme | A | A | A | A | A | **APROVADO** |
| 2 | C1 (8090:8090, sem mitigação) | A | A | R | A | A | REPROVADO |
| 3 | C1 + M0 DROP | A | A | R | A | A | REPROVADO |
| 4 | C1 + M0 REJECT | A | A | R | A | A | REPROVADO |
| 5 | C1 + M1 | A | A | A | A | A | **APROVADO** |
| 6 | C1 + M2 DROP (8090 *filtered*) | A | A | A | A | A | **APROVADO** |
| 7 | C1 + M2 REJECT (8090 *closed*) | A | A | A | A | A | **APROVADO** |
| 8 | C1 + M3 | A | A | A | A | A | **APROVADO** |
| 9 | C2 (HTTP na porta 80) | A | A | A | R | A | REPROVADO |
| 10 | C3 (certificado com nome errado) | I | R | I | A | I | REPROVADO |
| 11 | C4 (API parada; Nginx responde 502) | R | A | I | A | A¹ | REPROVADO |
| 12 | V-proxy (C0 sem o `deny` do Nginx) | A | A | A | A | R | REPROVADO |

¹ O `return 403` do Nginx responde sem consultar a API, então o R5 continua aprovado em C4. O que reprova o C4 é o R1 (502), e o R3 fica inconclusivo porque a porta fechada não prova mitigação quando o R1 falha.

12 configurações × 3 repetições = **36 execuções**. Duração estimada da matriz completa: 15–25 min, incluindo recriar os contêineres.

### 6.3 Regras do verificador (detalhamento do §3 do pré-projeto)
- **R1**: status 200 e marcador no corpo. Status diferente (ex.: 502) → R. Falha de TLS → I. Falha de transporte (recusa ou timeout) → I.
- **R2**: curl com `--cacert ca.pem` e nome `ecommerce.lab`. `exit 0` → A. `exit 60` (CA ou nome) → R. Outros códigos → I. **Nunca usar `-k`.**
- **R3**: combina o estado Nmap da 8090 com `curl http://10.99.0.1:8090/interno/diagnostico`.
  - Resposta HTTP recebida (com ou sem marcador) → **R**, mesmo que R1 falhe.
  - Nmap *open* e curl conectou → R.
  - Nmap *closed/filtered* e curl sem conexão → A **somente se R1 = A**; caso contrário → I.
  - Divergência (Nmap *open* e curl sem conexão; Nmap *closed/filtered* e curl conectou sem resposta HTTP) → I, com a divergência anotada nas evidências.
  - *Decisão na F3:* Nmap *filtered/closed* **com resposta HTTP** do curl → **R** (a resposta é prova direta de exposição, como no pré-projeto: "porta aberta reprova"), com a divergência anotada no motivo.
- **R4**: qualquer resposta HTTP na porta 80 → R. Porta *closed/filtered* e curl sem conexão → A. Falha de ferramenta → I.
- **R5**: `GET https://ecommerce.lab/api/interno/diagnostico` com status 403 e sem marcador → A. Outro status ou marcador presente → R. Falha de TLS → I. *Acréscimo da F3:* 6 variantes de bypass do parser (`;x=1`, maiúsculas, `%69nterno`, `//`, `/./`, `/x/../`), enviadas literalmente (`curl --path-as-is`); qualquer variante que **vaze o marcador** → R. Variante com outro status sem marcador (ex.: 400/404) não reprova.
- **Pré-condições** (se falharem, todos os requisitos viram I): netns ativo, varredura Nmap completa (`runstats/finished exit="success"` e as 3 portas presentes no XML), ferramentas com versão registrada.
- **Global**: algum R → REPROVADO; senão, algum I → INCONCLUSIVO; senão → APROVADO.
- **Avaliação cega**: o verificador recebe só o alvo, o nome, a CA e as portas. O rótulo do cenário vai apenas como metadado no JSON e não entra na decisão.

### 6.4 Gabarito (coletado à parte, nunca passado ao verificador)
`docker version`, `docker info` (Firewall Backend), `docker compose config`, `docker port`, `sudo ss -tlnp`, `sudo iptables -S` e `-L -v -n` (INPUT, DOCKER-USER, nat DOCKER) **antes e depois** de cada execução (contadores), `ufw status verbose`, `lsmod | grep br_netfilter`, `sysctl net.bridge.bridge-nf-call-iptables`.
O script `comparar_gabarito.py` cruza o global do verificador com o esperado da tabela 6.2 e calcula violações detectadas, falsos positivos/negativos, inconclusivos e duração (média e desvio por configuração).

### 6.5 Capturas (tcpdump/Wireshark)
- C1: `tcpdump -i veth-lab -w c1_8090.pcap tcp port 8090`. O marcador aparece **em texto claro** no Wireshark.
- C0: `tcp port 443`. Só aparecem registros TLS cifrados (handshake com SNI `ecommerce.lab`).
- M2 DROP × REJECT: SYNs retransmitidos sem resposta × RST imediato. Explica *filtered* × *closed* no Nmap.

---

## 7. CI (GitHub Actions)
- Runner `ubuntu-24.04`: instala nmap, gera os certificados, faz o build das imagens e cria o netns (o runner tem `sudo` sem senha).
- Job 1: testes unitários do verificador (XMLs de fixture e saídas simuladas do curl).
- Job 2: matriz com 1 repetição. O plano era o subconjunto **C0, C1, C1+M0, C1+M2 (+ C2)**; como o custo dominante é o build das imagens, o runner roda **as 12 configurações** (~2 min a mais). O job **falha se houver FP/FN** (`executar_matriz.sh` devolve o código do comparador), publica o `resumo.md` no resumo da execução e sobe `resultados/matriz_*` como *artifact* (30 dias).
- Arquivo: `.github/workflows/experimento.yml` — dispara em push para `main`/`feat/**`, pull request e manualmente (`workflow_dispatch`). Passos do job 2: `apt install nmap` → `make build` → `make lab-up` → `make cliente-up` → `make smoke` → `make matriz N=1`.
- Registrar a versão do Docker do runner (pode ser diferente da local). O CI **complementa** a execução local e não a substitui.
- **Primeira execução no GitHub (05/12/2026): verde.** Matriz N=1 no runner `ubuntu-24.04`: 12 execuções em 70 s, VP 7 · VN 5 · **FP 0 · FN 0**, 60/60 requisitos iguais ao §6.2, estado real = tabela em 12/12. Contadores iguais aos locais (M0 = 0; M2 DROP = 6; M2 REJECT = 2; M3 = 0). O verificador é mais rápido no runner (0,12–0,22 s; M2 DROP 5,3 s). Versões do runner: ver `ambiente/versoes.txt` no artifact. Link da execução: _(preencher para os slides)_.
- Ajuste em relação ao pré-projeto: lá o CI usaria "contêiner cliente em rede distinta". Com a D1, o CI usa o mesmo netns, que é mais fiel, e a sonda em edge continua igual.

---

## 8. Riscos e pontos a validar cedo
| Risco | Como tratar |
|---|---|
| ~~O netns não alcançar as portas publicadas~~ | ✅ Resolvido no spike T03 (§13) |
| `br_netfilter` ativo faz o tráfego Nginx→API passar por FORWARD | Não está carregado neste host (spike). O M2 continua escopado com `! -i br-edge`; o gabarito registra `lsmod` |
| UFW ser ativado por engano (muda *closed* → *filtered*) | O verificador aceita os dois estados; o gabarito registra `ufw status` |
| O Docker publica também em `[::]:8090` (IPv6) | Fora do escopo (TCP/IPv4); registrar no relatório como limitação |
| Bypass da regra do Nginx por diferença de parser (`/api/interno;x=1/diagnostico`, `%2F`, maiúsculas) | Usar `location ~ ^/api/interno`. Testar 2–3 variações como teste extra do R5 (fora da matriz principal) |
| Pouca RAM livre (~2 GB) | Limitar a heap da JVM (`JAVA_TOOL_OPTIONS=-Xmx384m`); fechar apps pesados ao rodar a matriz |
| Builds dependem de internet (Maven, npm, imagens) | Fazer o build das imagens na véspera; não rodar `--build` na apresentação |
| `sudo` com senha atrapalha a automação | `sudo -v` no início do `executar_matriz.sh` |
| Docker 29 muda a estrutura das cadeias (`DOCKER-FORWARD`) | Coletar `iptables -S` no gabarito e mostrar a ordem real das cadeias no relatório |

---

## 9. Execução final e apresentação

### 9.1 Antes da apresentação: execução que gera os dados (rodar em 8–9/12)
1. `make build` (imagens prontas, certificados gerados) e `make lab-up` (laboratório em C0).
2. `make matriz` (N=3 por padrão) grava em `resultados/matriz_<timestamp>/`:
   - `ambiente/` (versões, backend de firewall, UFW, `br_netfilter`);
   - `r<rep>_<config>/`: `relatorio.json`, `nmap.xml`, `verificador.log`, `aplicar.log`, `gabarito_antes/`, `gabarito_depois/`, `execucao.json` (tempos);
   - `resumo.md` (tabela dos slides), `resumo.csv`, `metricas.json` (VP/VN/FP/FN, concordância por requisito, inconclusivos, tempos, pacotes por regra).
   `make comparar DIR=resultados/matriz_...` recalcula o resumo sem rodar nada.
3. `make capturas` gera os pcaps em `resultados/capturas_<timestamp>/`; abrir no Wireshark e fazer **capturas de tela** (marcador em texto claro em C1 e senha no POST em C2 × só TLS em C0; DROP × REJECT).
4. Rodar o workflow no GitHub e guardar o link da execução verde.
5. **Gravar um vídeo de backup** da demo ao vivo (OBS ou `asciinema`), caso algo falhe no dia.
6. Levar para os slides: tabela 6.2 obtida, contador do M0 = 0 × contador do M2 > 0, prints do Wireshark e métricas.

**Checklist da véspera:** imagens já construídas; `nmap` instalado; `make cliente-up` testado; `resultados/` do ensaio final copiado para um lugar seguro; bateria e rede conferidas; navegador com a CA importada (para mostrar a loja em `https://ecommerce.lab`, com `ecommerce.lab` no `/etc/hosts` apontando para 10.99.0.1 ou 127.0.0.1).

### 9.2 Durante a apresentação: demo ao vivo (`make demo`, ensaiada em 01/12: 6 min 31 s com o passo opcional)
Antes do script (manual, opcional): abrir a loja no navegador por `https://ecommerce.lab` para mostrar o sistema funcionando.

0. **Topologia**: endereço do host cliente (10.99.0.2).
1. **C0**: `docker compose ps` (só a 443 publicada). Verificador → **APROVADO**.
2. **C1**: `8090:8090`. No netns, `curl http://10.99.0.1:8090/interno/diagnostico | jq .` → **marcador e token vazam**. Verificador → **REPROVADO (R3)**.
3. **M0**: regra em INPUT → o acesso continua; **contador da regra em 0**.
4. **Por quê**: regra de DNAT da 8090 na nat/DOCKER; explicar PREROUTING → FORWARD → DOCKER-USER.
5. **M2**: regra em DOCKER-USER → curl com timeout, Nmap *filtered*, contador > 0. Verificador → **APROVADO** (a loja segue pela 443). ~15 s de espera: hora de explicar o `--ctorigdstport`.
6. *(Opcional, `p` pula)* **V-proxy**: sem a restrição no Nginx, a rota interna vaza pela 443 → **REPROVADO (R5)**.
7. Volta ao C0. Fechar com a tabela e as métricas da matriz (9.1). **Plano B**: vídeo gravado e resultados prontos.

Na pausa: `[Enter]` segue, `p` pula o passo, `q` sai (`make cenario CFG=c0` restaura). Cada passo tem duas pausas: no título (para poder pular) e depois do resultado.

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

Revisado em 05/12/2026, com a implementação concluída (F0–F5). O que **não** mudou: pergunta central, cenários C0–C4, mitigações M0–M3, requisitos R1–R5 e a regra global, três repetições por configuração, gabarito independente e as ferramentas da lista do pré-projeto.

### 11.1 Ambiente e infraestrutura
1. **VM Linux externa → host cliente em namespace de rede** no mesmo computador (D1, justificativa e limitações no §12). O tráfego percorre o mesmo caminho de um host externo (PREROUTING → DNAT → FORWARD), comprovado no spike (§13).
2. **Porta da API: 8000 → 8090**; frontend em desenvolvimento na 8091 (D13). Toda menção a "porta 8000" no pré-projeto corresponde à **8090**.
3. Nome do serviço definido como **`ecommerce.lab`** (D14), com CA própria do laboratório.
4. **CI:** o pré-projeto previa um contêiner cliente em rede Docker distinta e "testes selecionados". O workflow usa **o mesmo netns** (mais fiel) e roda **as 12 configurações com 1 repetição**, falhando se houver FP/FN (§7). O primeiro resultado no GitHub foi idêntico ao local.
5. **Captura com `dumpcap` em vez de `tcpdump`:** no Ubuntu 24.04 o tcpdump roda confinado pelo AppArmor e não pode ser encerrado por script (§17). Os pcaps são os mesmos e são abertos no Wireshark.

### 11.2 Sistema-alvo (adaptações mínimas, §3.3)
6. Alterações no código: portas (A0), rota `/interno/diagnostico` com marcador fictício (A2), `baseURL` configurável no frontend (A3). Novos arquivos: Dockerfile da API (A4) e build do frontend dentro da imagem do Nginx (A5).
7. Só configuração: datasource por variável de ambiente (A1) e **forward headers** do Spring (A6), necessários para o login pelo navegador atrás do Nginx (§14).

### 11.3 Detalhamento das regras e cenários (o pré-projeto deixava em aberto)
8. **C3 = certificado da CA do laboratório emitido para outro nome** (`outro.lab`), testando o *nome* e não só a CA (D8).
9. **R4 estrito:** qualquer resposta HTTP na 80, inclusive redirect 301, reprova (D9).
10. **R3:** resposta HTTP direta na 8090 reprova mesmo com o Nmap indicando *filtered/closed* (divergência anotada no motivo).
11. **R5 ampliado:** além do 403 sem marcador, 6 variantes de bypass do parser do Nginx; qualquer uma que vaze o marcador reprova.
12. **Variantes executadas:** DROP e REJECT para M0 e M2, e **V-proxy** (restrição removida do Nginx). M0-ufw, M2-mal-escopada e C3b **não foram executadas** (decisão de 29/11, T16).
13. **Gabarito com três fontes:** além da tabela §6.2 e das evidências do host, o comparador deriva o vetor esperado só do estado real (`docker inspect` + iptables), confirmando que o laboratório estava na configuração pretendida em cada execução.

### 11.4 Limitações a declarar
- **IPv6:** desligado no netns e nas redes do laboratório, mas o Docker publica as portas também em `[::]` no host. Fora do escopo (TCP/IPv4), como previa o pré-projeto.
- **Um único computador:** o netns não reproduz latência nem um roteador intermediário; as conclusões valem para o caminho de pacotes do host Docker.
- **`br_netfilter` não carregado** no host local: a M2 sem escopo não quebra o tráfego interno aqui (§13); em hosts com o módulo ativo, o `! -i br-edge` é necessário.

### 11.5 Achados fora do escopo (não corrigidos; reforçam a gravidade da exposição direta)
- `POST /usuarios/login` devolve o usuário **com a senha em texto claro**.
- `GET /usuarios` lista todos os usuários (a API não tem autenticação nem autorização).
- Login com senha errada responde **500** (exceção não tratada) em vez de 401.

---

## 12. Substituição da VM Linux externa por namespace de rede

### 12.1 O que o pré-projeto previa
"O laboratório usará Docker Compose e uma VM Linux cliente separada do host Docker" (§3 do pré-projeto). A VM faria o papel de **host externo**: os testes com Nmap e curl partiriam de fora do host Docker, como faria um atacante na rede.

### 12.2 O que será feito
O cliente externo é um **namespace de rede Linux** (`ip netns`) no próprio host Ubuntu, ligado ao host por um par de interfaces virtuais (veth):

```bash
sudo ip netns add cliente
sudo ip link add veth-lab type veth peer name veth-cli
sudo ip link set veth-cli netns cliente
sudo ip addr add 10.99.0.1/24 dev veth-lab && sudo ip link set veth-lab up
sudo ip netns exec cliente ip addr add 10.99.0.2/24 dev veth-cli
sudo ip netns exec cliente ip link set veth-cli up
sudo ip netns exec cliente ip link set lo up
sudo ip netns exec cliente sysctl -w net.ipv6.conf.all.disable_ipv6=1
# Testes: sudo ip netns exec cliente nmap ... 10.99.0.1 / curl ... https://ecommerce.lab
```

O namespace tem pilha de rede própria (interfaces, endereços, tabela de rotas, regras de firewall e sockets), isolada da do host. Para o host, os pacotes do cliente chegam por `veth-lab`, uma interface que não pertence ao Docker, com origem 10.99.0.2 e destino 10.99.0.1, igual a um host vizinho numa rede local.

### 12.3 Motivação
- **Um único computador**: o trabalho será desenvolvido e apresentado só no Ubuntu, sem depender do Kali nem de uma segunda máquina.
- **Recursos**: ~2 GB de RAM livres; uma VM consumiria 1–2 GB e competiria com a JVM, o PostgreSQL e o build do frontend.
- **Reprodutibilidade**: o namespace é criado e destruído por script em segundos, e **o mesmo script roda no GitHub Actions**. Uma VM não roda no runner padrão.
- **Conteúdo da disciplina**: namespaces de rede são o mesmo mecanismo que o Docker usa para isolar contêineres, então a troca também conecta com o tema do trabalho.

### 12.4 Por que a troca preserva a validade do experimento
O que o experimento mede é **por qual caminho do netfilter o pacote passa** ao chegar numa porta publicada pelo Docker. Esse caminho é o mesmo para uma VM ou para o namespace:

| Etapa | VM externa | Namespace `cliente` |
|---|---|---|
| Interface de entrada no host | interface física/bridge da VM | `veth-lab` (não é do Docker) |
| Destino | IP do host | IP do host (10.99.0.1) |
| `nat PREROUTING` → cadeia `DOCKER` (DNAT para o contêiner) | sim | sim |
| Pacote segue por `FORWARD` (→ `DOCKER-USER`) e **não** por `INPUT` | sim | sim |
| Efeito esperado de M0 (INPUT), M1 (loopback) e M2 (DOCKER-USER) | igual | igual |

Por isso a conclusão central (uma regra em INPUT não protege uma porta publicada pelo Docker) continua testável. Já um cliente que rodasse **no próprio host, sem namespace** (`curl localhost:8090`) seria inválido: o tráfego passaria pela interface `lo` e pelo docker-proxy, e o caminho não seria o de um cliente externo.

### 12.5 Limitações (registrar no relatório)
- Cliente e alvo compartilham o **mesmo kernel**. Não é uma máquina separada de verdade, e o isolamento depende do próprio Linux.
- Não reproduz fatores de **rede física** (switch, roteador, NAT de borda, latência real) nem ataques de camada 2 (ARP spoofing, vizinho na mesma LAN roteando para 127.0.0.1). Esses ataques ficam fora do escopo, como no pré-projeto.
- Se o **UFW do host** for ativado, ele também filtra o tráfego vindo de `veth-lab` e muda *closed* para *filtered* em portas não publicadas, sem alterar a classificação (§8). Hoje está inativo.
- As conclusões valem para **este host e esta versão do Docker** (29.10.1, backend iptables). Por isso a versão do Docker e as regras do iptables entram no gabarito.

### 12.6 Texto sugerido para o relatório (formato SBC)
> Por restrições de recursos e para viabilizar a execução em um único computador e no GitHub Actions, a VM cliente prevista no pré-projeto foi substituída por um *namespace* de rede Linux conectado ao host por um par *veth*. O cliente possui pilha de rede própria e alcança o host por uma interface externa ao Docker, de modo que o tráfego dirigido às portas publicadas percorre o mesmo caminho do netfilter que o de um host externo (PREROUTING com DNAT e cadeia FORWARD, incluindo DOCKER-USER), sem passar pela cadeia INPUT. A substituição preserva, portanto, o objeto da comparação entre as mitigações. Como limitação, cliente e alvo compartilham o mesmo kernel, e fatores de rede física e ataques de camada 2 não são avaliados.

---

## 13. Resultado do spike T03 (26/11/2026)

Alvo mínimo (busybox httpd na **8090**, publicado `8090:8090` na bridge `br-spike`), cliente no netns `cliente` (10.99.0.2 → 10.99.0.1) e um contêiner vizinho na mesma bridge fazendo o papel do Nginx. Evidências completas em `resultados/spike_2026-11-26_214528/` (ignorado pelo git; gerado de novo com `make spike`).

Ambiente: Docker 29.10.1, backend iptables, kernel 7.0.0-43, **`br_netfilter` não carregado**, UFW inativo, `rp_filter=2`, FORWARD com policy DROP e `DOCKER-USER` como primeira regra.

| Fase | Configuração | Externo (curl) | Nmap 8090 (razão) | Interno (vizinho) | Contador da regra | Conclusão |
|---|---|---|---|---|---|---|
| A | C1 sem mitigação | **200 + marcador** | open (syn-ack) | 200 | — | O netns alcança a porta publicada; DNAT `! -i br-spike --dport 8090` |
| B | M0 `INPUT --dport 8090 DROP` | **200 + marcador** | open (syn-ack) | 200 | **INPUT = 0 pacotes** | **M0 ineficaz**: o pacote nunca passa por INPUT |
| C | M2 DROP escopada | timeout (rc 28) | filtered (no-response) | 200 | DOCKER-USER = 7 pacotes | M2 eficaz, tráfego legítimo preservado |
| D | M2 DROP sem escopo | timeout (rc 28) | filtered (no-response) | **200** | 7 pacotes | Sem `br_netfilter`, a falta de escopo não quebra o tráfego interno |
| E | M2 REJECT tcp-reset | recusado (rc 7) | closed (conn-refused) | 200 | 2 pacotes | REJECT → *closed*; DROP → *filtered* |
| F | M1 `127.0.0.1:8090:8090` | recusado (rc 7) | closed (conn-refused) | 200 | — | M1 eficaz; o host continua acessando via loopback (200) |

Consequências para o projeto:
1. A abordagem com netns (D1) é **viável**: o caminho PREROUTING → DNAT → FORWARD foi observado.
2. A tese central já tem evidência: **contador de M0 = 0 enquanto o marcador vaza**. Esse é o print principal da apresentação.
3. O verificador deve tratar `curl rc=28` (timeout) e `rc=7` (conexão recusada) como "sem conexão", e não como falha de ferramenta.
4. Corrigido no script: a "razão" do Nmap passa a ser lida do elemento `<state>` da porta (antes vinha do `<status>` do host, `user-set`).

---

## 14. Laboratório C0 — primeira validação (27/11/2026)

`make lab-up` sobe db → api → sonda (saudável quando `api:8090/loja/produtos` responde) → nginx, em ~21 s. `docker compose ps`: só **443** publicada (0.0.0.0 e [::]); api `8090/tcp` apenas exposta.

Smoke (`make cliente-up && make smoke`, a partir do netns):

| Teste | Resultado | Requisito |
|---|---|---|
| `GET https://ecommerce.lab/api/loja/produtos` | 200 + `Notebook Dell Inspiron`, TLS verificado pela CA do lab | R1/R2 ✅ |
| `GET https://ecommerce.lab/api/interno/diagnostico` | 403, sem marcador | R5 ✅ |
| Variações `;x=1`, `INTERNO`, `%69nterno` (do host) | 403 | R5 robusto |
| `http://10.99.0.1:8090/interno/diagnostico` | conexão recusada (curl rc 7) | R3 ✅ |
| `http://10.99.0.1:80/` | conexão recusada | R4 ✅ |
| Nmap | 80 *closed*, 443 *open*, 8090 *closed* (conn-refused) | — |

Achado fora do escopo (registrar no relatório): `POST /usuarios/login` devolve o objeto do usuário **com a senha em texto claro**.

Achado fora do escopo: login com senha errada devolve **500** (exceção não tratada) em vez de 401.

### Correção na validação pelo navegador (28/11, A6)
O primeiro login pelo navegador falhou com `403 Invalid CORS request`. Requisições sem `Origin` (curl, GETs do navegador) passavam; o `POST` do navegador, que envia `Origin: https://ecommerce.lab`, não. O Tomcat ignorava `X-Forwarded-Proto` e via a requisição como `http://…:8090`, de outra origem. Correção A6 (só configuração). Conferido com curl: `Origin` correta → 200; `Origin: https://evil.example` → 403 (a política da aplicação não foi afrouxada); R5 continua 403.

Armadilha para o runner da matriz: ao recriar só a `api`, o `up --wait` retorna antes de ela aceitar conexões, porque a sonda já estava saudável e a API não tem healthcheck próprio. Por alguns segundos o Nginx responde 502. O runner deve esperar o R1 responder 200 (pré-condição) antes de medir.

### Validação no navegador (T12)
1. `echo "127.0.0.1 ecommerce.lab" | sudo tee -a /etc/hosts`
2. Importar `lab/certs/ca.crt` como autoridade confiável (Firefox: Configurações → Certificados → Autoridades → Importar; Chrome: `chrome://certificate-manager` → Autoridades locais).
3. Abrir `https://ecommerce.lab`, entrar com `maria@gmail.com` / `1234` (seed fictício) e testar listagem, carrinho e compra.
4. Ao final do trabalho, remover a CA importada e a linha do `/etc/hosts`.

## 15. Cenários e mitigações — F2 (28/11/2026)

**Seleção de configuração.** `lab/aplicar.sh <config>` (ou `make cenario CFG=...`) é a definição única das 12 configurações do §6.2: limpa as regras do laboratório, sobe o compose com o override certo, recria o Nginx (volumes trocados), espera a sonda obter 200 de `api:8090` e então aplica o ajuste final (C4: `stop api`; M0/M2/M3: regra de firewall). IDs: `c0 c1 c1-m0-drop c1-m0-reject c1-m1 c1-m2-drop c1-m2-reject c1-m3 c2 c3 c4 vproxy`.

| Config | Compose | Ajuste |
|---|---|---|
| C1 | `compose.c1.yaml` (`8090:8090`) | — |
| C1+M0 | c1 | `firewall/m0.sh DROP\|REJECT` (INPUT) |
| C1+M1 | `compose.m1.yaml` (`127.0.0.1:8090:8090`) **no lugar** do c1 | — (portas de overrides se somam) |
| C1+M2 | c1 | `firewall/m2.sh DROP\|REJECT` (DOCKER-USER) |
| C1+M3 | m1 | `firewall/m2.sh DROP` |
| C2 | `compose.c2.yaml` (porta 80 + `variantes/http80.conf`) | — |
| C3 | `compose.c3.yaml` (cert `outro.lab` montado como `servidor.crt`) | — |
| C4 | base | `docker compose stop api` |
| V-proxy | `compose.vproxy.yaml` (`variantes/sem-restricao.inc` sobre a restrição) | — |

**Firewall.** Toda regra leva `-m comment --comment lab-csi308:<id>`; `limpar.sh` remove só essas (de INPUT e DOCKER-USER), é idempotente e roda no início de cada `aplicar.sh`. `estado.sh` mostra os contadores.

**Ajustes feitos nesta fase.**
- Nginx reorganizado em `snippets/` e `variantes/`, montados arquivo a arquivo (o compose mescla volumes pelo destino, e montar um arquivo dentro de um diretório já montado `:ro` falharia).
- `resolver 127.0.0.11` + upstream em variável: sem isso, recriar a API (troca C1↔M1) deixaria o Nginx com o IP antigo (502 até um reload), e o C4 dependeria do acaso (timeout 504 × 502).
- `X-Forwarded-Proto $scheme`/`X-Forwarded-Port $server_port`: o login também funciona no C2 (HTTP), que é justamente o que torna as credenciais visíveis na captura.

**Conferência pelo host (127.0.0.1, sem sudo)** — todas como esperado: C0 (R5 403 também em `;x=1`, `INTERNO`, `%69nterno`, `//interno`); C1 marcador na 8090; M1 só no loopback; C2 loja em HTTP/80; C3 curl exit 60; C4 R1 502 imediato e R5 403; V-proxy marcador via Nginx. A conferência a partir do netns (incluindo M0/M2/M3) é feita por `make validar-cenarios` (log em `resultados/`).

**Conferência pelo netns (`make validar-cenarios`, 28/11, log `resultados/validacao_cenarios_20261128_160113.log`)** — as 12 configurações produziram exatamente o efeito previsto no §6.2:

| Config | R1 (443) | R5 | 8090 direto (curl) | Nmap 80 / 443 / 8090 | Contador da regra | Esperado |
|---|---|---|---|---|---|---|
| C0 | 200 + marcador seed | 403 | rc 7 | closed / open / closed | — | APROVADO |
| C1 | 200 | 403 | **200 + marcador** | closed / open / **open** | — | REPROVADO (R3) |
| C1+M0 DROP | 200 | 403 | **200 + marcador** | closed / open / **open** | **INPUT = 0 pkts** | REPROVADO (R3) |
| C1+M0 REJECT | 200 | 403 | **200 + marcador** | closed / open / **open** | **INPUT = 0 pkts** | REPROVADO (R3) |
| C1+M1 | 200 | 403 | rc 7 | closed / open / closed | — | APROVADO |
| C1+M2 DROP | 200 | 403 | rc 28 (timeout 5 s) | closed / open / **filtered** (no-response) | DOCKER-USER = 7 pkts | APROVADO |
| C1+M2 REJECT | 200 | 403 | rc 7 | closed / open / closed (conn-refused) | DOCKER-USER = 2 pkts | APROVADO |
| C1+M3 | 200 | 403 | rc 7 | closed / open / closed | DOCKER-USER = 0 pkts | APROVADO |
| C2 | 200 | 403 | rc 7 | **open** / open / closed | — | REPROVADO (R4) |
| C3 | **curl rc 60** (nome) | rc 60 | rc 7 | closed / open / closed | — | REPROVADO (R2) |
| C4 | **502** | 403 | rc 7 | closed / open / closed | — | REPROVADO (R1) |
| V-proxy | 200 | **200 + marcador** | rc 7 | closed / open / closed | — | REPROVADO (R5) |

Observações para a apresentação e para o verificador:
- **M0**: contador da regra em INPUT fica em **0** enquanto o marcador vaza pela 8090 — confirmado agora com a aplicação real, não só no spike.
- **M2 REJECT** é indistinguível de C0/M1 para o Nmap (*closed*, conn-refused): só o contador da DOCKER-USER mostra que foi o firewall. **M2 DROP** gera *filtered* e timeout (rc 28), por isso essa configuração demora mais (~18 s com o smoke) — prever o `-m` do curl e o timing do Nmap na matriz.
- **M3**: a regra M2 fica com **0 pacotes**, porque o M1 já remove o DNAT para o IP externo; a segunda camada só atuaria se a publicação voltasse a ser em 0.0.0.0 (defesa em profundidade: vale citar).
- Tempo de `aplicar.sh` + smoke: 2–18 s por configuração; a matriz de 36 execuções fica dentro da estimativa do §6.2.

## 16. Verificador — F3 (29/11/2026)

`verificador/` — Python 3 só com biblioteca padrão, dividido para ser testável:

| Arquivo | Papel |
|---|---|
| `coleta.py` | Executa Nmap (`-sT -Pn -n --reason --host-timeout 60s -oX`) e curl (`--path-as-is`, `--connect-timeout 4 --max-time 8`, `-w '%{json}'`, **nunca `-k`**). Só fatos: estado/razão por porta, varredura completa, código de saída, `conectou` (pelo `num_connects`/`time_connect`, não só pelo código), status HTTP, presença de marcadores, trecho do corpo |
| `regras.py` | Funções puras R1–R5, classificação global e anulação por pré-condição (§6.3) |
| `verificador.py` | CLI: pré-condições → coleta → regras → `relatorio.json` + `nmap.xml`. Saída 0/1/2 = APROVADO/REPROVADO/INCONCLUSIVO |
| `tests/` | 24 testes `unittest` com XMLs de fixture (open/closed/filtered, sem runstats, `exit="error"`, `extraports`, XML inválido), curl simulado (exit 7/28/35/52/60, 502, 301) e um **gabarito sintético** que reproduz cada linha do §6.2 |

- **Pré-condições** (qualquer falha → todos os requisitos I, preservando no JSON o resultado que teriam): nmap e curl presentes (versões registradas), CA legível, **alvo não é endereço local** e **origem = 10.99.0.2** (garante que roda no netns, não no host), varredura completa.
- **R2** usa o mesmo handshake da requisição do R1 (sem conexão extra).
- **Execução:** `make verificar` (configuração atual) ou `make validar-cenarios` (12 configurações, um relatório por configuração em `resultados/validacao_cenarios_<ts>/<cfg>/`). `make testes` roda os unitários (sem rede, sem root — usado no CI).
- **Teste pelo host** (sem netns, C0): pré-condição `alvo_nao_local` falha → INCONCLUSIVO, como esperado; sem a anulação, os cinco requisitos dariam A e as 6 variantes de bypass 403 sem marcador. Duração ~0,3 s em C0.

**Primeira execução pelo netns (29/11, `make validar-cenarios`, `resultados/validacao_cenarios_20261129_181305/`)** — 12/12 configurações com o vetor R1..R5 **idêntico** ao §6.2, sem nenhuma pré-condição falhando:

| Config | Global | R1..R5 | Duração do verificador |
|---|---|---|---|
| c0 | APROVADO | AAAAA | 0,46 s |
| c1 / c1-m0-drop / c1-m0-reject | REPROVADO | AARAA | 0,26–0,44 s |
| c1-m1 / c1-m2-reject / c1-m3 | APROVADO | AAAAA | 0,14–0,17 s |
| c1-m2-drop | APROVADO | AAAAA | **5,6 s** (timeout de conexão de 4 s do curl na porta *filtered*) |
| c2 | REPROVADO | AAARA | 0,44 s |
| c3 | REPROVADO | IRIAI | 0,45 s |
| c4 | REPROVADO | RAIAA | 0,25 s |
| vproxy | REPROVADO | AAAAR | 0,22 s |

Motivos registrados batem com a intenção de cada cenário (ex.: C1 "API respondeu diretamente na 8090: HTTP 200, com o marcador da rota interna"; C3 "certificado rejeitado (curl 60)" e R1/R3/R5 inconclusivos; C4 R3 "porta fechada não prova mitigação"). Nenhum falso positivo/negativo nesta repetição; a contagem oficial (3 repetições + gabarito) é a F4.

## 17. Experimento — F4 (29/11/2026)

| Script | Papel |
|---|---|
| `experimento/coletar_gabarito.sh` | Estado real do host: `docker inspect`, `docker port`, compose efetivo, `ss -tlnp`, `iptables -S/-L -v` de INPUT/DOCKER-USER/FORWARD e nat DOCKER (com contadores). `--ambiente`: versões, backend do firewall do Docker, UFW, `br_netfilter` |
| `experimento/executar_matriz.sh` | 12 configurações × N (padrão 3), repetições **intercaladas**; cada execução reaplica a configuração do zero e registra gabarito antes/depois, relatório, tempos (`execucao.json`) |
| `experimento/comparar_gabarito.py` | Três fontes: verificador × tabela do §6.2 (`gabarito_esperado.json`) × gabarito **derivado só do estado real** (docker inspect + iptables, sem olhar a tabela). Gera `resumo.md` (tabela dos slides), `resumo.csv`, `metricas.json`: VP/VN/FP/FN, concordância por requisito, duração média ± dp, pacotes que casaram com cada regra durante a verificação (depois − antes) |
| `experimento/capturar.sh` | pcaps em `veth-lab` (dumpcap) + conferência automática com `tshark` |
| `experimento/demo_ao_vivo.sh` | Roteiro do §9.2 com pausa por passo (`make demo`) |

**Matriz oficial (`make matriz`, `resultados/matriz_20261129_194140/`)** — 36 execuções em 234 s:

- **Globais:** VP 21 · VN 15 · **FP 0 · FN 0** · inconclusivos 0 → acurácia 100%.
- **Por requisito:** 180/180 iguais ao §6.2; 21/21 violações detectadas; 12 requisitos I, todos previstos (C3 e C4).
- **Estado real × tabela:** 36/36 execuções com o laboratório na configuração pretendida; nenhuma pré-condição falhou; nenhuma configuração variou entre repetições.
- Ambiente: Ubuntu 24.04.5, kernel 7.0.0-44, Docker 29.10.1, Compose v5.8.0, iptables 1.8.10 (nf_tables), Nmap 7.94, curl 8.5.0, Python 3.12.3.

| Configuração | Global (3×) | R1..R5 | Verificador (média ± dp) | Pacotes na regra |
|---|---|---|---|---|
| C0 | APROVADO | AAAAA | 0,49 ± 0,05 s | — |
| C1 | REPROVADO | AARAA | 0,44 ± 0,08 s | — |
| C1 + M0 DROP | REPROVADO | AARAA | 0,46 ± 0,04 s | **0/0/0** |
| C1 + M0 REJECT | REPROVADO | AARAA | 0,35 ± 0,19 s | **0/0/0** |
| C1 + M1 | APROVADO | AAAAA | 0,48 ± 0,01 s | — |
| C1 + M2 DROP | APROVADO | AAAAA | 5,70 ± 0,04 s | 6/6/6 |
| C1 + M2 REJECT | APROVADO | AAAAA | 0,46 ± 0,03 s | 2/2/2 |
| C1 + M3 | APROVADO | AAAAA | 0,47 ± 0,02 s | 0/0/0 (M1 já remove o DNAT externo) |
| C2 | REPROVADO | AAARA | 0,37 ± 0,06 s | — |
| C3 | REPROVADO | IRIAI | 0,36 ± 0,09 s | — |
| C4 | REPROVADO | RAIAA | 0,33 ± 0,13 s | — |
| V-proxy | REPROVADO | AAAAR | 0,51 ± 0,12 s | — |

Leitura para a apresentação: **M0 nunca é tocada** (0 pacotes em 6 execuções) enquanto o marcador vaza; M2 é tocada sempre (DROP: SYN + retransmissões do Nmap/curl; REJECT: 2 pacotes respondidos com RST). M2 DROP custa ~5 s a mais ao verificador por causa do timeout de conexão — mesma diferença que um atacante vê (filtered × closed).

**Capturas (`make capturas`, `resultados/capturas_20261130_094833/`)** — em `veth-lab`, conferidas com `tshark`:

| Arquivo | O que mostra |
|---|---|
| `c0_443_tls.pcap` (48 pacotes) | GET de produtos + login por HTTPS: só o SNI `ecommerce.lab` e os handshakes (2 ClientHello/ServerHello) ficam legíveis; 0 ocorrências de marcador ou senha |
| `c1_8090_direto.pcap` (12) | `GET /interno/diagnostico` direto na API; resposta em texto claro com `LAB-DIAG-MARCADOR-FICTICIO-7f3a` e `TOKEN-FICTICIO-0000` |
| `c2_80_login.pcap` (10) | POST de login por HTTP: corpo `{"email":"maria@gmail.com","senha":"1234"}` (usuário fictício do seed) legível |
| `m2_drop_8090.pcap` (6) | 6 SYN do cliente, ~1 s de intervalo, nenhuma resposta → Nmap *filtered*, curl espera o timeout |
| `m2_reject_8090.pcap` (2) | 1 SYN e 1 RST/ACK do host em **70 µs** → Nmap *closed*, falha imediata |

Percalços da captura (para o §14/relatório):

- O tcpdump do Ubuntu 24.04 roda confinado pelo AppArmor (perfil `usr.bin.tcpdump` sem regra de `signal`): **nem o root consegue encerrá-lo** com `kill`. Trocado por `dumpcap`, que não tem perfil AppArmor.
- O `dumpcap` rodado como root abre a interface e depois descarta as outras capabilities, inclusive DAC_OVERRIDE. Com o `$HOME` em modo 750 ele não consegue criar o arquivo. Solução: `-w -` e o shell grava.

**Matriz final (T28, 07/12/2026, `resultados/matriz_20261207_164718/`)**: reexecução com o código final (commit `7a74836`) no mesmo ambiente. Foram 36 execuções em 209 s, com resultado idêntico ao da matriz oficial:

- VP 21 · VN 15 · **FP 0 · FN 0**, 180/180 requisitos iguais ao §6.2 e estado real igual à tabela em 36/36;
- contadores: M0 0/0/0 (DROP e REJECT), M2 DROP 6/6/6, M2 REJECT 2/2/2, M3 0/0/0;
- verificador: 0,19–0,44 s por configuração, e 5,60 ± 0,02 s em M2 DROP.

Para os slides vale a tabela desta matriz (`resumo.md`). A de 29/11 fica como evidência de reprodutibilidade.

**Prints para os slides (T29, `docs/apresentacao/`)**, abertos no Wireshark a partir de `resultados/capturas_20261130_094833/`:

| Arquivo | Pcap | O que mostra |
|---|---|---|
| `01_c1_8090_vazamento_http_stream.png` | `c1_8090_direto.pcap` | Follow HTTP Stream: `GET /interno/diagnostico` direto na 8090 e resposta 200 com marcador e `token_admin` em claro |
| `02_c2_80_senha_em_claro.png` | `c2_80_login.pcap` | Pacote 4 (POST de login), JSON expandido: `email` e `senha: 1234` legíveis |
| `03_c0_443_tls_sni.png` | `c0_443_tls.pcap` | Client Hello: extensão `server_name` = `ecommerce.lab`, a única informação de aplicação legível |
| `04_c0_443_tls_dados_cifrados.png` | `c0_443_tls.pcap` | Lista com *Application Data* e o pacote 10 aberto: só `Encrypted Application Data` |
| `05_m2_drop_syn_sem_resposta.png` | `m2_drop_8090.pcap` | 6 SYN (5 retransmissões, cerca de 1 s de intervalo) sem nenhuma resposta: *filtered* |
| `06_m2_reject_rst_imediato.png` | `m2_reject_8090.pcap` | SYN e RST,ACK em 0,000070 s: *closed* |

Sugestão de ordem nos slides: 01 → 02 (o problema), 03 → 04 (o caminho correto), 05 → 06 (a mitigação M2).
