#!/usr/bin/env python3
"""Comparação com o gabarito (T23). PLANEJAMENTO §6.4.

Para cada execução da matriz confronta três fontes:
  1. o relatório do verificador (visão externa, cega);
  2. o gabarito esperado (experimento/gabarito_esperado.json = tabela §6.2);
  3. o "estado real", derivado de forma independente do docker inspect e das regras do
     iptables coletadas por coletar_gabarito.sh (visão interna, nunca vista pelo verificador).

Saídas no diretório da matriz: resumo.csv (uma linha por execução), resumo.md (tabela para
os slides/relatório) e metricas.json (VP/VN/FP/FN, inconclusivos, concordância, durações).

Uso: python3 experimento/comparar_gabarito.py resultados/matriz_<ts>
"""
from __future__ import annotations

import csv
import glob
import json
import os
import re
import statistics
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(RAIZ, "verificador"))
from regras import classificar  # noqa: E402  (mesma regra global do verificador)

REQS = ("R1", "R2", "R3", "R4", "R5")
ORDEM = ["c0", "c1", "c1-m0-drop", "c1-m0-reject", "c1-m1", "c1-m2-drop", "c1-m2-reject",
         "c1-m3", "c2", "c3", "c4", "vproxy"]
RE_REGRA_LAB = re.compile(r'--comment "?lab-csi308:([\w-]+)"?')
RE_CONTADOR = re.compile(r"-c (\d+) (\d+)")


# ----------------------------------------------------------------------------- leitura
def ler_json(caminho, padrao=None):
    try:
        with open(caminho, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, json.JSONDecodeError):
        return padrao


def regras_lab(dir_gabarito: str) -> dict[str, dict]:
    """Regras do laboratório (comentário lab-csi308:*) com pacotes/bytes, por chain."""
    achadas = {}
    for chain in ("INPUT", "DOCKER-USER"):
        try:
            with open(os.path.join(dir_gabarito, f"iptables_{chain}.txt"), encoding="utf-8") as f:
                linhas = f.read().splitlines()
        except OSError:
            continue
        for linha in linhas:
            m, c = RE_REGRA_LAB.search(linha), RE_CONTADOR.search(linha)
            if m:
                achadas[m.group(1)] = {"chain": chain, "pacotes": int(c.group(1)) if c else None,
                                       "bytes": int(c.group(2)) if c else None}
    return achadas


def estado_real(dir_gabarito: str) -> dict:
    """Fatos do lado de dentro, a partir do docker inspect e do iptables."""
    conts = {}
    for c in ler_json(os.path.join(dir_gabarito, "docker_inspect.json"), []) or []:
        servico = (c.get("Config", {}).get("Labels") or {}).get("com.docker.compose.service")
        if servico:
            conts[servico] = c

    def publicacoes(servico, porta):
        c = conts.get(servico) or {}
        return (c.get("HostConfig", {}).get("PortBindings") or {}).get(f"{porta}/tcp") or []

    def rodando(servico):
        return bool((conts.get(servico) or {}).get("State", {}).get("Running"))

    def montagem(servico, destino):
        for m in (conts.get(servico) or {}).get("Mounts") or []:
            if m.get("Destination") == destino:
                return os.path.basename(m.get("Source", ""))
        return None

    fw = regras_lab(dir_gabarito)
    api_ext = [p for p in publicacoes("api", 8090) if p.get("HostIp") not in ("127.0.0.1", "::1")]
    return {
        "api_rodando": rodando("api"),
        "nginx_rodando": rodando("nginx"),
        "api_8090_publicada": [f"{p.get('HostIp') or '*'}:{p.get('HostPort')}" for p in publicacoes("api", 8090)],
        "api_8090_publicada_externa": bool(api_ext) and rodando("api"),
        "m2_ativa": any(k.startswith("M2") for k in fw),
        "nginx_80_publicada": bool(publicacoes("nginx", 80)) and rodando("nginx"),
        "certificado": montagem("nginx", "/etc/nginx/certs/servidor.crt"),
        "restricao": montagem("nginx", "/etc/nginx/snippets/restricao-interno.inc"),
        "regras_lab": fw,
    }


def derivar_vetor(e: dict) -> str:
    """Resultado que cada requisito DEVERIA ter, dado só o estado real (independe da tabela)."""
    cert_ok = e["certificado"] == "ecommerce.lab.crt"
    r2 = "A" if cert_ok else "R"
    r1 = "I" if not cert_ok else ("A" if e["api_rodando"] and e["nginx_rodando"] else "R")
    exposta = e["api_8090_publicada_externa"] and not e["m2_ativa"]
    r3 = "R" if exposta else ("A" if r1 == "A" else "I")
    r4 = "R" if e["nginx_80_publicada"] else "A"
    r5 = "I" if not cert_ok else ("R" if e["restricao"] != "restricao-interno.inc" else "A")
    return r1 + r2 + r3 + r4 + r5


