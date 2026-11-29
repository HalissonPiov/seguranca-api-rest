"""Coleta de evidências (T17): Nmap em XML e requisições curl.

Este módulo só registra fatos (estados de porta, códigos de saída, status HTTP, presença
de marcadores). Nenhuma decisão de aprovação é tomada aqui: isso fica em regras.py.
Apenas biblioteca padrão do Python.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

# Códigos de saída do curl relacionados a TLS/certificado (man curl, "EXIT CODES").
CURL_FALHAS_TLS = {35, 51, 53, 54, 58, 59, 60, 64, 66, 77, 80, 82, 83, 90, 91}
CURL_CERT_REJEITADO = 60          # CA desconhecida ou nome não confere
TRECHO_MAX = 300                  # bytes do corpo guardados no relatório


# ----------------------------------------------------------------------------- Nmap
def executar_nmap(alvo: str, portas: list[int], arquivo_xml: str, timeout_s: int = 120) -> dict:
    """Varredura TCP connect (sem privilégio de SYN scan, igual a um cliente comum)."""
    cmd = ["nmap", "-sT", "-Pn", "-n", "--reason", "--host-timeout", "60s",
           "-p", ",".join(str(p) for p in portas), "-oX", arquivo_xml, alvo]
    inicio = time.monotonic()
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s)
        rc, erro = proc.returncode, proc.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as exc:
        rc, erro = None, f"{type(exc).__name__}: {exc}"
    duracao = round(time.monotonic() - inicio, 3)
    texto = ""
    if os.path.exists(arquivo_xml):
        with open(arquivo_xml, encoding="utf-8", errors="replace") as f:
            texto = f.read()
    resultado = analisar_nmap_xml(texto, portas)
    resultado.update({"comando": cmd, "codigo_saida": rc, "stderr": erro,
                      "duracao_s": duracao, "arquivo_xml": arquivo_xml})
    return resultado


def analisar_nmap_xml(texto: str, portas: list[int]) -> dict:
    """Extrai estado/razão por porta e se a varredura terminou completa.

    Completa = XML válido, runstats/finished com exit="success", host presente e todas as
    portas pedidas listadas individualmente (portas agregadas em <extraports> contam como
    ausentes, pois não há evidência individual delas).
    """
    vazio = {"completa": False, "portas": {}, "faltando": list(portas), "erro": None}
    if not texto.strip():
        return {**vazio, "erro": "XML vazio ou ausente"}
    try:
        raiz = ET.fromstring(texto)
    except ET.ParseError as exc:
        return {**vazio, "erro": f"XML inválido: {exc}"}

    fim = raiz.find("runstats/finished")
    terminou = fim is not None and fim.get("exit") == "success"
    host = raiz.find("host")
    estados: dict[int, dict] = {}
    if host is not None:
        for porta in host.findall("ports/port"):
            if porta.get("protocol") != "tcp":
                continue
            st = porta.find("state")
            if st is None:
                continue
            estados[int(porta.get("portid"))] = {"estado": st.get("state"), "razao": st.get("reason")}
    faltando = [p for p in portas if p not in estados]
    erro = None
    if not terminou:
        erro = "varredura não terminou com sucesso" + (f" ({fim.get('errormsg')})" if fim is not None and fim.get("errormsg") else "")
    elif host is None:
        erro = "host ausente no XML"
    elif faltando:
        erro = f"portas sem estado individual: {faltando}"
    return {"completa": terminou and host is not None and not faltando,
            "portas": {str(p): v for p, v in sorted(estados.items())},
            "faltando": faltando, "erro": erro}


# ----------------------------------------------------------------------------- curl
def executar_curl(url: str, *, ca: str | None = None, resolver: str | None = None,
                  marcadores: list[str] | None = None, metodo: str = "GET",
                  timeout_conexao: int = 4, timeout_total: int = 8) -> dict:
    """Uma requisição curl com metadados (via -w '%{json}'). Nunca usa -k."""
    marcadores = marcadores or []
    with tempfile.NamedTemporaryFile(prefix="corpo_", delete=False) as tmp:
        caminho_corpo = tmp.name
    cmd = ["curl", "-sS", "--path-as-is", "-X", metodo,
           "--connect-timeout", str(timeout_conexao), "--max-time", str(timeout_total),
           "-o", caminho_corpo, "-w", "%{json}"]
    if ca:
        cmd += ["--cacert", ca]
    if resolver:
        cmd += ["--resolve", resolver]
    cmd.append(url)

    inicio = time.monotonic()
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_total + 5)
        rc, saida, erro = proc.returncode, proc.stdout, proc.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as exc:
        rc, saida, erro = None, "", f"{type(exc).__name__}: {exc}"
    duracao = round(time.monotonic() - inicio, 3)

    try:
        with open(caminho_corpo, "rb") as f:
            corpo = f.read()
    finally:
        os.unlink(caminho_corpo)
    try:
        meta = json.loads(saida) if saida.strip() else {}
    except json.JSONDecodeError:
        meta = {}

    return resumir_curl(rc, meta, corpo, marcadores, cmd=cmd, stderr=erro, duracao=duracao)


def resumir_curl(rc: int | None, meta: dict, corpo: bytes, marcadores: list[str], *,
                 cmd: list[str] | None = None, stderr: str = "", duracao: float = 0.0) -> dict:
    """Normaliza o resultado de uma requisição (separado para permitir testes sem rede)."""
    texto = corpo.decode("utf-8", errors="replace")
    status = int(meta.get("http_code") or meta.get("response_code") or 0)
    conectou = bool(meta.get("num_connects")) or float(meta.get("time_connect") or 0) > 0
    return {
        "url": cmd[-1] if cmd else meta.get("url_effective"),
        "comando": cmd,
        "codigo_saida": rc,
        "erro": meta.get("errormsg") or stderr or None,
        "conectou": conectou,                      # handshake TCP concluído
        "resposta_http": status > 0,               # cabeçalho HTTP recebido
        "status_http": status,
        "falha_tls": rc in CURL_FALHAS_TLS,
        "ssl_verify_result": meta.get("ssl_verify_result"),
        "marcadores": {m: (m in texto) for m in marcadores},
        "tamanho_corpo": len(corpo),
        "trecho_corpo": texto[:TRECHO_MAX],
        "tempo_total_s": meta.get("time_total"),
        "duracao_s": duracao,
    }


# ----------------------------------------------------------------------------- ambiente
def versao_ferramenta(cmd: list[str]) -> str | None:
    if shutil.which(cmd[0]) is None:
        return None
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    linhas = (proc.stdout or proc.stderr).strip().splitlines()
    return linhas[0] if linhas else None


def enderecos_locais() -> list[str]:
    """Endereços IPv4 das interfaces do namespace em que o verificador roda."""
    try:
        proc = subprocess.run(["ip", "-4", "-o", "addr", "show"], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return []
    ips = []
    for linha in proc.stdout.splitlines():
        partes = linha.split()
        if "inet" in partes:
            ips.append(partes[partes.index("inet") + 1].split("/")[0])
    return ips
