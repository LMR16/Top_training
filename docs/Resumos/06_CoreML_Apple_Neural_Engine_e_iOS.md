# 06 — CoreML, Apple Neural Engine (ANE) e Stack Nativa iOS (iPhone SE 2)

---

## 1. Conceitos Fundamentais: PyTorch vs. CoreML vs. Apple Neural Engine
Uma dúvida muito comum é confundir a rede neural com o chip que a executa. No projeto **Top Training iOS**, essas três camadas trabalham **em conjunto**:

1. **PyTorch (`.pt` / `.pth.tar`):** É o ambiente de pesquisa onde os modelos (**WASB** e **TennisCourtDetector**) foram treinados em 32 bits (`FP32`). O iPhone não roda arquivos `.pt` diretamente de forma otimizada.
2. **CoreML (`coremltools` $\to$ `.mlpackage` / `.mlmodelc`):** É o framework de inferência nativo da Apple. Usamos o `coremltools` no Python/Colab para **converter e quantizar** os modelos PyTorch de `FP32` para **`FP16` (16 bits)** no formato `mlprogram` (`.mlpackage`). Durante a compilação no Xcode, o `.mlpackage` é compilado para `.mlmodelc` dentro do aplicativo.
   - **Ganho da Quantização FP16:** Reduz o tamanho do modelo pela **metade** (`WASB`: `5,82 MB -> 2,46 MB`; `CourtKeypoints`: `40,35 MB -> 20,20 MB`) e dobra a velocidade de execução com perda de precisão `< 1 pixel`.
3. **Apple Neural Engine (ANE):** É um **acelerador físico de IA (NPU)** integrado dentro do chip do iPhone, dedicado exclusivamente a operações matriciais de redes neurais com altíssima eficiência energética. Ao configurar `config.computeUnits = .all` no Swift, o CoreML despacha automaticamente as camadas do WASB e do CourtDetector para o **ANE**.

---

## 2. Por que o iPhone SE (2ª Geração / 2020) Consegue Rodar em Tempo Real?
O **iPhone SE 2** usa o chip **Apple A13 Bionic** (o mesmo do iPhone 11 Pro), que possui:
- **Apple Neural Engine de 8 núcleos (5 trilhões de ops/s — 5 TOPS em FP16)** — mais rápido para inferência de redes convolucionais FP16 do que a CPU pura de um notebook comum sem placa NVIDIA!
- **Restrições reais do SE 2 tratadas na arquitetura:**
  - **3 GB de RAM:** O `CourtDetectorCoreML` (`20,2 MB`) é carregado **sob demanda** (roda 1× no início e é liberado da memória), deixando apenas o `WASB_BallTracker` (`2,46 MB`) residente durante o treino.
  - **Aquecimento no sol (*Thermal Throttling*):** O [`ThermalManager.swift`](../../TopTraining_iOS/ios_app/Sources/Domain/ThermalManager.swift) monitora `ProcessInfo.thermalState` continuamente: em estado `.nominal`/`.fair` roda a **30 FPS**; em `.serious` cai para **20 FPS** e reduz a opacidade do preview da câmera para `25%` (poupando tela/GPU); em `.critical` cai para **15 FPS** preservando a sessão sem fechar o app.
  - **Lente única (`28mm`, sem Ultra-Wide 0.5x):** Requer posicionar o tripé/suporte no alambrado central atrás da linha de fundo (~2 m de altura).

---

## 3. Papel de Cada Framework Nativo no App `TopTraining_iOS/`

| Framework Apple | Arquivo no Projeto | O que faz na prática |
| :--- | :--- | :--- |
| **`AVFoundation`** | [`CameraEngine.swift`](../../TopTraining_iOS/ios_app/Sources/Capture/CameraEngine.swift) | Captura vídeo `1080p @ 60 FPS` nativamente com entrega direta em `CVPixelBuffer` (GPU) e lê vídeos da Galeria do iPhone via `AVAssetReader`. |
| **`CoreImage` + `CoreML`** | [`FrameRingBuffer.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/FrameRingBuffer.swift), [`BallTrackerCoreML.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/BallTrackerCoreML.swift), [`CourtDetectorCoreML.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/CourtDetectorCoreML.swift) | Redimensiona na GPU, empilha os 3 frames em `MLMultiArray` (`1×9×288×512`) e roda o WASB e o Detector de Quadra no Neural Engine (`~14–19 ms/frame`). |
| **`CoreMotion`** | [`MotionGuard.swift`](../../TopTraining_iOS/ios_app/Sources/Capture/MotionGuard.swift) | Lê o giroscópio a `10 Hz` e dispara recalibração automática da quadra somente se o tripé mexer mais de `0,5°`. |
| **`simd`** | [`HomographyEngine.swift`](../../TopTraining_iOS/ios_app/Sources/Domain/HomographyEngine.swift) | Matriz $H_{3\times 3}$ e solver DLT $8 \times 8$ em Swift puro (elimina a necessidade de incluir OpenCV C++ no iPhone). |
| **`SwiftUI` + `PhotosUI`** | [`ProfileHubView.swift`](../../TopTraining_iOS/ios_app/Sources/UI/ProfileHubView.swift), [`CourtPrepView.swift`](../../TopTraining_iOS/ios_app/Sources/UI/CourtPrepView.swift), [`LiveTrainingView.swift`](../../TopTraining_iOS/ios_app/Sources/UI/LiveTrainingView.swift) | Interface *Stealth Dark Minimal* (Retrato no Menu/Zona-Foco, Paisagem 16:9 no Treino), Quadra 2D vetorial em `Canvas` e seletor nativo de vídeos da Galeria (`PhotosPicker`). |

---

## 4. Pipeline de Compilação Sem Mac (Windows/Linux $\rightarrow$ iPhone SE 2)
- **Antigamente (PC + Iriun Webcam):** Tentávamos transmitir a câmera do celular via USB/Wi-Fi (Iriun) para a CPU do Windows processar — gerando alta latência, baixa taxa de quadros e obrigando levar um notebook para a quadra.
- **Agora (Build Nativo na Nuvem + Edge AI):**
  1. **[`project.yml`](../../TopTraining_iOS/ios_app/project.yml) (XcodeGen):** Define o projeto Xcode em texto limpo (versionável no Git do Windows).
  2. **[`.github/workflows/build_ios.yml`](../../.github/workflows/build_ios.yml) (GitHub Actions `macos-latest`):** A cada `git push`, compila o projeto Swift + modelos `.mlpackage` em `Release arm64` no macOS gratuito e empacota o **`TopTraining-unsigned.ipa`**.
  3. **Sideloadly (Windows):** Instala o `.ipa` no iPhone SE 2 pelo cabo USB usando Apple ID gratuito, rodando **100% offline na quadra**!
