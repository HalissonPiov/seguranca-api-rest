#!/usr/bin/env python3
"""Verificador de exposição da API REST (T17–T19). Ver docs/PLANEJAMENTO.md §6.3.

Roda no host cliente (namespace de rede "cliente") e só recebe o que um cliente externo
saberia: alvo, nome do serviço, CA e portas. O rótulo do cenário, se informado, vai apenas
como metadado no relatório e não entra em nenhuma decisão (avaliação cega).

Uso (a partir da raiz do repositório):
  sudo ip netns exec cliente python3 -I verificador/verificador.py \
      --alvo 10.99.0.1 --nome ecommerce.lab --ca lab/certs/ca.crt \
      --origem-esperada 10.99.0.2 --saida resultados/verificacao_x [--rotulo c1]
  (ou: make verificar)

Saída: <saida>/relatorio.json e <saida>/nmap.xml.
Código de saída: 0 APROVADO, 1 REPROVADO, 2 INCONCLUSIVO, 3 erro de uso.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import platform
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import coleta  # noqa: E402
import regras  # noqa: E402

VERSAO_VERIFICADOR = "1.0"
CODIGOS = {"APROVADO": 0, "REPROVADO": 1, "INCONCLUSIVO": 2}


def variantes_bypass(rota: str, segmento: str) -> dict[str, str]:
    """Formas alternativas da rota interna que um parser ingênuo deixaria passar.
    São enviadas literalmente (curl --path-as-is)."""
    antes, sep, depois = rota.partition("/" + segmento)
    if not sep:
        return {}
    seg = segmento
    return {
        "parametro_matriz": f"{antes}/{seg};x=1{depois}",
        "maiusculas": f"{antes}/{seg.upper()}{depois}",
        "percent_encoding": f"{antes}/%{ord(seg[0]):02x}{seg[1:]}{depois}",
        "barra_dupla": f"{antes}//{seg}{depois}",
        "ponto": f"{antes}/./{seg}{depois}",
        "subida_diretorio": f"{antes}/x/../{seg}{depois}",
    }


def argumentos(argv=None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Verificador de exposição da API REST (R1–R5).")
    p.add_argument("--alvo", required=True, help="IP do host Docker visto pelo cliente")
    p.add_argument("--nome", required=True, help="nome do serviço no certificado (ex.: ecommerce.lab)")
    p.add_argument("--ca", required=True, help="certificado da CA confiável (PEM)")
    p.add_argument("--saida", required=True, help="diretório do relatório")
    p.add_argument("--porta-https", type=int, default=443)
    p.add_argument("--porta-http", type=int, default=80)
    p.add_argument("--porta-api", type=int, default=8090)
    p.add_argument("--rota-legitima", default="/api/loja/produtos")
    p.add_argument("--marcador-legitimo", default="Notebook Dell Inspiron")
    p.add_argument("--rota-interna", default="/api/interno/diagnostico", help="rota interna via proxy")
    p.add_argument("--rota-interna-direta", default="/interno/diagnostico", help="mesma rota direto na API")
    p.add_argument("--segmento-interno", default="interno", help="segmento usado nas variantes de bypass")
    p.add_argument("--marcador-interno", default="LAB-DIAG-MARCADOR-FICTICIO-7f3a")
    p.add_argument("--origem-esperada", help="IP que o cliente deve ter (confirma que roda no netns)")
    p.add_argument("--rotulo", help="rótulo do cenário: só metadado, não influencia a decisão")
    return p.parse_args(argv)


def verificar(a: argparse.Namespace) -> dict:
    inicio_total = time.monotonic()
    os.makedirs(a.saida, exist_ok=True)
    portas = sorted({a.porta_http, a.porta_https, a.porta_api})
    base = f"https://{a.nome}"
    resolver_https = f"{a.nome}:{a.porta_https}:{a.alvo}"
    if a.porta_https != 443:
        base += f":{a.porta_https}"

    # ---------------------------------------------------------------- pré-condições (parte 1)
    versoes = {
        "verificador": VERSAO_VERIFICADOR,
        "python": platform.python_version(),
        "nmap": coleta.versao_ferramenta(["nmap", "--version"]),
        "curl": coleta.versao_ferramenta(["curl", "--version"]),
    }
    locais = coleta.enderecos_locais()
    precondicoes = []
    precondicoes.append({"nome": "ferramentas", "ok": bool(versoes["nmap"] and versoes["curl"]),
                         "detalhe": {k: versoes[k] for k in ("nmap", "curl")}})
    precondicoes.append({"nome": "ca_legivel", "ok": os.path.isfile(a.ca) and os.access(a.ca, os.R_OK),
                         "detalhe": a.ca})
    precondicoes.append({"nome": "alvo_nao_local", "ok": a.alvo not in locais,
                         "detalhe": f"alvo {a.alvo}; endereços locais {locais}"})
    if a.origem_esperada:
        precondicoes.append({"nome": "origem_cliente", "ok": a.origem_esperada in locais,
                             "detalhe": f"esperado {a.origem_esperada}; endereços locais {locais}"})

    # ---------------------------------------------------------------- coleta
    nmap = coleta.executar_nmap(a.alvo, portas, os.path.join(a.saida, "nmap.xml"))
    precondicoes.append({"nome": "varredura_completa", "ok": nmap["completa"],
                         "detalhe": nmap["erro"] or "runstats exit=success e todas as portas presentes"})

    ca = a.ca
    r1_curl = coleta.executar_curl(base + a.rota_legitima, ca=ca, resolver=resolver_https,
                                   marcadores=[a.marcador_legitimo])
    direto = coleta.executar_curl(f"http://{a.alvo}:{a.porta_api}{a.rota_interna_direta}",
                                  marcadores=[a.marcador_interno])
    http80 = coleta.executar_curl(f"http://{a.nome}:{a.porta_http}/",
                                  resolver=f"{a.nome}:{a.porta_http}:{a.alvo}")
    r5_curl = coleta.executar_curl(base + a.rota_interna, ca=ca, resolver=resolver_https,
                                   marcadores=[a.marcador_interno])
    variantes = {nome: coleta.executar_curl(base + rota, ca=ca, resolver=resolver_https,
                                            marcadores=[a.marcador_interno])
                 for nome, rota in variantes_bypass(a.rota_interna, a.segmento_interno).items()}

    # ---------------------------------------------------------------- regras
    r1 = regras.avaliar_r1(r1_curl, a.marcador_legitimo)
    requisitos = {
        "R1": r1,
        "R2": regras.avaliar_r2(r1_curl),
        "R3": regras.avaliar_r3(nmap, direto, a.porta_api, a.marcador_interno, r1),
        "R4": regras.avaliar_r4(nmap, http80, a.porta_http),
        "R5": regras.avaliar_r5(r5_curl, variantes, a.marcador_interno),
    }
    falhas = [p["nome"] for p in precondicoes if not p["ok"]]
    if falhas:
        requisitos = regras.anular_por_precondicao(requisitos, falhas)
    global_ = regras.classificar(requisitos)

    return {
        "metadados": {
            "inicio_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
            "rotulo_cenario": a.rotulo,
            "nota_rotulo": "metadado apenas; não usado em nenhuma decisão",
            "parametros": {k: v for k, v in vars(a).items() if k != "rotulo"},
            "versoes": versoes,
            "host": platform.node(),
            "duracao_s": round(time.monotonic() - inicio_total, 3),
        },
        "precondicoes": precondicoes,
        "requisitos": requisitos,
        "global": global_,
        "evidencias": {
            "nmap": nmap,
            "R1_R2_https_legitimo": r1_curl,
            "R3_api_direta": direto,
            "R4_http_porta_80": http80,
            "R5_rota_interna_proxy": r5_curl,
            "R5_variantes_bypass": variantes,
        },
    }


def imprimir_resumo(rel: dict) -> None:
    rot = rel["metadados"]["rotulo_cenario"]
    print(f"== Verificador{f' [{rot}]' if rot else ''} — {rel['metadados']['duracao_s']} s")
    for p in rel["precondicoes"]:
        if not p["ok"]:
            print(f"   pré-condição FALHOU: {p['nome']} — {p['detalhe']}")
    portas = rel["evidencias"]["nmap"]["portas"]
    print("   Nmap: " + ", ".join(f"{k}/{v['estado']}" for k, v in portas.items()))
    for req, r in rel["requisitos"].items():
        print(f"   {req}  {r['resultado']}  {r['motivo']}")
    print(f"   GLOBAL: {rel['global']}")


def main(argv=None) -> int:
    try:
        a = argumentos(argv)
    except SystemExit as exc:
        return 3 if exc.code else 0
    rel = verificar(a)
    caminho = os.path.join(a.saida, "relatorio.json")
    with open(caminho, "w", encoding="utf-8") as f:
        json.dump(rel, f, ensure_ascii=False, indent=2)
    # O verificador roda com sudo (ip netns exec); devolve os arquivos ao usuário original.
    uid, gid = os.environ.get("SUDO_UID"), os.environ.get("SUDO_GID")
    if uid and gid:
        for raiz, _, arquivos in os.walk(a.saida):
            for nome in [raiz] + [os.path.join(raiz, f) for f in arquivos]:
                try:
                    os.chown(nome, int(uid), int(gid))
                except OSError:
                    pass
    imprimir_resumo(rel)
    print(f"   relatório: {caminho}")
    return CODIGOS[rel["global"]]


if __name__ == "__main__":
    sys.exit(main())
