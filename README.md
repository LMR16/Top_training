# Top Training — Tennis Analytics (PC + iOS Edge AI)

Sistema de treinamento gamificado de tênis por **Visão Computacional** desenvolvido na UFSC (Projeto Integrador — CTC). Combina detecção automática de quadra (**14 Keypoints**), rastreamento temporal de bola (**WASB 3-frames HRNet**), física anti-rebatida e gamificação por zonas-foco — em duas plataformas independentes (**PC** e **iPhone**).

---

## Estrutura do Monorepo

```text
Top_training/
├── TopTraining.exe                     # Executável Windows (abre o App PC com 2 cliques)
├── requirements.txt                    # Dependências Python do App PC
├── .github/workflows/build_ios.yml     # Build automático macOS -> TopTraining-unsigned.ipa
│
├── app_pc/                             # App Web/Desktop (FastAPI + HTML5/JS + Trackers)
│   ├── app_main.py                     # Servidor local (http://127.0.0.1:8000)
│   ├── core/                           # Homografia 2D, AutoCourtDetector, GameEngine, Storage
│   ├── trackers/                       # WASBTracker (HRNet 3-frames) e BallTracker (YOLOv8)
│   ├── static/                         # SPA Stealth Dark Minimal (index.html, style.css, app.js)
│   ├── videos/                         # Vídeos de treino locais (.mp4 / .MOV)
│   ├── stubs/                          # Cache .pkl de detecções para testes rápidos
│   ├── data/                           # Perfis, sessões e homografia salvos localmente
│   └── launcher/                       # Código-fonte C# do TopTraining.exe
│
├── app_ios/                            # App Nativo iPhone (SwiftUI + CoreML + Apple Neural Engine)
│   ├── ios_app/                        # Projeto XcodeGen (project.yml, Sources/, Models/*.mlpackage)
│   ├── ml_pipeline/                    # Scripts Colab de validação e exportação CoreML FP16
│   └── README.md                       # Guia Colab -> GitHub Actions -> Sideloadly
│
├── models/                             # Pesos oficiais compartilhados
│   ├── wasb_tennis_best.pth.tar        # WASB 3-frames (motor principal)
│   ├── model_tennis_court_det.pt       # TennisCourtDetector 14 keypoints
│   └── yolov8_best_2.pt                # YOLOv8 comparativo
│
├── docs/                               # Central única de documentação (ordem sequencial 00..05)
│   ├── INDICE_GERAL.md                 # Índice clicável de toda a documentação
│   ├── 00_skills/                      # Referências rápidas e especificações do projeto
│   ├── 01_resumos/                     # Evolução técnica + 8 resumos por tecnologia
│   ├── 02_arquitetura/                 # Arquitetura, diagramas PNG e script gerador
│   ├── 03_ia_e_modelos/                # Guias de treino, Colab e validação
│   ├── 04_planos_e_ideias/             # Roadmap de novas ideias + planos iOS/SE2
│   └── 05_entregas_ufsc/               # Relatórios acadêmicos LaTeX/PDF
│
└── 00_robot_old_project/               # Arquivo histórico (Robô Coletor, CLI YOLO e escopo v1)
```

---

## Como Executar

### 1. App PC (Windows / Linux)
- **Atalho rápido (Windows):** dê duplo clique em **`TopTraining.exe`** na raiz do repositório.
- **Via terminal:**
  ```powershell
  .\.venv\Scripts\python.exe app_pc/app_main.py
  ```
  O navegador abrirá automaticamente em `http://127.0.0.1:8000`.

### 2. App iOS (iPhone SE 2+ sem precisar de Mac)
1. Faça `git push` para a branch `Lukas` (ou `main`) — o GitHub Actions ([build_ios.yml](.github/workflows/build_ios.yml)) compila automaticamente `app_ios/ios_app` no `macos-latest` e disponibiliza o artefato **`TopTraining-unsigned.ipa`**.
2. Instale no iPhone via cabo USB usando **Sideloadly** (veja detalhes em [app_ios/README.md](app_ios/README.md)).

---

## Documentação Completa

Consulte o índice central em [**docs/INDICE_GERAL.md**](docs/INDICE_GERAL.md) ou o roadmap de próximas melhorias em [**docs/04_planos_e_ideias/roadmap_novas_ideias.md**](docs/04_planos_e_ideias/roadmap_novas_ideias.md).
