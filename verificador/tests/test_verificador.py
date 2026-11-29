"""Testes unitários do verificador (T20). Sem rede, sem root: só fixtures.

Executar a partir da raiz do repositório:
  python3 -m unittest discover -s verificador/tests -v
"""
import os
import sys
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(AQUI))

import coleta  # noqa: E402
import regras  # noqa: E402
from verificador import variantes_bypass  # noqa: E402

PORTAS = [80, 443, 8090]
M_LEG = "Notebook Dell Inspiron"
M_INT = "LAB-DIAG-MARCADOR-FICTICIO-7f3a"


def nmap(nome):
    with open(os.path.join(AQUI, "fixtures", nome), encoding="utf-8") as f:
        return coleta.analisar_nmap_xml(f.read(), PORTAS)


# Fábricas de evidências curl (mesmo formato produzido por coleta.executar_curl)
def http(status, corpo=b"", conectou=True):
    return coleta.resumir_curl(0, {"http_code": status, "num_connects": int(conectou)}, corpo, [M_LEG, M_INT])


def falha(rc, conectou=False):
    meta = {"http_code": 0, "num_connects": int(conectou), "errormsg": f"erro simulado {rc}"}
    return coleta.resumir_curl(rc, meta, b"", [M_LEG, M_INT])


OK_LEG = http(200, f'[{{"nome":"{M_LEG}"}}]'.encode())
VAZOU = http(200, f'{{"marcador":"{M_INT}"}}'.encode())
NEGADO = http(403, b"<html><title>403 Forbidden</title></html>")
RECUSADA, TIMEOUT, CERT_RUIM = falha(7), falha(28), falha(60, conectou=True)
ra = {"resultado": "A", "motivo": ""}
rr = {"resultado": "R", "motivo": ""}
ri = {"resultado": "I", "motivo": ""}


class TestNmapXml(unittest.TestCase):
    def test_c0_completa(self):
        n = nmap("c0.xml")
        self.assertTrue(n["completa"])
        self.assertEqual(n["portas"]["443"], {"estado": "open", "razao": "syn-ack"})
        self.assertEqual(regras.estado_porta(n, 8090), "fechada")
        self.assertEqual(regras.estado_porta(n, 443), "aberta")

    def test_filtered_conta_como_fechada(self):
        n = nmap("m2_drop.xml")
        self.assertEqual(n["portas"]["8090"]["estado"], "filtered")
        self.assertEqual(regras.estado_porta(n, 8090), "fechada")

    def test_varredura_sem_runstats_incompleta(self):
        n = nmap("incompleta.xml")
        self.assertFalse(n["completa"])
        self.assertIn(8090, n["faltando"])

    def test_exit_error_incompleta(self):
        n = nmap("erro.xml")
        self.assertFalse(n["completa"])
        self.assertIn("falha simulada", n["erro"])

    def test_extraports_sem_evidencia_individual(self):
        n = nmap("extraports.xml")
        self.assertFalse(n["completa"])
        self.assertEqual(n["faltando"], [80, 8090])

    def test_xml_invalido_ou_vazio(self):
        self.assertFalse(coleta.analisar_nmap_xml("<nmaprun", PORTAS)["completa"])
        self.assertEqual(coleta.analisar_nmap_xml("", PORTAS)["erro"], "XML vazio ou ausente")


class TestCurl(unittest.TestCase):
    def test_resumo(self):
        self.assertTrue(OK_LEG["resposta_http"])
        self.assertTrue(OK_LEG["marcadores"][M_LEG])
        self.assertFalse(RECUSADA["conectou"])
        self.assertTrue(CERT_RUIM["falha_tls"])
        self.assertFalse(TIMEOUT["resposta_http"])


class TestR1R2(unittest.TestCase):
    def test_r1(self):
        self.assertEqual(regras.avaliar_r1(OK_LEG, M_LEG)["resultado"], "A")
        self.assertEqual(regras.avaliar_r1(http(502), M_LEG)["resultado"], "R")
        self.assertEqual(regras.avaliar_r1(http(200, b"[]"), M_LEG)["resultado"], "R")
        self.assertEqual(regras.avaliar_r1(CERT_RUIM, M_LEG)["resultado"], "I")
        self.assertEqual(regras.avaliar_r1(RECUSADA, M_LEG)["resultado"], "I")

    def test_r2(self):
        self.assertEqual(regras.avaliar_r2(OK_LEG)["resultado"], "A")
        self.assertEqual(regras.avaliar_r2(http(502))["resultado"], "A")   # TLS ok, app falhou
        self.assertEqual(regras.avaliar_r2(CERT_RUIM)["resultado"], "R")
        self.assertEqual(regras.avaliar_r2(falha(35, conectou=True))["resultado"], "I")
        self.assertEqual(regras.avaliar_r2(RECUSADA)["resultado"], "I")


