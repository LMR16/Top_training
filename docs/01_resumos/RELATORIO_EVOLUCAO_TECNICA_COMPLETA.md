# Documento Mestre de Evolução Técnica e Arquitetura — Top Training

> **Propósito deste documento:** Consolidar, em um único arquivo técnico de referência (pronto para embasar a escrita do Relatório Acadêmico do Projeto Integrador — UFSC), toda a trajetória do **Top Training**: de onde viemos, quais arquiteturas e algoritmos de processamento de imagem foram substituídos e por quê, os resultados quantitativos reais obtidos nos testes, a organização atual do **App PC** e a arquitetura completa do novo **App Nativo iOS (Edge AI no iPhone SE 2)**.

---

## 1. Visão Macro: De Onde Viemos para Onde Estamos Indo

O projeto **Top Training** evoluiu ao longo de **4 gerações arquiteturais**, sempre orientadas pela resolução de gargalos reais medidos nos vídeos de quadra:

| Geração | Arquitetura / Entrega | Principal Avanço | Limitação Identificada que Motivou a Próxima Fase |
| :--- | :--- | :--- | :--- |
| **Fase 1 — Motor CLI Inicial** | Script Python isolado ([`main.py`](../main.py)) + **YOLOv8n** (`yolov8n.pt` $\to$ `yolov8_best_2.pt` treinado no Google Colab) | Detecção da bola em vídeo gravado saltou de `1,4%` (COCO) para `82,7%` (`mAP@50 = 86,1%`), com filtro `cv2.absdiff` contra bolas paradas e interpolação via Pandas. | Sem interface interativa, sem conversão métrica de quadra, sem gamificação e detecção simples de quiques confundia rebatidas de raquete com quiques no chão. |
| **Fase 2 — Aplicativo Web Local (PC)** | SPA **HTML5/CSS3/JS** (*Stealth Dark Minimal*, `100vh`) + **FastAPI** + **Homografia 2D** + **GameEngine** ([`app/`](../app/)) | Calibração de 4 pontos (pixel $\to$ metros ITF $8{,}23\text{ m} \times 11{,}885\text{ m}$), 3 níveis (2, 3 e 6 zonas), mapa de calor 2D, timeline clicável por quique, perfis/ranking em JSON e executável nativo Windows (`TopTraining.exe`). | Calibração era 100% manual; YOLOv8 de frame único ainda sofria com *motion blur* e bolas minúsculas no fundo da quadra; CPU do PC levava minutos para vídeos inéditos e streaming ao vivo via celular/Iriun tinha latência de rede/CPU. |
| **Fase 3 — Salto de Visão Computacional (Estado Atual no PC)** | **WASB (3 frames)** + **TennisCourtDetector (14 Keypoints)** + **Filtro Físico Anti-Rebatida** + **Upload de Vídeo** | Taxa bruta de detecção da bola saltou de `82,7%` para **`95,3%`** sem interpolação; auto-calibração da quadra em 1 clique (**14/14 keypoints**, erro de `2,68 px`); descarte físico de golpes de raquete e bloqueio estrito fora do polígono calibrado; chave visual **WASB (verde) $\leftrightarrow$ YOLOv8 (azul)**. | No PC sem GPU NVIDIA dedicada, a inferência PyTorch em CPU (`FP32`) ainda leva ~1–3 min para vídeos novos de 10s; levar notebook para a quadra é pouco prático para uso esportivo cotidiano. |
| **Fase 4 — Aplicativo Nativo iOS *Edge AI* (Próximo Passo)** | **`TopTraining_iOS/`** — **SwiftUI + AVFoundation (60 FPS) + CoreML FP16 (Apple Neural Engine)** | Todo o processamento (WASB + 14 Keypoints + Homografia + Física + Placar + Histórico JSON) roda **100% localmente e offline no iPhone SE 2 (A13 Bionic)** em tempo real (~30 FPS) usando os modelos `.mlpackage` já convertidos (`2,46 MB` e `20,20 MB`). | Compilação via GitHub Actions (`macos-14` gratuito) $\to$ instalação no iPhone SE 2 via Sideloadly $\to$ validação em quadra real e evolução futura do protocolo `SessionRepository` para banco de dados em nuvem. |

