# Plano de Evolução para iOS Competitivo — Top Training

> **Objetivo deste documento:** Responder de forma direta como evoluir o protótipo atual do **Top Training** (hoje no PC) para um **aplicativo iOS competitivo em tempo real** (nível *SwingVision*), mantendo o **PC como servidor local** (sem banco de dados complexo), definindo onde cada parte roda, como migrar para **WASB / TrackNetV3 + Detecção Automática de Quadra**, e separando claramente **o que aproveitamos** do **que podemos descartar** para deixar o projeto enxuto e limpo.

---

## 1. Arquitetura Alvo: O Que Roda no iPhone vs. O Que Roda no Servidor Local (PC)

### 1.1. A interface roda no servidor local?
**Não.** Para competir em qualidade e fluidez, a interface precisa ser **nativa no iPhone (SwiftUI)**.
- Se a interface rodasse no PC (web/navegador), o iPhone não conseguiria controlar nativamente a câmera em **60 FPS**, travar o foco, ajustar a velocidade do obturador (*shutter speed*) nem passar o frame direto da câmera para o chip de IA sem compressão/rede.

### 1.2. Onde é processada a trajetória das bolas? No iPhone ou no PC?
**No próprio iPhone, em tempo real, usando o Apple Neural Engine (CoreML).**
- **Por quê?**
  1. Um iPhone moderno (iPhone 12 ou superior) possui o **Apple Neural Engine (ANE)** — um acelerador de IA que executa redes neurais quantizadas em **FP16** a **30–60 FPS**, sendo frequentemente **mais rápido que um PC comum sem placa de vídeo NVIDIA dedicada**.
  2. O tenista usa o celular no tripé **na quadra** (muitas vezes sem Wi-Fi ou longe do PC). Processar localmente garante **latência < 25 ms** e funcionamento **100% offline**.
  3. Evita transmitir vídeo 1080p@60FPS pela rede (o que geraria atraso e travamentos).

### 1.3. Então qual é o papel do Servidor Local (seu PC)?
Sem banco de dados externo, o seu PC rodando o **FastAPI** (que já temos pronto!) passa a ter **3 funções limpas e objetivas**:

| Ambiente | O que executa | Papel no Sistema |
| :--- | :--- | :--- |
| **iPhone (App iOS Nativo)** | **AVFoundation** (60 FPS + shutter rápido) + **CoreML** (Detector de Quadra + WASB + Pose) + **Homografia 3×3** + **GameEngine** + **Áudio/HUD** | Faz **todo o trabalho de quadra em tempo real** (captura, IA, física dos quiques, placar, som) e salva o resumo do treino localmente no celular. |
| **Servidor Local (Seu PC — FastAPI)** | **`app/app_main.py`** (API REST enxuta) + **`profiles.json`** + **`homografia.json`** | 1. **Sincronização Local:** Quando o iPhone chega no Wi-Fi de casa, envia um `POST /api/sync/session` com o JSON do treino (apenas ~10 KB) para salvar no PC e atualizar o Ranking.<br>2. **Painel / Replay no PC (Opcional):** Se você transferir o `.MOV` do iPhone para o PC, pode abrir a análise detalhada em tela grande.<br>3. **Laboratório de IA:** Onde você gerencia datasets, treina (via Colab) e exporta os modelos `.mlpackage` para o iOS. |

```text
┌──────────────────────────────────────────────────────────┐
│                  IPHONE NA QUADRA (OFFLINE)              │
│                                                          │
│  Câmera 60 FPS (AVFoundation, Shutter 1/500s)            │
│       │                                                  │
│       ├──► [1x no início / se tripé mexer (CoreMotion)]  │
│       │        └──► Modelo Quadra (14 Keypoints) ──► H   │
│       │                                                  │
│       └──► [Contínuo 30-60 FPS no Neural Engine]         │
│                ├──► Modelo Bola (WASB 3-frames)          │
│                ├──► Modelo Jogador (Pose / Mãos)         │
│                └──► Física Parabólica + GameEngine       │
│                         └──► Placar + Som + Mapa 2D      │
└───────────────────────────┬──────────────────────────────┘
                            │ (Quando no Wi-Fi local — JSON leve)
                            ▼
┌──────────────────────────────────────────────────────────┐
│               SERVIDOR LOCAL NO PC (FastAPI)             │
│   • Recebe e grava sessões em app/data/profiles.json     │
│   • Mantém Ranking por Nível (Básico / Médio / Avançado) │
│   • (Opcional) Recebe vídeo para análise pesada offline  │
└──────────────────────────────────────────────────────────┘
```

