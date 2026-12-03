# Resumo e Mapa de Referência do Monorepo — Top Training

> **Propósito:** Fonte única de referência rápida (para desenvolvedores e assistentes de IA) sobre onde estão localizados todos os códigos, modelos, vídeos, dados e documentações do projeto.

---

## 1. Visão Geral

O **Top Training** é um ecossistema de treinamento gamificado de tênis por Visão Computacional com dois aplicativos ativos compartilhando a mesma física de quiques, geometria ITF (`8,23 m × 11,885 m`) e modelos de IA:

- **`app_pc/` (Desktop/Web):** Back-end Python (**FastAPI + PyTorch/OpenCV**) + Front-end SPA (**HTML5/CSS3/JS Stealth Dark Minimal**), com seletor **WASB vs. YOLOv8**, auto-calibração de quadra (14 keypoints), upload de vídeo local, mapa de calor 2D, ranking local e executável `TopTraining.exe` na raiz.
- **`app_ios/` (Nativo iPhone — SwiftUI + CoreML + Apple Neural Engine):** Gravador híbrido de treinos (`5 / 10 / 15 min`) com contagem regressiva e bipes sonoros, pré-análise WASB paralela com fallback térmico automático, visual **Hawk-Eye Minimal Pro**, filtro **"Só com bola"** com exportação compacta para a Galeria, botão **`Recalibrar IA`**, **Lupa 3×** e **Zoom por pinça 4×** — 100% offline no iPhone SE 2+.

---

## 2. Mapa Completo do Monorepo

```text
Top_training/
├── .github/workflows/build_ios.yml     # CI/CD macOS gratuito (XcodeGen -> TopTraining-unsigned.ipa)
├── TopTraining.exe                     # Launcher Windows (executa .venv\Scripts\python.exe app_pc\app_main.py)
├── requirements.txt                    # Dependências Python do App PC
├── README.md                           # Apresentação geral e guia de execução PC + iOS
├── .gitignore                          # Regras de limpeza Git (protege os 3 pesos oficiais em models/)
│
├── 00_robot_old_project/               # [LEGADO] Scripts CLI YOLO antigos, training.ipynb e escopo v1
│
├── docs/                               # [DOCUMENTAÇÃO SEQUENCIAL 00..05]
│   ├── INDICE_GERAL.md                 # Índice mestre clicável
│   ├── 00_skills/                      # resume.md, project_specs.md, interface_app.md
│   ├── 01_resumos/                     # 01..08 resumos por tecnologia + RELATORIO_EVOLUCAO_TECNICA_COMPLETA.md
│   ├── 02_arquitetura/                 # arquitetura.md, arquitetura_app_js.md, PNGs e gerador de diagramas
│   ├── 03_ia_e_modelos/                # colab_setup_wasb_court.md, treino_modelo.md, roteiro.md
│   ├── 04_planos_e_ideias/             # roadmap_novas_ideias.md + planos iOS/SE2/latência
│   └── 05_entregas_ufsc/               # Entrega_2 (LaTeX, PDF, figuras)
│
├── models/                             # [PESOS OFICIAIS COMPARTILHADOS]
│   ├── wasb_tennis_best.pth.tar        # WASB HRNet 3-frames (motor principal)
│   ├── model_tennis_court_det.pt       # TennisCourtDetector 14 keypoints (auto-calibração)
│   └── yolov8_best_2.pt                # YOLOv8 comparativo (mAP50=86.1%)
│
├── app_pc/                             # [APP PC — FastAPI + SPA]
│   ├── app_main.py                     # Servidor FastAPI (porta 8000)
│   ├── core/                           # homography.py, court_detector.py, game_engine.py, storage.py
│   ├── trackers/                       # wasb_tracker.py, _hrnet_wasb.py, ball_tracker.py
│   ├── static/                         # index.html, style.css, app.js
│   ├── data/                           # profiles.json, homografia.json (locais)
│   ├── videos/                         # Vídeos de teste (.mp4 / .MOV)
│   ├── stubs/                          # Cache .pkl de detecções para testes rápidos
│   └── launcher/                       # TopTrainingLauncher.cs (código-fonte do TopTraining.exe)
│
└── app_ios/                            # [APP iOS — SwiftUI + CoreML]
    ├── README.md                       # Guia Colab -> GitHub Actions -> Sideloadly
    ├── ml_pipeline/                    # export_wasb_coreml.py, export_court_coreml.py, validate_models.py
    └── ios_app/                        # project.yml, Models/*.mlpackage, Sources/{App,Capture,Domain,UI,VisionAI}
```
