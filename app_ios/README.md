# Top Training iOS — Edge AI para Tênis (100% Local no iPhone)

Aplicativo nativo iOS (**SwiftUI + CoreML + Apple Neural Engine**) para detecção automática da quadra (**14 Keypoints**), rastreamento temporal de bola (**WASB 3-frames**), separação cinemática de quiques vs. rebatidas e gamificação por zona-foco — rodando **100% localmente no iPhone** (otimizado para **iPhone SE 2ª geração / A13 Bionic** em diante, sem servidor externo, sem banco de dados e sem áudio Bluetooth nesta versão).

> Veja o passo a passo operacional focado no iPhone SE 2 em [`../docs/04_planos_e_ideias/plano_acao_iphone_se2.md`](../docs/04_planos_e_ideias/plano_acao_iphone_se2.md).

---

## Decisões de Arquitetura Definidas
- **Hardware alvo:** iPhone XS / XR / 11 / **SE (2ª geração - A13 Bionic)** ou superior (iOS 16.0+, recomendado iOS 17.0+).
- **Compilação saindo do Windows / Linux:** Usa **XcodeGen (`ios_app/project.yml`)** + **GitHub Actions (`macos-latest` gratuito)** para gerar o arquivo **`TopTraining.ipa`** automaticamente. Depois basta instalar no iPhone pelo cabo USB usando **Sideloadly** ou **AltStore**.
- **Motor de IA (Embarcado em CoreML FP16):**
  - `WASB_BallTracker.mlpackage`: Entrada de **3 frames consecutivos (`512×288`, 9 canais RGB)** $\rightarrow$ Mapa de calor da bola em movimento.
  - `CourtKeypoints.mlpackage`: Detecção automática de **14 pontos-chave da quadra** (roda 1× no início e só re-roda se o giroscópio `CoreMotion` acusar movimento no tripé) + **fallback manual de arraste dos 4 cantos**.
- **Interface (*Stealth Dark Minimal*):**
  - **Retrato (Portrait):** Perfil/Hub Local $\rightarrow$ Preparação (Nível 2/3/6 zonas + Clique na Quadra 2D + Câmera Ao Vivo ou Vídeo da Galeria).
  - **Paisagem (Landscape 16:9):** Câmera/Vídeo + Placar e Mini-Quadra 2D de Calor + proteção térmica automática (`ThermalManager`) para iPhone SE 2.
- **Persistência Local (Database adiado para V2):** Perfis, histórico e mapa de calor salvos em JSON local no iPhone (`Documents/top_training_local.json`) atrás do protocolo `SessionRepository` (pronto para plugar banco de dados/API no futuro sem alterar a UI).

---

## Estrutura de Pastas

```text
app_ios/
├── .github/workflows/
│   └── build_ios.yml                   # Compila o app no macOS grátis e gera TopTraining.ipa
├── ml_pipeline/                        # Python + PyTorch + CoreMLTools (Treino & Exportação)
│   ├── requirements.txt
│   ├── colab_setup.md                  # Guia rápido para baixar/treinar WASB + CourtKeypoints no Colab
│   ├── export_wasb_coreml.py           # Exporta WASB (3 frames) -> WASB_BallTracker.mlpackage (FP16)
│   └── export_court_coreml.py          # Exporta 14 Keypoints -> CourtKeypoints.mlpackage (FP16)
└── ios_app/                            # Projeto Nativo Swift / SwiftUI
    ├── project.yml                     # Spec do XcodeGen (gera TopTraining.xcodeproj no macOS)
    ├── Models/                         # Coloque aqui os .mlpackage exportados
    └── Sources/
        ├── App/                        # Entry point + Tema Stealth Dark Minimal
        ├── Capture/                    # CameraEngine (AVFoundation 60 FPS) + MotionGuard (Giroscópio)
        ├── VisionAI/                   # FrameRingBuffer + BallTrackerCoreML + CourtDetectorCoreML
        ├── Domain/                     # HomographyEngine + BouncePhysicsEngine + GameEngine + ThermalManager + LocalSessionStore
        └── UI/                         # 5 telas SwiftUI (Perfil/Hub, Preparação, Quadra 2D, Treino, Resumo)
```

---

## Passo a Passo: Como Gerar o `.ipa` e Instalar no seu iPhone (do Windows/Linux)

### 1. Gerar os Modelos CoreML (`.mlpackage`) no Google Colab
1. Siga o roteiro em [`ml_pipeline/colab_setup.md`](ml_pipeline/colab_setup.md) para baixar/treinar o **WASB** e o **TennisCourtDetector (14 keypoints)**.
2. Execute os scripts [`ml_pipeline/export_wasb_coreml.py`](ml_pipeline/export_wasb_coreml.py) e [`ml_pipeline/export_court_coreml.py`](ml_pipeline/export_court_coreml.py).
3. Copie os arquivos gerados para `ios_app/Models/`:
   - `ios_app/Models/WASB_BallTracker.mlpackage`
   - `ios_app/Models/CourtKeypoints.mlpackage`

### 2. Compilar Automaticamente no GitHub Actions (Sem precisar de Mac)
1. Suba a pasta `app_ios/` para um repositório no seu GitHub.
2. Vá na aba **Actions** do GitHub e execute o workflow **`Build TopTraining iOS (.ipa)`** (ou faça um `git push`).
3. Em ~3 minutos, o GitHub gera o artefato **`TopTraining-unsigned.ipa`** na aba *Artifacts* da execução.

### 3. Instalar no iPhone pelo Windows (via Sideloadly)
1. Baixe o **`TopTraining-unsigned.ipa`** no seu Windows.
2. Instale o **[Sideloadly](https://sideloadly.io/)** e conecte o iPhone no cabo USB.
3. Arraste o `.ipa` para o Sideloadly, coloque seu **Apple ID** gratuito e clique em **Start**.
4. No iPhone, vá em **Ajustes $\rightarrow$ Geral $\rightarrow$ Gestão de VPN e Dispositivo** e toque em **Confiar** no seu Apple ID. Pronto — o **Top Training** abrirá nativamente no iPhone!