> **Nota técnica importante sobre iOS:** Para compilar o app nativo (Swift + CoreML) e instalar no seu iPhone, a Apple exige o **Xcode** (que roda apenas no macOS). Caso você use apenas Windows hoje, existem 3 caminhos práticos: usar um Mac (ou Mac Mini usado), alugar um Mac na nuvem por hora (*MacinCloud*), ou compilar automaticamente via **GitHub Actions (runner macOS)** / **Codemagic**.

---

## 2. TrackNetV3 vs. WASB vs. YOLOv8: Qual Escolher e Como Usar o Dataset?

### 2.1. Qual a diferença real para o YOLOv8 que usamos hoje?

| Característica | YOLOv8 (Nosso Modelo Atual) | TrackNetV3 / WASB (Estado da Arte Tênis) |
| :--- | :--- | :--- |
| **O que entra na rede** | **1 único frame** (`3 canais RGB`) | **3 frames consecutivos** ($I_{t-2}, I_{t-1}, I_t$ = `9 canais RGB`) |
| **O que sai da rede** | Caixa delimitadora `[x1, y1, x2, y2]` | **Mapa de Calor (*Heatmap*)** com um ponto brilhante exatamente no centro $(x, y)$ da bola |
| **Bola borrada (*Motion Blur*)** | Sofre muito (numa foto parada, o risco não parece uma bola redonda) | **Excelente** (a rede vê o rastro se movendo entre os 3 quadros) |
| **Bola longe (fundo da quadra)** | Perde a bola quando fica `< 6×6 px` em `imgsz=640` | **Excelente** (mantém mapas de alta resolução espacial sem perder objetos minúsculos) |
| **Bolas paradas no chão** | Detecta como falso positivo (exigiu criarmos o filtro `cv2.absdiff`) | **Ignora nativamente** (se não se moveu nos 3 frames, o mapa de calor não acende!) |

### 2.2. Entre TrackNetV3 e WASB, qual é mais indicado para o iOS?
- **Vencedor para iOS Tempo Real: `WASB` (Widely Applicable Strong Baseline — arquitetura HRNet leve).**
  - **Por quê:** O **WASB** é mais compacto, tem menos operações não padronizadas para converter via `coremltools` para o **Apple Neural Engine** e roda em tempo real a **30–60 FPS em FP16** com resolução `512×288`.
  - O **TrackNetV3** possui um segundo módulo de *inpainting* (correção de trajetória) que depende de uma janela de frames futuros — isso é ótimo para **análise de vídeo gravado (offline)**, mas adiciona complexidade e latência no modo **tempo real**.

### 2.3. Consigo usar o mesmo dataset do YOLO no WASB / TrackNetV3?
**Parcialmente — existe uma diferença crucial que você precisa saber antes de começar:**
- **O que dá para aproveitar:** O rótulo do YOLO `[x_center, y_center, w, h]` já contém exatamente a coordenada central `(x_center, y_center)` que o WASB/TrackNet usa para gerar o mapa de calor gaussiano.
- **O que NÃO serve direto:** O WASB/TrackNet exige **trios de frames consecutivos** (`frame 100, 101, 102`). Se as imagens do seu dataset no Roboflow foram extraídas pulando frames (ex.: 1 frame a cada 15), elas não formam sequências contínuas de 3 frames.
- **Solução prática e rápida (sem anotar tudo do zero):**
  1. **Pré-treino gratuito:** Usar o **dataset público oficial do TrackNet** (~20.000 frames consecutivos de tênis já anotados frame a frame) ou pesos pré-treinados open source do **WASB para tênis**.
  2. **Pré-anotação automática nos seus vídeos (*Auto-Labeling*):** Rodar o nosso próprio `yolov8_best_2.pt` + interpolação nos seus vídeos reais de quadra (`quadra_2.MOV`, `quadra_3.MOV`, `treino_3.mp4`), exportar os `(frame, x, y)` consecutivos para CSV, revisar rapidamente só os frames com erro e fazer **Fine-Tuning** do WASB! Em 1 fim de semana você tem um modelo calibrado para a sua quadra e iluminação.

---

## 3. Como Adicionar Detecção Automática da Quadra no App

Hoje você clica nos 4 cantos da meia-quadra manualmente. Para tornar isso automático e competitivo:

1. **Modelo de 14 Keypoints da Quadra:**
   - Usar o projeto open source **TennisCourtDetector (PyTorch)** ou treinar um **YOLO11n-Pose** (customizado com 14 keypoints: os 4 cantos externos de duplas, os 4 de simples, os 4 das caixas de saque e os 2 pontos da linha central em T).