---

## 2. O Que Foi Trocado no Processamento de Imagem (Detalhamento Técnico)

### 2.1. Rastreamento da Bola: YOLOv8 (*Object Detection*) $\rightarrow$ WASB (*Multi-Frame Heatmap*)

#### Como funcionava antes (YOLOv8 — Frame Único)
- **Paradigma:** *Object Detection* com caixas delimitadoras (*bounding boxes*) `[classe, x_centro, y_centro, largura, altura]` anotadas manualmente no Roboflow.
- **Entrada:** 1 frame isolado (`1 × 3 × 640 × 640`).
- **Limitações técnicas:**
  1. Ao reduzir um vídeo `1920×1080` para `640×640` ($3\times$), uma bola no fundo da quadra (`9×9 px`) encolhia para apenas `3×3 px`, desaparecendo nos mapas de características (*stride* 8/16).
  2. Em golpes rápidos (> 120 km/h) a 30 FPS, o *motion blur* transforma a esfera em um rastro alongado que não se parece com uma bola numa foto parada.
  3. Por olhar apenas 1 frame estático, detectava bolas paradas caídas no chão, exigindo heurísticas externas (`cv2.absdiff` com limiar $\Delta I \ge 5{,}5$ e filtro de picos isolados).

#### Como funciona agora (WASB — *Widely Applicable Strong Baseline for Sports Ball Detection*)
- **Paradigma:** Segmentação/Estimação de **Mapa de Calor (*Heatmap*) Temporal Multi-Frame**, baseada na arquitetura **HRNet (High-Resolution Network)** leve (~1,48 milhão de parâmetros).
- **Entrada:** **3 frames consecutivos empilhados no eixo de canais** ($I_{t-2}, I_{t-1}, I_t \Rightarrow$ tensor `1 × 9 × 288 × 512`) com normalização ImageNet ($\mu = [0.485, 0.456, 0.406]$, $\sigma = [0.229, 0.224, 0.225]$).
- **Saída:** Mapa de calor sigmoide `1 × 1 × 288 × 512` em $[0, 1]$, onde apenas o centro da bola em movimento acende como uma distribuição gaussiana 2D.
- **Extração subpixel:** Em vez de um centro inteiro de caixa, calcula-se o **centro de massa ponderado** numa janela $5 \times 5$ ao redor do pico máximo (`argmax`), desde que $\text{conf} \ge 0{,}45$:
  $$c_x = \frac{\sum_{i,j \in 5\times 5} x_{i,j} \cdot H(i,j)}{\sum_{i,j \in 5\times 5} H(i,j)}, \qquad c_y = \frac{\sum_{i,j \in 5\times 5} y_{i,j} \cdot H(i,j)}{\sum_{i,j \in 5\times 5} H(i,j)}$$
- **Vantagens diretas obtidas:**
  1. **Movimento aprendido dentro da própria rede:** Ignora bolas paradas no chão nativamente (sem precisar de `cv2.absdiff`).
  2. **Robustez a *motion blur* e objetos pequenos:** Os ramos paralelos em alta resolução da HRNet + contexto temporal de 3 quadros permitem localizar a bola mesmo borrada ou minúscula no lado oposto da quadra.
  3. **Leveza para Mobile:** Pesos originais PyTorch ocupam `5,82 MB` e, após quantização para **CoreML FP16**, apenas **`2,46 MB`**.
- **No App PC:** Ambos os modelos convivem lado a lado via seletor na interface — **WASB** renderizado com rastro cônico curto (~9 frames) semitransparente **Verde Esmeralda** (`#10b981`) e **YOLOv8** em **Azul Ciano tecnológico** (`#38bdf8`) via *alpha blending* progressivo (`cv2.addWeighted`).