# ----------------------------------------------------------------------------- comparação
def classe(esperado: str, obtido: str) -> str:
    """Matriz de confusão no nível global; a classe positiva é 'violação' (REPROVADO)."""
    if obtido == "INCONCLUSIVO":
        return "INC"
    if esperado == "REPROVADO":
        return "VP" if obtido == "REPROVADO" else "FN"
    return "FP" if obtido == "REPROVADO" else "VN"


def media_dp(valores):
    v = [x for x in valores if isinstance(x, (int, float))]
    if not v:
        return None, None
    return round(statistics.mean(v), 3), round(statistics.stdev(v), 3) if len(v) > 1 else 0.0


def comparar(dir_matriz: str) -> dict:
    esperado = ler_json(os.path.join(RAIZ, "experimento", "gabarito_esperado.json"), {})
    linhas = []
    for run in sorted(glob.glob(os.path.join(dir_matriz, "r*_*"))):
        exe = ler_json(os.path.join(run, "execucao.json"))
        if not exe:
            continue
        cfg = exe["config"]
        rel = ler_json(os.path.join(run, "relatorio.json"), {})
        reqs = rel.get("requisitos", {})
        vetor_v = "".join(reqs.get(r, {}).get("resultado", "-") for r in REQS)
        global_v = rel.get("global", "ERRO")
        e_antes = estado_real(os.path.join(run, "gabarito_antes"))
        depois = regras_lab(os.path.join(run, "gabarito_depois"))
        vetor_real = derivar_vetor(e_antes)
        global_real = classificar({r: {"resultado": x} for r, x in zip(REQS, vetor_real)})
        esp = esperado.get(cfg, {})
        contadores = {k: {"chain": v["chain"],
                          "pacotes_durante": (v["pacotes"] or 0) - ((e_antes["regras_lab"].get(k) or {}).get("pacotes") or 0)}
                      for k, v in depois.items()}
        linhas.append({
            "repeticao": exe["repeticao"], "config": cfg, "aplicou": exe["aplicou"],
            "vetor_esperado": esp.get("vetor"), "global_esperado": esp.get("global"),
            "vetor_verificador": vetor_v, "global_verificador": global_v,
            "vetor_estado_real": vetor_real, "global_estado_real": global_real,
            "verificador_igual_esperado": vetor_v == esp.get("vetor"),
            "estado_real_igual_esperado": vetor_real == esp.get("vetor"),
            "classe": classe(esp.get("global"), global_v),
            "precondicoes_ok": all(p.get("ok") for p in rel.get("precondicoes", [])) if rel else False,
            "duracao_verificador_s": rel.get("metadados", {}).get("duracao_s"),
            "aplicar_s": exe.get("aplicar_s"), "total_s": exe.get("total_s"),
            "contadores_regras": contadores,
            "api_8090_publicada": ",".join(e_antes["api_8090_publicada"]) or "-",
        })
    linhas.sort(key=lambda l: (l["repeticao"], ORDEM.index(l["config"]) if l["config"] in ORDEM else 99))

    # ------------------------------------------------------------ métricas
    classes = [l["classe"] for l in linhas]
    celulas = sum(len(REQS) for _ in linhas)
    iguais = sum(a == b for l in linhas for a, b in zip(l["vetor_verificador"], l["vetor_esperado"] or ""))
    viol_esp = sum(l["vetor_esperado"].count("R") for l in linhas if l["vetor_esperado"])
    viol_det = sum(1 for l in linhas for a, b in zip(l["vetor_verificador"], l["vetor_esperado"] or "")
                   if a == b == "R")
    por_config = {}
    for cfg in ORDEM:
        ls = [l for l in linhas if l["config"] == cfg]
        if not ls:
            continue
        m, dp = media_dp([l["duracao_verificador_s"] for l in ls])
        mt, dpt = media_dp([l["total_s"] for l in ls])
        cont = {}
        for l in ls:
            for k, v in l["contadores_regras"].items():
                cont.setdefault(k, []).append(v["pacotes_durante"])
        por_config[cfg] = {
            "descricao": esperado.get(cfg, {}).get("descricao"),
            "esperado": esperado.get(cfg, {}).get("global"),
            "vetor_esperado": esperado.get(cfg, {}).get("vetor"),
            "globais_verificador": [l["global_verificador"] for l in ls],
            "vetores_verificador": sorted({l["vetor_verificador"] for l in ls}),
            "consistente": len({l["vetor_verificador"] for l in ls}) == 1,
            "todas_iguais_esperado": all(l["verificador_igual_esperado"] for l in ls),
            "estado_real_igual_esperado": all(l["estado_real_igual_esperado"] for l in ls),
            "duracao_verificador_media_s": m, "duracao_verificador_dp_s": dp,
            "duracao_total_media_s": mt, "duracao_total_dp_s": dpt,
            "pacotes_nas_regras_por_execucao": cont,
            "repeticoes": len(ls),
        }
    metricas = {
        "execucoes": len(linhas),
        "globais": {k: classes.count(k) for k in ("VP", "VN", "FP", "FN", "INC")},
        "acuracia_global": round(sum(c in ("VP", "VN") for c in classes) / len(classes), 4) if classes else None,
        "concordancia_por_requisito": {"iguais": iguais, "total": celulas,
                                       "taxa": round(iguais / celulas, 4) if celulas else None},
        "violacoes_por_requisito": {"esperadas": viol_esp, "detectadas": viol_det},
        "requisitos_inconclusivos": sum(l["vetor_verificador"].count("I") for l in linhas),
        "precondicoes_falharam": sum(not l["precondicoes_ok"] for l in linhas),
        "estado_real_concorda_com_tabela": sum(l["estado_real_igual_esperado"] for l in linhas),
        "configuracoes_inconsistentes": [c for c, v in por_config.items() if not v["consistente"]],
        "duracao_matriz_s": (ler_json(os.path.join(dir_matriz, "matriz.json"), {}) or {}).get("duracao_matriz_s"),
        "por_config": por_config,
    }
    return {"linhas": linhas, "metricas": metricas}