2. **Fluxo Inteligente no App iOS (Economia de Bateria + Zero Erro):**
   - **Passo 1 (Alinhamento inicial):** Ao posicionar o celular no tripé, o modelo roda em **1 frame** (~30 ms no Neural Engine), encontra os 14 pontos e calcula a Matriz de Homografia $H_{3\times 3}$ com `cv2.findHomography(..., cv2.RANSAC)` (muito mais precisa com 14 pontos do que com 4!).
   - **Passo 2 (Confirmação visual + *Fallback* manual):** As linhas verdes aparecem sobre a quadra na tela do iPhone. Se alguma linha estiver coberta por sombra forte, o usuário pode simplesmente arrastar o ponto com o dedo (exatamente a UX que já validamos!).
   - **Passo 3 (Monitoramento pelo Giroscópio):** Durante o treino, a rede de quadra fica **100% desligada**. O app escuta o sensor `CoreMotion` do iPhone: se o tripé mexer mais de `0,5°`, ele dispara automaticamente 1 nova detecção em 30 ms e realinha a homografia sem interromper o treino!

---

## 4. Inventário Clean: O Que Aproveitar vs. O Que Descartar

Para deixar o projeto limpo, organizado e focado no que realmente importa para a evolução:

### ✅ MANTER E APROVEITAR NO SERVIDOR LOCAL (PC)
| Arquivo Atual | Por que importa e o que fazer com ele |
| :--- | :--- |
| [`app/core/storage.py`](../app/core/storage.py) | **Manter 100%.** Já gerencia `profiles.json`, histórico de sessões, ranking por nível e `homografia.json` sem precisar de banco de dados. |
| [`app/data/profiles.json`](../app/data/profiles.json) e [`homografia.json`](../app/data/homografia.json) | **Manter.** Persistência leve, legível e imediata no servidor local. |
| [`app/app_main.py`](../app/app_main.py) | **Enxugar e manter como API Local.** Remover o código de captura de webcam Iriun/DirectShow e manter os endpoints REST (`/api/init`, `/api/profile`, `/api/ranking`, + novo endpoint `POST /api/sync/session` para receber os treinos do iPhone). |
| [`src/input_videos/`](../src/input_videos/) | **Manter.** São os seus vídeos de referência (*benchmark*) para validar o WASB e a detecção automática de quadra antes de exportar para o iPhone. |
| [`models/yolov8_best_2.pt`](../models/yolov8_best_2.pt) | **Manter como baseline e ferramenta de *auto-labeling*.** Excelente para pré-anotar novos vídeos e comparar a evolução de precisão contra o WASB. |

### 🔄 LÓGICA VALIDADA QUE SERÁ PORTADA PARA O APP iOS (Swift)
| Módulo Atual (Python) | Como vai para o iPhone |
| :--- | :--- |
| [`app/core/homography.py`](../app/core/homography.py) | Portar a lógica de Matriz $H_{3\times 3}$, conversão `(u, v) -> (x_m, y_m)` e validação estrita dentro do polígono da quadra para Swift (`Accelerate` / OpenCV iOS). |
| [`app/core/game_engine.py`](../app/core/game_engine.py) | Portar integralmente (~150 linhas): divisões de zonas (Básico 2, Médio 3, Avançado 6), filtro de 1º quique, pontuação (`+10` / `-5`) e mapa de calor por zona. |
| [`trackers/ball_tracker.py`](../trackers/ball_tracker.py) *(lógica `detect_bounces`)* | Portar e evoluir o **filtro físico anti-rebatida** (restituição $e < 1$ + inversão horizontal), adicionando o **ajuste parabólico** e a verificação de distância até o jogador. |
| [`app/static/`](../app/static/) *(Identidade Visual)* | O código HTML/CSS/JS **não vai para o iPhone**, mas todo o **Design System Stealth Dark Minimal** (cores `#09090b` + `#10b981`, fluxo Perfil $\rightarrow$ Hub $\rightarrow$ Quadra 2D $\rightarrow$ Vídeo 78%/22% + Popup) serve de **guia pronto de UI/UX** para construir as telas em SwiftUI! |

### 🗑️ DESCARTAR / ARQUIVAR (Para deixar o projeto 100% clean)
| Item Atual | Motivo do descarte |
| :--- | :--- |
| `main.py` e `yolo_inference.py` | Scripts CLI legados de testes iniciais; toda a lógica de vídeo já está centralizada no `app/` e em `trackers/`. |
| `TopTraining.exe` | Launcher específico de Windows; desnecessário quando o foco vira API local + App iOS. |
| `models/yolov8_best.pt`, `yolov8_best_3.pt`, `yolov8_last*.pt` e `src/models/yolo5_last.pt` | Pesos antigos/intermediários que só ocupam espaço em disco; manter apenas `yolov8_best_2.pt` (e futuramente o `wasb_tennis.pt` / `court_keypoints.pt`). |
| `runs/detect/` e `runs/Ball_Tracker/` | Saídas antigas de testes manuais de vídeo. |
| `customtkinter` e `dearpygui` no `requirements.txt` | Dependências de testes antigos de interface desktop que não são usadas em nenhum lugar do código atual. |
| Bloco `_open_camera_low_latency` / `_run_camera_session` (Iriun) em `app_main.py` | Código específico para tentar capturar celular via webcam USB/Iriun no Windows — deixa de fazer sentido com o processamento rodando nativamente no iPhone. |

