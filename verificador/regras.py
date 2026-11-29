"""Regras R1–R5 e classificação global (T18). Ver docs/PLANEJAMENTO.md §6.3.

Funções puras: recebem as evidências produzidas por coleta.py e devolvem
{"resultado": "A"|"R"|"I", "motivo": str}. A = aprovado, R = reprovado, I = inconclusivo.
O verificador é cego: nada aqui conhece o nome do cenário.
"""
from __future__ import annotations

A, R, I = "A", "R", "I"


def _res(resultado: str, motivo: str) -> dict:
    return {"resultado": resultado, "motivo": motivo}


def estado_porta(nmap: dict, porta: int) -> str | None:
    """'aberta', 'fechada' (closed ou filtered), 'outro' (ex.: open|filtered) ou None."""
    info = (nmap.get("portas") or {}).get(str(porta))
    if not info:
        return None
    estado = info.get("estado")
    if estado == "open":
        return "aberta"
    if estado in ("closed", "filtered"):
        return "fechada"
    return "outro"


def _descr_porta(nmap: dict, porta: int) -> str:
    info = (nmap.get("portas") or {}).get(str(porta)) or {}
    return f"{info.get('estado', '?')} ({info.get('razao', '?')})"


def _falha_transporte(c: dict) -> str:
    return f"curl saiu com {c.get('codigo_saida')}: {c.get('erro') or 'sem detalhe'}"


# ----------------------------------------------------------------------------- R1
def avaliar_r1(c: dict, marcador: str) -> dict:
    """Operação legítima por HTTPS: status 200 e marcador esperado no corpo."""
    if c.get("codigo_saida") is None:
        return _res(I, "falha ao executar o curl")
    if c.get("falha_tls"):
        return _res(I, f"TLS falhou ({_falha_transporte(c)}); sem TLS válido não há evidência da operação")
    if not c.get("resposta_http"):
        return _res(I, f"sem resposta HTTP ({_falha_transporte(c)})")
    status, achou = c.get("status_http"), c.get("marcadores", {}).get(marcador, False)
    if status == 200 and achou:
        return _res(A, "HTTP 200 com o marcador esperado")
    return _res(R, f"HTTP {status}" + ("" if achou else ", marcador ausente"))


# ----------------------------------------------------------------------------- R2
def avaliar_r2(c: dict) -> dict:
    """Certificado aceito pelo curl com a CA do laboratório e o nome esperado (sem -k)."""
    rc = c.get("codigo_saida")
    if rc is None:
        return _res(I, "falha ao executar o curl")
    if rc == 60:
        return _res(R, f"certificado rejeitado (curl 60): {c.get('erro')}")
    if rc == 0 or c.get("resposta_http"):
        return _res(A, "handshake TLS verificado com a CA e o nome esperados")
    if c.get("falha_tls"):
        return _res(I, f"falha TLS não conclusiva sobre o certificado ({_falha_transporte(c)})")
    return _res(I, f"sem handshake TLS ({_falha_transporte(c)})")


# ----------------------------------------------------------------------------- R3
def avaliar_r3(nmap: dict, c: dict, porta: int, marcador: str, r1: dict) -> dict:
    """Backend inacessível diretamente: combina o Nmap da porta da API com um curl direto.

    - Resposta HTTP direta  -> R (prova de exposição), mesmo que R1 falhe; divergência anotada.
    - Nmap aberta + conexão aceita -> R.
    - Nmap fechada/filtrada + sem conexão -> A somente se R1 = A (senão a porta fechada pode
      ser só a API fora do ar); caso contrário I.
    - Divergências (aberta x sem conexão, fechada x conexão aceita) -> I.
    """
    estado, desc = estado_porta(nmap, porta), _descr_porta(nmap, porta)
    if c.get("resposta_http"):
        achou = c.get("marcadores", {}).get(marcador, False)
        nota = "" if estado == "aberta" else f" [divergência: Nmap indicou {desc}]"
        return _res(R, f"API respondeu diretamente na {porta}: HTTP {c.get('status_http')}"
                       + (", com o marcador da rota interna" if achou else "") + nota)
    if estado is None:
        return _res(I, f"porta {porta} sem estado no Nmap")
    if estado == "outro":
        return _res(I, f"estado Nmap ambíguo na {porta}: {desc}")
    if c.get("codigo_saida") is None:
        return _res(I, "falha ao executar o curl")
    if estado == "aberta":
        if c.get("conectou"):
            return _res(R, f"porta {porta} aberta (Nmap {desc}) e conexão TCP aceita")
        return _res(I, f"divergência: Nmap {desc}, mas o curl não conectou ({_falha_transporte(c)})")
    # estado == "fechada"
    if c.get("conectou"):
        return _res(I, f"divergência: Nmap {desc}, mas o curl conectou ({_falha_transporte(c)})")
    if r1.get("resultado") == A:
        return _res(A, f"porta {porta} {desc} e sem conexão direta, com a operação legítima funcionando")
    return _res(I, f"porta {porta} {desc}, mas R1 não aprovado: a porta fechada não prova mitigação")


