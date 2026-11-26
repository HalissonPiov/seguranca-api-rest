# **Avaliação comparativa de mitigações para exposição indevida de uma API REST**

**Hálisson Piovezana**

Instituto de Ciências Exatas e Aplicadas (ICEA)  
Universidade Federal de Ouro Preto (UFOP)

halisson.piovezana@aluno.ufop.edu.br

***Abstract.** This project compares mitigations for backend exposure in a Spring Boot e-commerce application. A Docker lab and an external Linux VM test access through Nginx and directly to the API. A verifier uses Nmap and curl to classify scenarios; GitHub Actions automates selected tests.*

***Resumo.** O projeto compara mitigações para exposição do backend de um de um sistema. Em laboratório Docker, uma VM Linux externa testa o acesso via Nginx e diretamente à API. Um verificador usa Nmap e curl para classificar cenários; o GitHub Actions automatiza testes selecionados.*

# **1\. Objetivo**

Investigar se a exposição direta do backend permite contornar restrições do proxy e comparar mitigações que bloqueiem esse acesso sem interromper o uso legítimo. Será reutilizado o e-commerce Loja de Eletrônicos, com frontend React e backend Spring Boot, realizando adaptações mínimas e usando dados fictícios \[Santiago et al. s.d.\]. O verificador será avaliado contra configurações conhecidas, sem certificar a segurança integral da aplicação.

O estudo considera filtragem de pacotes, varredura de portas e captura de tráfego \[Lins 2026; Nmap s.d.\], regras de firewall do Docker \[Docker s.d.\] e recomendações sobre HTTPS e endpoints de gerenciamento \[OWASP s.d.\].

# **2\. Tecnologias utilizadas**

Serão usados Linux, Docker Compose, React, Spring Boot, PostgreSQL, Nginx, iptables, Nmap, curl, tcpdump/Wireshark, Git e GitHub Actions. O Nginx servirá o frontend e terminará TLS; o PostgreSQL ficará em rede interna acessível apenas à API. O verificador analisará XML do Nmap e respostas do curl, emitindo relatório JSON. O escopo abrange TCP/IPv4; IPv6 será desabilitado no laboratório e ficará fora da avaliação.

# **3\. Métodos**

O laboratório usará Docker Compose e uma VM Linux cliente separada do host Docker. Nginx e API compartilharão a rede edge; na configuração conforme, somente a porta 443 do Nginx será publicada e a API não publicará a porta 8000 no host. A publicação da porta 80 ocorrerá apenas em C2. O PostgreSQL ficará em rede interna compartilhada com a API. O HTTPS será avaliado entre cliente e Nginx; o trecho Nginx–API ficará fora do escopo TLS.

M0 (regra em INPUT, controle negativo), M1 (porta 8000 publicada só em 127.0.0.1; não publicar será variante), M2 (DOCKER-USER com conntrack para a porta original) e M3 (M1+M2) serão comparadas. C0: conforme; C1: backend exposto (8000:8000); C2: HTTP na porta 80; C3: certificado inválido; C4: API indisponível. A rota /interno/diagnostico, com marcador fictício, será negada pelo Nginx e acessível diretamente em C1. Operações legítimas serão testadas por HTTPS. Variantes: DROP/REJECT e remoção da restrição no proxy.

R1 exige status e marcador esperados na operação HTTPS; R2, certificado aceito por curl com CA e nome esperados; R3 combina XML do Nmap e tentativa direta na 8000: porta aberta reprova mesmo se R1 falhar; fechada/filtrada só aprova com R1 aprovado. R4 exige ausência de resposta HTTP em 80; R5, 403 sem marcador na rota interna via proxy. Qualquer resposta HTTP em 80 ou status R5 diferente de 403 reprova. Certificado rejeitado reprova R2 e torna R1/R5 inconclusivos; TLS não será desativado. Falhas de ferramenta/transporte, varredura incompleta, pré-condições inválidas ou resultados divergentes geram inconclusivo. Global: reprovado se houver violação; inconclusivo se faltarem evidências; aprovado só se todos os requisitos passarem.

Cada cenário será repetido três vezes para medir consistência e duração. O gabarito será conferido, sem alimentar o verificador, por docker compose config, docker port, ss \-tlnp e contadores do firewall. Docker version registrará a versão e docker info confirmará o backend iptables; regras e contadores de DOCKER-USER serão coletados. No GitHub Actions, um contêiner cliente em rede Docker distinta testará as portas publicadas (conectividade a validar), sem substituir a VM externa. Uma sonda em edge confirmará acesso à API; contêineres comprometidos nessa rede ficam fora do escopo. Capturas compararão HTTP direto legível e TLS cifrado.

# **4\. Resultados esperados**

Espera-se que M0 (regra apenas em INPUT) não bloqueie 8000, enquanto M1–M3 impeçam o acesso externo sem interromper o HTTPS legítimo. O verificador deverá aprovar C0 e reprovar C1–C4; testes sem evidência suficiente serão inconclusivos. As previsões serão comparadas ao gabarito. Serão entregues ambiente versionado, verificador, workflow CI, roteiro e relatório JSON. A avaliação medirá violações detectadas, falsos positivos/negativos, inconclusivos e duração; as conclusões se limitarão aos cenários testados.

# **Referências**

Lins, T. S. (2026). CSI308 \- Segurança em Redes: plano de ensino 2026/2. Universidade Federal de Ouro Preto.

Santiago, D. A. A. et al. (s.d.). Loja de Eletrônicos \- TecnoFácil. GitHub. https\://github.com/Davizitos57/loja-eletronicos. Acesso em: 19 out. 2026\.

Docker (s.d.). Docker with iptables. Docker Docs. https\://docs.docker.com/engine/network/firewall-iptables/. Acesso em: 19 out. 2026\.

Nmap Project (s.d.). Port Scanning Basics. Nmap Network Scanning. https\://nmap.org/book/man-port-scanning-basics.html. Acesso em: 19 out. 2026\.

OWASP (s.d.). REST Security Cheat Sheet. https\://cheatsheetseries.owasp.org/cheatsheets/REST\_Security\_Cheat\_Sheet.html. Acesso em: 19 out. 2026\.