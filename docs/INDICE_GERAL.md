# Índice Geral da Documentação — Top Training

Central única de documentação do monorepo **Top Training**, organizada em ordem sequencial de leitura (`00` $\to$ `05`), sem duplicatas.

---

## `00_skills/` — Referência Rápida & Regras do Projeto
- [resume.md](00_skills/resume.md) — Mapa completo de diretórios, arquivos e responsabilidades do monorepo (`app_pc/`, `app_ios/`, `models/`, `docs/`).
- [project_specs.md](00_skills/project_specs.md) — Especificações funcionais, zonas da quadra, regras de pontuação e requisitos.
- [interface_app.md](00_skills/interface_app.md) — Diretrizes de interface (Stealth Dark Minimal, visual Hawk-Eye Minimal Pro e UX de quadra).

---

## `01_resumos/` — Evolução Técnica & Resumos por Tecnologia
- [RELATORIO_EVOLUCAO_TECNICA_COMPLETA.md](01_resumos/RELATORIO_EVOLUCAO_TECNICA_COMPLETA.md) — Relatório consolidado de toda a trajetória técnica (YOLOv8 $\to$ WASB + 14 Keypoints $\to$ iOS CoreML).
- [01_WASB_Rastreamento_Bola.md](01_resumos/01_WASB_Rastreamento_Bola.md) — Rede neural temporal 3-frames (HRNet) no PC e no Apple Neural Engine.
- [02_YOLOv8_e_Roboflow.md](01_resumos/02_YOLOv8_e_Roboflow.md) — Comparativo histórico com YOLOv8 single-frame e anotação no Roboflow.
- [03_TennisCourtDetector_14_Keypoints.md](01_resumos/03_TennisCourtDetector_14_Keypoints.md) — Detecção automática de quadra (14 keypoints + 12 combinações de homografia global).
- [04_Homografia_2D_e_Geometria_Quadra.md](01_resumos/04_Homografia_2D_e_Geometria_Quadra.md) — Conversão perspectiva pixel $\leftrightarrow$ metros ITF (8,23 m $\times$ 11,885 m).
- [05_Fisica_Quiques_AntiRebatida_e_GameEngine.md](01_resumos/05_Fisica_Quiques_AntiRebatida_e_GameEngine.md) — Cinemática de quiques, filtro físico anti-rebatida e motor de pontuação.
- [06_CoreML_Apple_Neural_Engine_e_iOS.md](01_resumos/06_CoreML_Apple_Neural_Engine_e_iOS.md) — Quantização FP16, Apple Neural Engine, XcodeGen, GitHub Actions e Sideloadly.
- [07_OpenCV_PyTorch_NumPy_Pandas_e_Colab.md](01_resumos/07_OpenCV_PyTorch_NumPy_Pandas_e_Colab.md) — Stack científica Python e pipeline de validação no Google Colab.
- [08_FastAPI_FrontEnd_SPA_e_Persistencia.md](01_resumos/08_FastAPI_FrontEnd_SPA_e_Persistencia.md) — Arquitetura do App PC (FastAPI + SPA HTML5/CSS3/JS + JSON local).

---

## `02_arquitetura/` — Arquitetura & Diagramas
- [arquitetura.md](02_arquitetura/arquitetura.md) — Arquitetura de software geral do sistema.
- [arquitetura_app_js.md](02_arquitetura/arquitetura_app_js.md) — Detalhamento da SPA Front-end do App PC.
- [arquitetura_geral.png](02_arquitetura/arquitetura_geral.png) | [arquitetura_detalhada.png](02_arquitetura/arquitetura_detalhada.png) | [arquitetura_completa.png](02_arquitetura/arquitetura_completa.png)
- [generate_architecture_diagrams.py](02_arquitetura/generate_architecture_diagrams.py) — Script Python gerador dos diagramas acima.

---

## `03_ia_e_modelos/` — Treino, Colab & Conversão de Modelos
- [colab_setup_wasb_court.md](03_ia_e_modelos/colab_setup_wasb_court.md) — Guia de validação e exportação CoreML FP16 (WASB + CourtKeypoints) no Google Colab.
- [treino_modelo.md](03_ia_e_modelos/treino_modelo.md) — Histórico de treinamento e métricas do detector de bola.
- [roteiro.md](03_ia_e_modelos/roteiro.md) — Roteiro operacional de testes e validação em vídeo.

---

## `04_planos_e_ideias/` — Planos de Evolução & Roadmap
- [roadmap_novas_ideias.md](04_planos_e_ideias/roadmap_novas_ideias.md) — **Documento vivo:** funcionalidades concluídas no iOS v2 e próximos passos do App PC (Hawk-Eye Minimal Pro + filtro "Só com bola").
- [projeto_ios_top_training.md](04_planos_e_ideias/projeto_ios_top_training.md) — Arquitetura completa do aplicativo nativo iOS.
- [plano_evolucao_ios.md](04_planos_e_ideias/plano_evolucao_ios.md) — Estratégia de evolução Edge AI no iPhone.
- [plano_acao_iphone_se2.md](04_planos_e_ideias/plano_acao_iphone_se2.md) — Plano prático focado no iPhone SE 2 (A13 Bionic / 3 GB RAM).
- [plano_acao_latencia_video.md](04_planos_e_ideias/plano_acao_latencia_video.md) — Otimizações de latência de vídeo e captura.

---

## `05_entregas_ufsc/` — Relatórios Acadêmicos (UFSC)
- [Entrega_2/Projeto_integrador_rel_1.md](05_entregas_ufsc/Entrega_2/Projeto_integrador_rel_1.md) — Relatório da Entrega 1/2 (transição do Robô Coletor para o Top Training).
- [Entrega_2/PI_entrega_2.tex](05_entregas_ufsc/Entrega_2/PI_entrega_2.tex) — Fonte LaTeX da Entrega 2.
- [Entrega_2/Projeto_integrador_rel_1 (1).pdf](05_entregas_ufsc/Entrega_2/Projeto_integrador_rel_1%20(1).pdf) — PDF compilado.