---

### 2.2. Mapeamento da Quadra: 4 Pontos Manuais $\rightarrow$ `TennisCourtDetector` (14 Keypoints + Refinamento)

#### Por que não usar detecção de objetos (caixas YOLO) para a quadra?
Cruzamentos de linhas pintadas na quadra são **pontos geométricos adimensionais** (não possuem largura nem altura de objeto). Um erro de 10 pixels numa caixa delimitadora gera distorções de dezenas de centímetros após a transformação projetiva $H$.

#### Arquitetura adotada (`app/core/court_detector.py` e `CourtDetectorCoreML.swift`)
1. **Rede Neural (`BallTrackerNet` estilo U-Net, 15 canais):**
   - Recebe 1 frame `640×360` em **BGR nativo** (detalhe crítico descoberto na validação: a rede foi treinada em BGR do OpenCV; enviar RGB invertia as cores da quadra azul e deslocava todos os pontos em ~55 px). No modelo CoreML do iOS, a inversão `RGB -> BGR` foi embutida no próprio grafo (`export_court_coreml.py`).
   - Produz **15 mapas de calor**: canais `0..13` correspondem aos **14 cruzamentos oficiais das linhas de tênis** (cantos de duplas, cantos de simples, cantos das caixas de saque e pontos em T centrais) e canal `14` ao fundo.
2. **Refinamento Geométrico por Linhas Brancas (`_refine_keypoint`):**
   - Ao redor de cada keypoint detectado (`HoughCircles` / pico subpixel), recorta-se uma janela `80×80 px` (em 720p), binariza-se as linhas brancas da quadra e aplica-se `cv2.HoughLinesP`. O keypoint é deslocado para a **interseção analítica exata** entre os dois segmentos de maior diferença angular ($\ge 25^\circ$).
3. **Homografia Global sobre os 14 Pontos (`CourtReference`):**
   - Em vez de confiar cegamente em apenas 4 pontos, testam-se **12 combinações oficiais de 4 pontos** da referência ITF e escolhe-se a matriz $H_{\text{global}}$ com **menor erro médio euclidiano** sobre todos os demais keypoints visíveis.
   - A partir de $H_{\text{global}}$, projetam-se automaticamente os 4 cantos exatos da meia-quadra de simples (`Fundo Esquerdo`, `Fundo Direito`, `Rede Direita`, `Rede Esquerda`) até a linha da rede ($y = 11{,}885\text{ m}$).
4. **Fallback Manual preservado:** Tanto no PC quanto no iPhone, o usuário pode arrastar qualquer um dos 4 cantos caso sombras extremas ou obstruções prejudiquem um ponto.

---

### 2.3. Detecção de Quiques, Filtro Físico Anti-Rebatida e Bloqueio de Área Calibrada

Dois erros críticos observados nos primeiros testes foram resolvidos matematicamente em [`trackers/ball_tracker.py`](../trackers/ball_tracker.py), [`app/core/homography.py`](../app/core/homography.py), [`app/core/game_engine.py`](../app/core/game_engine.py) e portados para Swift ([`BouncePhysicsEngine.swift`](../TopTraining_iOS/ios_app/Sources/Domain/BouncePhysicsEngine.swift)):