# ----------------------------------------------------------------------------- saída
def escrever(dir_matriz: str, res: dict) -> None:
    linhas, met = res["linhas"], res["metricas"]
    campos = ["repeticao", "config", "global_esperado", "global_verificador", "global_estado_real",
              "vetor_esperado", "vetor_verificador", "vetor_estado_real", "classe",
              "verificador_igual_esperado", "precondicoes_ok", "duracao_verificador_s", "aplicar_s",
              "total_s", "api_8090_publicada", "contadores_regras"]
    with open(os.path.join(dir_matriz, "resumo.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=campos, extrasaction="ignore")
        w.writeheader()
        for l in linhas:
            w.writerow({**l, "contadores_regras": ";".join(f"{k}={v['pacotes_durante']}"
                                                          for k, v in l["contadores_regras"].items())})
    with open(os.path.join(dir_matriz, "metricas.json"), "w", encoding="utf-8") as f:
        json.dump(met, f, ensure_ascii=False, indent=2)

    g = met["globais"]
    md = [f"# Resultado da matriz ({met['execucoes']} execuções)", "",
          f"- **Globais**: VP {g['VP']} · VN {g['VN']} · FP {g['FP']} · FN {g['FN']} · inconclusivos {g['INC']}"
          f" — acurácia {met['acuracia_global']:.0%}" if met["acuracia_global"] is not None else "- sem execuções",
          f"- **Requisitos**: {met['concordancia_por_requisito']['iguais']}/{met['concordancia_por_requisito']['total']}"
          f" iguais ao esperado; violações detectadas {met['violacoes_por_requisito']['detectadas']}"
          f"/{met['violacoes_por_requisito']['esperadas']}; {met['requisitos_inconclusivos']} requisitos inconclusivos"
          " (previstos na tabela: C3 e C4)",
          f"- **Estado real × tabela**: {met['estado_real_concorda_com_tabela']}/{met['execucoes']} execuções"
          " com o laboratório na configuração pretendida",
          f"- **Pré-condições falharam**: {met['precondicoes_falharam']} · configurações inconsistentes entre"
          f" repetições: {', '.join(met['configuracoes_inconsistentes']) or 'nenhuma'}",
          f"- **Duração total da matriz**: {met['duracao_matriz_s']} s", "",
          "| # | Configuração | Esperado | Verificador (por repetição) | R1..R5 | Verificador (média ± dp) | Pacotes na regra |",
          "|---|---|---|---|---|---|---|"]
    for i, (cfg, v) in enumerate(met["por_config"].items(), 1):
        pac = "; ".join(f"{k}: {'/'.join(map(str, p))}" for k, p in v["pacotes_nas_regras_por_execucao"].items()) or "—"
        ok = "✅" if v["todas_iguais_esperado"] else "❌"
        md.append(f"| {i} | {v['descricao']} | {v['esperado']} | {' / '.join(v['globais_verificador'])} {ok} |"
                  f" {', '.join(v['vetores_verificador'])} | {v['duracao_verificador_media_s']} ± {v['duracao_verificador_dp_s']} s |"
                  f" {pac} |")
    md += ["", "VP = violação detectada; VN = conforme aprovado; FP = conforme reprovado; FN = violação aprovada.",
           "Pacotes na regra = pacotes que casaram com a regra do laboratório durante a verificação, por repetição."]
    with open(os.path.join(dir_matriz, "resumo.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md) + "\n")


def main(argv=None) -> int:
    argv = argv if argv is not None else sys.argv[1:]
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    res = comparar(argv[0])
    escrever(argv[0], res)
    with open(os.path.join(argv[0], "resumo.md"), encoding="utf-8") as f:
        print(f.read())
    m = res["metricas"]
    return 0 if m["globais"]["FP"] == m["globais"]["FN"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