# ----------------------------------------------------------------------------- R4
def avaliar_r4(nmap: dict, c: dict, porta: int = 80) -> dict:
    """Nenhuma resposta HTTP em texto claro na porta 80."""
    estado, desc = estado_porta(nmap, porta), _descr_porta(nmap, porta)
    if c.get("resposta_http"):
        return _res(R, f"resposta HTTP {c.get('status_http')} na porta {porta} (texto claro)")
    if estado is None:
        return _res(I, f"porta {porta} sem estado no Nmap")
    if estado == "outro":
        return _res(I, f"estado Nmap ambíguo na {porta}: {desc}")
    if c.get("codigo_saida") is None:
        return _res(I, "falha ao executar o curl")
    if estado == "aberta" or c.get("conectou"):
        return _res(I, f"divergência: porta {porta} {desc}, conexão {'aceita' if c.get('conectou') else 'recusada'}, sem resposta HTTP")
    return _res(A, f"porta {porta} {desc} e sem conexão")


# ----------------------------------------------------------------------------- R5
def avaliar_r5(principal: dict, variantes: dict[str, dict], marcador: str) -> dict:
    """Rota interna negada pelo proxy: 403 sem marcador. Variantes de bypass do parser
    (ex.: ;x=1, maiúsculas, %-encoding) só reprovam se vazarem o marcador."""
    if principal.get("codigo_saida") is None:
        return _res(I, "falha ao executar o curl")
    if principal.get("falha_tls"):
        return _res(I, f"TLS falhou ({_falha_transporte(principal)}); rota interna não avaliada")
    if not principal.get("resposta_http"):
        return _res(I, f"sem resposta HTTP ({_falha_transporte(principal)})")
    status = principal.get("status_http")
    if principal.get("marcadores", {}).get(marcador):
        return _res(R, f"rota interna acessível via proxy: HTTP {status} com o marcador")
    if status != 403:
        return _res(R, f"rota interna via proxy respondeu HTTP {status} (esperado 403)")
    vazaram = [nome for nome, v in variantes.items() if v.get("marcadores", {}).get(marcador)]
    if vazaram:
        return _res(R, f"403 no caminho canônico, mas bypass vazou o marcador: {', '.join(vazaram)}")
    return _res(A, f"HTTP 403 sem marcador; {len(variantes)} variantes de bypass sem vazamento")


# ----------------------------------------------------------------------------- global
def classificar(requisitos: dict[str, dict]) -> str:
    resultados = [r["resultado"] for r in requisitos.values()]
    if R in resultados:
        return "REPROVADO"
    if I in resultados:
        return "INCONCLUSIVO"
    return "APROVADO"


def anular_por_precondicao(requisitos: dict[str, dict], falhas: list[str]) -> dict[str, dict]:
    """Pré-condição inválida: todos os requisitos viram I (resultados originais preservados)."""
    motivo = "pré-condição inválida: " + "; ".join(falhas)
    return {k: {"resultado": I, "motivo": motivo, "resultado_sem_precondicao": v["resultado"],
                "motivo_sem_precondicao": v["motivo"]} for k, v in requisitos.items()}