1. **Problema 1 — Rebatidas de raquete contadas como quique:**
   - Quando o tenista da quadra inferior golpeia a bola de volta para a rede, a coordenada vertical $Y$ na imagem atinge um máximo local exatamente na raquete antes de subir pela tela.
   - **Solução Física (Lei da Restituição $e < 1$):** Em um quique passivo no solo, há dissipação de energia cinética, logo a subida pós-impacto não excede substancialmente a queda anterior. No golpe de raquete, há forte **injeção de energia cinética** para cima e/ou inversão brusca do vetor horizontal $\Delta x$:
     - Descarta o candidato se $\Delta y_{\text{subida},4} > 95\text{ px}$ **e** $\Delta y_{\text{subida},4} > 1{,}32 \cdot \max(\Delta y_{\text{queda},4},\ 8\text{ px})$ *(em escala normalizada no iOS)*;
     - Descarta também se houver inversão horizontal abrupta ($\Delta x_{\text{antes}} \cdot \Delta x_{\text{depois}} < 0$) combinada com disparo rápido para a outra meia-quadra ($\Delta y_{\text{subida},3} \ge 45\text{ px}$).
   - **Quique em Perspectiva:** Adicionada condição para detectar impactos reais quando a bola vem em alta velocidade na direção da câmera ($\Delta y_{\text{queda},3} \ge 28\text{ px}$) e sofre freada brusca em $Y$ ao tocar o solo, mesmo quando o avanço em perspectiva compensa parcialmente a subida visual.

2. **Problema 2 — Quiques fora da quadra calibrada sendo contabilizados:**
   - **Solução Geométrica Estrita:** Antes de projetar $(u, v) \to (x_m, y_m)$ via $H_{3\times 3}$, aplica-se `cv2.pointPolygonTest` (no PC) e *Ray-Casting* com tolerância de linha (no Swift) diretamente sobre o quadrilátero calibrado de 4 pontos. Qualquer quique do outro lado da rede ou fora das linhas de simples é **estritamente ignorado**.

---

## 3. Resultados Quantitativos Reais (Benchmarks para o Relatório)

### 3.1. Evolução da Taxa de Detecção da Bola (`treino_3.mp4` — 214 frames, 1080p @ 30 FPS)

| Modelo de Detecção | Tipo / Entrada | Detecções Brutas (sem interpolação) | Pós-Interpolação | Falsos Positivos em Bolas Paradas | Tamanho em Disco |
| :--- | :--- | :---: | :---: | :---: | :---: |
| **YOLOv8n Baseline (COCO)** | Object Detection (1 frame `640`) | `~1,4%` | Inviável | Alto | `6,2 MB` |
| **YOLOv8 Custom (`yolov8_best_2.pt`)** | Object Detection (1 frame `640`) | `82,7%` (177/214) | `100,0%` | Requer `cv2.absdiff` | `6,21 MB` |
| **WASB Tênis (`wasb_tennis_best.pth.tar`)** | Heatmap Temporal (**3 frames** `512×288`) | **`95,3%` (204/214)** *(~96,2% úteis)* | `100,0%` | **Ignora nativamente** | `5,82 MB` (PyTorch) / **`2,46 MB` (CoreML FP16)** |

### 3.2. Validação da Detecção Automática de Quadra (`model_tennis_court_det.pt` em `treino_3.mp4`)

| Configuração | Keypoints Detectados | Alinhamento Visual | Erro Médio Global | Tamanho CoreML FP16 |
| :--- | :---: | :---: | :---: | :---: |
| Teste Inicial (RGB sem refinamento) | `14/14` | Deslocado ~55 px acima (cor invertida) | — | — |
| **Versão Final (BGR + `refine_kps` + Homografia Global 14-pts)** | **`14/14`** | **Cravado nas linhas brancas** | **`2,68 px`** (em 720p) | **`20,20 MB`** |

### 3.3. Validação do Filtro Anti-Rebatida + Bloqueio de Área (`treino_3.mp4`, Nível Médio, Zona-Foco = Coluna Direita)
- **Antes da correção:** 4 eventos contabilizados incorretamente (3 rebatidas de raquete nos frames `10`, `94` e `181` + 1 quique do outro lado da rede no frame `46`).
- **Depois da correção:** Exatamente **2 quiques reais dentro da meia-quadra calibrada**:
  1. Quique `#1` — Frame `81` (`2,70 s`), $(x_m = 2{,}29\text{ m},\ y_m = 3{,}53\text{ m})$ $\to$ **Coluna Esquerda** (Erro `-5`, mín. `0`)
  2. Quique `#2` — Frame `173` (`5,77 s`), $(x_m = 6{,}02\text{ m},\ y_m = 3{,}96\text{ m})$ $\to$ **Coluna Direita** (Acerto `+10`, Precisão `50,0%`)

