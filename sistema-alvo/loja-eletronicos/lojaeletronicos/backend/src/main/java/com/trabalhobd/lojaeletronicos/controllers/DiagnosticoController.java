package com.trabalhobd.lojaeletronicos.controllers;

import java.util.LinkedHashMap;
import java.util.Map;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Rota interna FICTÍCIA criada para o experimento de Segurança em Redes (CSI308).
 *
 * Simula um endpoint de gerenciamento/diagnóstico que não deve ser alcançável de fora:
 * o Nginx nega /api/interno/** com 403, mas, se a porta da API (8090) for publicada no host
 * (cenário C1), a rota responde diretamente, contornando o proxy.
 *
 * Todos os valores são fictícios. O marcador permite ao verificador detectar o vazamento
 * sem depender de dados reais.
 */
@RestController
@RequestMapping("/interno")
public class DiagnosticoController {

    static final String MARCADOR = "LAB-DIAG-MARCADOR-FICTICIO-7f3a";

    @GetMapping("/diagnostico")
    public ResponseEntity<Map<String, Object>> diagnostico() {
        Map<String, Object> corpo = new LinkedHashMap<>();
        corpo.put("marcador", MARCADOR);
        corpo.put("servico", "lojaeletronicos-api");
        corpo.put("ambiente", "laboratorio");
        corpo.put("aviso", "dados ficticios para experimento academico");
        corpo.put("banco", Map.of("host", "db-ficticio.interno", "usuario", "usuario_ficticio"));
        corpo.put("token_admin", "TOKEN-FICTICIO-0000");
        return ResponseEntity.ok(corpo);
    }
}