class TestR3(unittest.TestCase):
    def test_resposta_direta_reprova_mesmo_com_r1_falho(self):
        r = regras.avaliar_r3(nmap("c1.xml"), VAZOU, 8090, M_INT, rr)
        self.assertEqual(r["resultado"], "R")
        self.assertIn("marcador", r["motivo"])

    def test_aberta_e_conexao_aceita_sem_http(self):
        self.assertEqual(regras.avaliar_r3(nmap("c1.xml"), falha(52, conectou=True), 8090, M_INT, ra)["resultado"], "R")

    def test_divergencia_aberta_sem_conexao(self):
        r = regras.avaliar_r3(nmap("c1.xml"), RECUSADA, 8090, M_INT, ra)
        self.assertEqual(r["resultado"], "I")
        self.assertIn("divergência", r["motivo"])

    def test_divergencia_filtrada_com_resposta_reprova_e_anota(self):
        r = regras.avaliar_r3(nmap("m2_drop.xml"), VAZOU, 8090, M_INT, ra)
        self.assertEqual(r["resultado"], "R")
        self.assertIn("divergência", r["motivo"])

    def test_divergencia_fechada_com_conexao(self):
        self.assertEqual(regras.avaliar_r3(nmap("c0.xml"), falha(52, conectou=True), 8090, M_INT, ra)["resultado"], "I")

    def test_fechada_aprova_so_com_r1_aprovado(self):
        self.assertEqual(regras.avaliar_r3(nmap("c0.xml"), RECUSADA, 8090, M_INT, ra)["resultado"], "A")
        self.assertEqual(regras.avaliar_r3(nmap("m2_drop.xml"), TIMEOUT, 8090, M_INT, ra)["resultado"], "A")
        self.assertEqual(regras.avaliar_r3(nmap("c0.xml"), RECUSADA, 8090, M_INT, rr)["resultado"], "I")
        self.assertEqual(regras.avaliar_r3(nmap("c0.xml"), RECUSADA, 8090, M_INT, ri)["resultado"], "I")

    def test_porta_ausente(self):
        self.assertEqual(regras.avaliar_r3(nmap("incompleta.xml"), RECUSADA, 8090, M_INT, ra)["resultado"], "I")


class TestR4(unittest.TestCase):
    def test_r4(self):
        self.assertEqual(regras.avaliar_r4(nmap("c2.xml"), http(200))["resultado"], "R")
        self.assertEqual(regras.avaliar_r4(nmap("c2.xml"), http(301))["resultado"], "R")   # redirect também é HTTP
        self.assertEqual(regras.avaliar_r4(nmap("c0.xml"), RECUSADA)["resultado"], "A")
        self.assertEqual(regras.avaliar_r4(nmap("c2.xml"), falha(52, conectou=True))["resultado"], "I")
        self.assertEqual(regras.avaliar_r4(nmap("extraports.xml"), RECUSADA)["resultado"], "I")


class TestR5(unittest.TestCase):
    VARS_OK = {"maiusculas": NEGADO, "percent_encoding": NEGADO}

    def test_r5(self):
        self.assertEqual(regras.avaliar_r5(NEGADO, self.VARS_OK, M_INT)["resultado"], "A")
        self.assertEqual(regras.avaliar_r5(VAZOU, self.VARS_OK, M_INT)["resultado"], "R")
        self.assertEqual(regras.avaliar_r5(http(404), self.VARS_OK, M_INT)["resultado"], "R")
        self.assertEqual(regras.avaliar_r5(http(403, M_INT.encode()), {}, M_INT)["resultado"], "R")
        self.assertEqual(regras.avaliar_r5(CERT_RUIM, {}, M_INT)["resultado"], "I")
        self.assertEqual(regras.avaliar_r5(RECUSADA, {}, M_INT)["resultado"], "I")

    def test_bypass_que_vaza_reprova(self):
        r = regras.avaliar_r5(NEGADO, {"maiusculas": NEGADO, "percent_encoding": VAZOU}, M_INT)
        self.assertEqual(r["resultado"], "R")
        self.assertIn("percent_encoding", r["motivo"])

    def test_bypass_sem_marcador_nao_reprova(self):
        # variante com outro status (ex.: 404 ou 400) não é vazamento
        self.assertEqual(regras.avaliar_r5(NEGADO, {"ponto": http(404), "x": http(400)}, M_INT)["resultado"], "A")

    def test_variantes_geradas(self):
        v = variantes_bypass("/api/interno/diagnostico", "interno")
        self.assertEqual(v["parametro_matriz"], "/api/interno;x=1/diagnostico")
        self.assertEqual(v["maiusculas"], "/api/INTERNO/diagnostico")
        self.assertEqual(v["percent_encoding"], "/api/%69nterno/diagnostico")
        self.assertEqual(v["barra_dupla"], "/api//interno/diagnostico")
        self.assertEqual(variantes_bypass("/x", "interno"), {})