---

## 4. Arquitetura Atual: App PC vs. Novo App Nativo iOS (`TopTraining_iOS/`)

| Camada | App Desktop / Web (PC — `Top_training/app/`) | Novo App Nativo iOS (`Top_training/TopTraining_iOS/`) |
| :--- | :--- | :--- |
| **Interface (UI)** | HTML5 + CSS3 (*Stealth Dark Minimal*, `100vh`) + Vanilla JS + Canvas 2D | **SwiftUI Nativo** (*Stealth Dark Minimal* adaptado p/ tela 4,7" do iPhone SE 2: Retrato no Menu/Preparação e Paisagem 16:9 no Treino) |
| **Captura / Fonte** | Vídeos `.mp4`/`.MOV` em `src/input_videos/` + Upload pelo navegador (`Procurar...`) | **`AVFoundation`** (Câmera traseira `1080p @ 60 FPS` com foco travado) + **`PhotosPicker` / `AVAssetReader`** (Vídeos da Galeria do iPhone) |
| **Motor de IA (Bola)** | PyTorch (`WASBTracker` verde **ou** `BallTracker` YOLOv8 azul) | **CoreML FP16 (`WASB_BallTracker.mlpackage`, `2,46 MB`)** rodando no **Apple Neural Engine** |
| **Motor de IA (Quadra)** | PyTorch (`AutoCourtDetector` via botão *Auto-Calibrar IA*) + arraste manual | **CoreML FP16 (`CourtKeypoints.mlpackage`, `20,20 MB`)** rodando 1× no início + **`CoreMotion`** (giroscópio recalibra só se o tripé mexer) + arraste manual |
| **Homografia e Física** | OpenCV (`cv2.findHomography`, `pointPolygonTest`) + NumPy/Pandas | **100% Swift Nativo** (`simd_double3x3` DLT 8×8 + *Ray-Casting* + `BouncePhysicsEngine` sem dependência C++ de OpenCV!) |
| **Persistência** | JSON local (`app/data/profiles.json` e `homografia.json`) + cache `.pkl` | JSON 100% local no iPhone (`Documents/top_training_local.json`) atrás do protocolo `SessionRepository` (pronto p/ banco de dados futuro) |
| **Gestão Térmica** | Não aplicável | **`ThermalManager`** monitorando `ProcessInfo.thermalState` (ajusta FPS da IA e escurece preview em calor intenso no SE 2) |

---

## 5. Como Funciona no iPhone SE (2ª Geração) e Estratégia de Build Sem Mac

### 5.1. Por que o iPhone SE 2 (2020) é viável em Tempo Real?
- **Hardware:** Chip **Apple A13 Bionic** (o mesmo do iPhone 11 Pro), equipado com **Apple Neural Engine de 8 núcleos (5 TOPS em FP16)** e **3 GB de RAM**.
- **Orçamento de Latência (meta de 30 FPS = `< 33,3 ms/frame`):**
  - Câmera `AVFoundation` (captura a 60 FPS, envia 1 a cada 2 frames para IA = 30 Hz): `~1,0 ms`
  - Empilhamento de 3 frames em `FrameRingBuffer` (GPU `CoreImage`): `~1,5 ms`
  - Inferência `WASB_BallTracker.mlpackage` (FP16 no Neural Engine): `~11 a 16 ms`
  - Homografia `simd` + `BouncePhysicsEngine` + `GameEngine`: `< 0,5 ms`
  - **Total estimado:** **`~14 a 19 ms/frame`** (folga confortável para 30 FPS reais!).
- **Cuidados arquiteturais específicos aplicados para o SE 2:**
  1. **RAM (3 GB):** `CourtDetectorCoreML` carrega o modelo de quadra (`20 MB`), executa 1 única vez no início e **libera da memória imediatamente**.
  2. **Calor sob o sol:** `ThermalManager` reduz automaticamente a taxa da IA (`30 -> 20 -> 15 FPS`) e escurece o preview da câmera para 25% de opacidade caso o chip entre em estado `.serious` ou `.critical`.
  3. **Lente única (`28mm`, sem Ultra-Wide 0.5x):** Fixar o tripé/suporte a ~2 m de altura no alambrado centralizado atrás da linha de fundo.
  4. **Áudio Bluetooth/AirPods:** Removido desta V1 para maximizar simplicidade, economia de bateria e foco na precisão visual/métrica.

### 5.2. Fluxo de Compilação saindo do Windows / Linux (Sem precisar de Mac)
Como o desenvolvimento é feito em Windows/Linux, a compilação nativa do projeto Swift foi automatizada em 3 etapas:
1. **`ios_app/project.yml` (XcodeGen):** Descreve todo o projeto Xcode em YAML (código Swift, permissões de câmera/galeria/giroscópio e pasta `Models/` com os `.mlpackage`).
2. **`.github/workflows/build_ios.yml` (GitHub Actions `macos-14` gratuito):** A cada `git push`, o runner macOS instala o XcodeGen, gera o `.xcodeproj`, compila em `Release arm64` e empacota o instalador **`TopTraining-unsigned.ipa`**.
3. **Instalação no iPhone SE 2:** Baixa-se o `.ipa` no Windows e instala-se pelo cabo Lightning usando **Sideloadly** (assinatura gratuita com Apple ID pessoal).

---

## 6. Análise de Desempenho de Processamento (PC CPU vs. GPU vs. NPU vs. Serverless) e Trabalhos Futuros

| Cenário de Execução | Hardware / Tecnologia | Tempo Estimado (Vídeo 10s / 300 frames no WASB) | Custo / Viabilidade |
| :--- | :--- | :---: | :--- |
| **App PC Atual (PyTorch CPU)** | CPU comum (`FP32`, `batch=1`) | `~120 a 180 s` *(nas vezes seguintes `< 0,2 s` via `.pkl`)* | Grátis, porém lento na 1ª análise de vídeos novos. |
| **App PC Acelerado (Local)** | **ONNX Runtime (`DirectML` GPU integrada / `OpenVINO`) + Batch 8** | `~20 a 40 s` *(3× a 6× mais rápido)* | Grátis, 100% offline e invisível para o usuário. |
| **PC com GPU Dedicada** | NVIDIA CUDA (`GTX 1660 / RTX 3050+`, `FP16`) | **`2 a 4 s`** | Exige placa dedicada no computador do usuário. |
| **GPU Serverless na Nuvem** | Modal / RunPod Serverless (`T4 / L4`) | **`3 a 6 s`** | ~R\$ 0,01 por vídeo (US\$ 0 quando ocioso); 100% invisível ao usuário final. *(Google Colab gratuito não serve para produção pois desconecta sozinho).* |
| **iPhone SE 2 (Edge AI Local)** | **CoreML FP16 no Apple Neural Engine** | **`~6 a 10 s` (Galeria) / Tempo Real 30 FPS (Câmera)** | **Zero custo de servidor, 100% offline na quadra!** |

### Próximos Passos Planejados
1. **Imediato (iPhone SE 2):** Subir `TopTraining_iOS/` no GitHub $\to$ gerar `TopTraining-unsigned.ipa` $\to$ instalar via Sideloadly $\to$ validar em casa com *Vídeo da Galeria* (`treino_3.mp4`) $\to$ validar em quadra real (teste térmico de 20 min).
2. **Evolução de IA (se necessário após testes em saibro/noite):** *Fine-tuning* do WASB e do `TennisCourtDetector` usando vídeos gravados pelo próprio iPhone SE 2 na quadra real.
3. **Evolução de Dados (V2):** Implementar o protocolo `SessionRepository` (já abstraído em `LocalSessionStore.swift`) para sincronizar sessões com um banco de dados / servidor central e ranking multi-usuário.