---

## 5. Plano de Execução Passo a Passo (Roadmap Clean)

### Fase 0 — Faxina e Base Limpa (1 dia)
1. Arquivar/remover os arquivos listados na seção de descarte (`main.py`, `yolo_inference.py`, pesos antigos, dependências `customtkinter`/`dearpygui`).
2. Reorganizar o repositório em 3 pastas claras:
   - `ml_lab/` — Treino, validação e exportação CoreML (`WASB`, `TennisCourtDetector`, scripts de conversão `.mlpackage`).
   - `local_server/` — Nosso FastAPI enxuto (`profiles.json`, ranking, sync com iOS e visualizador web opcional).
   - `ios_app/` — Projeto SwiftUI + AVFoundation + CoreML.

### Fase 1 — Evolução da IA e Física no PC/Colab (Antes de tocar no Swift)
Validar 100% da precisão nos nossos 5 vídeos gravados (`treino_1..3`, `quadra_2..3`) no PC antes de portar:
1. **Substituir/comparar YOLO pelo `WASB` (PyTorch):** Testar o WASB pré-treinado nos 5 vídeos e medir o ganho de *Recall* nas bolas distantes (`quadra_2`, `quadra_3`, `treino_2`).
2. **Integrar Detecção Automática de Quadra (14 Keypoints):** Integrar o `TennisCourtDetector` (ou `YOLO11n-Pose`) e validar o erro de reprojeção da matriz $H$ gerada automaticamente.
3. **Evoluir Detecção de Quique:**
   - Trocar interpolação linear por **ajuste parabólico de 2º grau** (`np.polyfit`).
   - Adicionar **YOLO11n-Pose / MediaPipe** para cruzar a posição das mãos/raquete com a bola e zerar falsos positivos de rebatida.

### Fase 2 — Exportação para Apple CoreML (`.mlpackage`)
No Python (no PC/Colab), converter os 3 modelos validados usando **`coremltools`** em **FP16** (metade do tamanho e 2× mais rápido no Neural Engine):
1. `CourtKeypoints.mlpackage` (roda 1× no início ou quando o giroscópio mexer).
2. `WASB_BallTracker.mlpackage` (entrada: 3 frames empilhados `512×288` $\rightarrow$ saída: heatmap da bola).
3. `PlayerPose.mlpackage` (ou usar o **`VNDetectHumanBodyPoseRequest` nativo da Apple Vision Framework**, que já vem pronto no iOS, ocupa **0 MB** no app e roda ultrarrápido no Neural Engine!).

> **Dica de ouro no iOS:** A Apple já entrega detecção de corpo/mãos do jogador pronta no framework nativo **Apple Vision (`VNDetectHumanBodyPoseRequest`)**! Você nem precisa empacotar um 3º modelo de pose no app — economiza memória, bateria e tempo de desenvolvimento!

### Fase 3 — App iOS Nativo (MVP Competitivo)
1. **Captura:** Tela de câmera em **1080p @ 60 FPS** com controle de exposição/obturador rápido (`AVCaptureDevice.setExposureModeCustom`).
2. **Calibração Automática + Ajuste Manual:** Executa `CourtKeypoints.mlpackage`, desenha o polígono verde da quadra e monitora o tripé com `CoreMotion`.
3. **Loop de Tempo Real:** Mantém um buffer circular dos últimos 3 frames na GPU (`CVPixelBuffer`), roda `WASB_BallTracker.mlpackage` + `Apple Vision Pose` + lógica portada de `Homography` + `GameEngine` em Swift, dando feedback sonoro imediato (`AVAudioEngine`) no fone Bluetooth/AirPods ou alto-falante.
4. **Interface Stealth Dark Minimal:** Replicar exatamente a UX limpa que já definimos (Perfil $\rightarrow$ Hub $\rightarrow$ Escolha de Zona na Quadra 2D $\rightarrow$ Treino $\rightarrow$ Resumo com Mapa de Calor).

### Fase 4 — Integração com o Servidor Local (PC)
1. Adicionar no nosso FastAPI (`app/app_main.py`) o endpoint `POST /api/sync/session` recebendo o JSON da sessão concluída no iPhone e salvando em `app/data/profiles.json`.
2. Expor o FastAPI na rede Wi-Fi local (`host="0.0.0.0"`, porta `8000`) para que o iPhone sincronize automaticamente o histórico e baixe o Ranking atualizado sempre que estiver na mesma rede que o seu PC.