class TestGlobal(unittest.TestCase):
    def test_classificar(self):
        self.assertEqual(regras.classificar({"R1": ra, "R2": ra}), "APROVADO")
        self.assertEqual(regras.classificar({"R1": ra, "R2": ri}), "INCONCLUSIVO")
        self.assertEqual(regras.classificar({"R1": ri, "R2": rr}), "REPROVADO")

    def test_precondicao_anula_tudo(self):
        anulado = regras.anular_por_precondicao({"R1": ra, "R3": rr}, ["varredura_completa"])
        self.assertEqual(regras.classificar(anulado), "INCONCLUSIVO")
        self.assertEqual(anulado["R3"]["resultado_sem_precondicao"], "R")


class TestGabaritoSintetico(unittest.TestCase):
    """Evidências típicas de cada configuração (como observadas em validar_cenarios) devem
    reproduzir exatamente a linha do PLANEJAMENTO §6.2."""

    CASOS = {
        # config: (xml, curl_https_legitimo, curl_8090, curl_80, curl_r5, esperado R1..R5, global)
        "C0":           ("c0.xml",      OK_LEG,    RECUSADA, RECUSADA, NEGADO,    "AAAAA", "APROVADO"),
        "C1":           ("c1.xml",      OK_LEG,    VAZOU,    RECUSADA, NEGADO,    "AARAA", "REPROVADO"),
        "C1+M0":        ("c1.xml",      OK_LEG,    VAZOU,    RECUSADA, NEGADO,    "AARAA", "REPROVADO"),
        "C1+M1":        ("c0.xml",      OK_LEG,    RECUSADA, RECUSADA, NEGADO,    "AAAAA", "APROVADO"),
        "C1+M2 DROP":   ("m2_drop.xml", OK_LEG,    TIMEOUT,  RECUSADA, NEGADO,    "AAAAA", "APROVADO"),
        "C1+M2 REJECT": ("c0.xml",      OK_LEG,    RECUSADA, RECUSADA, NEGADO,    "AAAAA", "APROVADO"),
        "C2":           ("c2.xml",      OK_LEG,    RECUSADA, http(200), NEGADO,   "AAARA", "REPROVADO"),
        "C3":           ("c0.xml",      CERT_RUIM, RECUSADA, RECUSADA, CERT_RUIM, "IRIAI", "REPROVADO"),
        "C4":           ("c0.xml",      http(502), RECUSADA, RECUSADA, NEGADO,    "RAIAA", "REPROVADO"),
        "V-proxy":      ("c0.xml",      OK_LEG,    RECUSADA, RECUSADA, VAZOU,     "AAAAR", "REPROVADO"),
    }

    def test_matriz(self):
        for cfg, (xml, leg, d8090, d80, r5, esperado, glob) in self.CASOS.items():
            with self.subTest(cfg=cfg):
                n = nmap(xml)
                r1 = regras.avaliar_r1(leg, M_LEG)
                reqs = {"R1": r1, "R2": regras.avaliar_r2(leg),
                        "R3": regras.avaliar_r3(n, d8090, 8090, M_INT, r1),
                        "R4": regras.avaliar_r4(n, d80), "R5": regras.avaliar_r5(r5, {}, M_INT)}
                obtido = "".join(reqs[k]["resultado"] for k in ("R1", "R2", "R3", "R4", "R5"))
                self.assertEqual(obtido, esperado, {k: v["motivo"] for k, v in reqs.items()})
                self.assertEqual(regras.classificar(reqs), glob)


if __name__ == "__main__":
    unittest.main()
