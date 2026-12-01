# Índice Geral da Documentação — Top Training

Todos os documentos de consulta técnica, especificações, guias de IA e planos de melhoria do projeto estão centralizados nesta pasta **`docs/`**:

---

## Documento Mestre (Ponto de Partida para o Relatório)
- **[RELATORIO_EVOLUCAO_TECNICA_COMPLETA.md](RELATORIO_EVOLUCAO_TECNICA_COMPLETA.md)** — Compilado técnico completo: linha do tempo do projeto, justificativa técnica de todas as trocas de IA (**YOLOv8 $\to$ WASB**, **Manual $\to$ 14 Keypoints**, **Filtro Físico Anti-Rebatida**), tabelas de benchmarks reais, comparação **App PC vs. App iOS (iPhone SE 2)**, análise CPU/GPU/NPU/Serverless e trabalhos futuros.

---

## `01_arquitetura_e_especificacoes/` — Arquitetura, Interface e Requisitos
- [escopo.md](01_arquitetura_e_especificacoes/escopo.md) — Escopo inicial e objetivos do projeto.
- [arquitetura.md](01_arquitetura_e_especificacoes/arquitetura.md) — Arquitetura conceitual inicial do motor de visão computacional.
- [arquitetura_app_js.md](01_arquitetura_e_especificacoes/arquitetura_app_js.md) — Decisões arquiteturais do App Web (FastAPI + Vanilla JS).
- [project_specs.md](01_arquitetura_e_especificacoes/project_specs.md) — Especificação técnica completa: linguagens por subsistema, fluxograma Mermaid, equações de cálculo e avaliação dos modelos nos 5 vídeos gravados.
- [interface_app.md](01_arquitetura_e_especificacoes/interface_app.md) — Especificação da interface *Stealth Dark Minimal* (paleta, viewport `100vh`, fluxo das telas e API).
- **Diagramas em Alta Resolução (300 DPI):**
  - [arquitetura_geral.png](01_arquitetura_e_especificacoes/arquitetura_geral.png)
  - [arquitetura_detalhada.png](01_arquitetura_e_especificacoes/arquitetura_detalhada.png)
  - [arquitetura_completa.png](01_arquitetura_e_especificacoes/arquitetura_completa.png)

---

## `02_ia_modelos_e_treino/` — Modelos de IA, Datasets e Google Colab
- [treino_modelo.md](02_ia_modelos_e_treino/treino_modelo.md) — Roteiro de extração de frames, anotação no Roboflow e treinamento do YOLOv8 customizado.
- [roteiro.md](02_ia_modelos_e_treino/roteiro.md) — Roteiro de testes e validação experimental.
- [colab_setup_wasb_court.md](02_ia_modelos_e_treino/colab_setup_wasb_court.md) — Guia completo do **WASB (3 frames)** + **TennisCourtDetector (14 keypoints)** no Google Colab, validação visual/numérica e exportação para **CoreML FP16**.

---

## `03_planos_de_melhoria_e_ios/` — Planos de Melhoria e Projeto iOS
- [plano_acao_latencia_video.md](03_planos_de_melhoria_e_ios/plano_acao_latencia_video.md) — Plano técnico de otimização de latência e transmissão de vídeo.
- [plano_evolucao_ios.md](03_planos_de_melhoria_e_ios/plano_evolucao_ios.md) — Comparativo estratégico para migração iOS e inventário *clean* (o que aproveitar vs. o que descartar).
- [projeto_ios_top_training.md](03_planos_de_melhoria_e_ios/projeto_ios_top_training.md) — Especificação detalhada do projeto iOS: requisitos por geração de iPhone (iPhone 8 ao 16 Pro), matriz de responsabilidades Swift, orçamento de latência (`< 20 ms`) e gestão térmica.
- [plano_acao_iphone_se2.md](03_planos_de_melhoria_e_ios/plano_acao_iphone_se2.md) — Sequência prática de 6 ações para compilar no GitHub Actions (`macos-14`) e testar no **iPhone SE 2**.

---

## `Entrega_2/` — Relatórios Acadêmicos (LaTeX / PDF)
- [PI_entrega_2.tex](Entrega_2/PI_entrega_2.tex) — Relatório LaTeX da Entrega 2 (com figuras em `Entrega_2/img/`).
- [Projeto_integrador_rel_1.md](Entrega_2/Projeto_integrador_rel_1.md) — Transcrição em Markdown do Relatório 1.
