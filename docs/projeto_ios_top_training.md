# Especificação Completa de Implementação — Top Training iOS (Edge AI + Servidor Local PC)

> **Propósito deste documento:** Blueprint técnico completo do novo projeto **Top Training iOS** — um aplicativo nativo para iPhone capaz de detectar a quadra automaticamente, rastrear bolas de tênis em tempo real com erro mínimo usando **CoreML + Apple Neural Engine**, dar feedback sonoro imediato ao jogador e sincronizar resultados com o **servidor local (PC FastAPI)** sem necessidade de banco de dados em nuvem.

---

## 1. Conceito e Modos de Operação

O projeto adota uma **Arquitetura Híbrida Local-First**:
- **Na Quadra (100% Offline no iPhone):** Captura de vídeo, detecção de quadra, rastreamento da bola, física de quiques, pontuação e feedback sonoro rodam **integralmente no chip do iPhone**.
- **Em Casa / Wi-Fi Local (Servidor PC FastAPI):** O PC recebe o resumo leve (JSON) das sessões, persiste em `profiles.json`, gera o Ranking e atua como estação de treinamento/exportação dos modelos de IA.

### Dois Modos Inteligentes (Adaptados ao Modelo de iPhone)
1. **Modo Tempo Real (*Live Edge AI*):** Processa a bola ao vivo a **30 FPS** (iPhones SE 2 / XR / 11) ou **60 FPS** (iPhones 12 Pro em diante), emitindo bipes imediatos no fone Bluetooth/AirPods a cada quique válido na zona-foco.
2. **Modo Alta Precisão (*Record & Analyze*):** Grava o treino em **1080p @ 60 FPS** com obturador rápido (*zero aquecimento*, ideal para iPhones mais antigos ou dias de calor extremo) e processa a trajetória em lote logo após o término (no próprio iPhone ou enviando o `.MOV` para o PC).

---

## 2. Requisitos de Hardware, Software e Ambiente

### 2.1. Matriz de Compatibilidade por Geração de iPhone

| Categoria | Modelos de iPhone | Chip & Neural Engine (ANE) | RAM | Lente Ultra-Wide (0.5x)? | Desempenho Esperado no Top Training |
| :--- | :--- | :--- | :---: | :---: | :--- |
| **Abaixo do Mínimo** | iPhone 8, 8 Plus, X | **A11 Bionic** (2-core ANE, ~0,6 TOPS) | 2–3 GB | Não | **Não suporta tempo real com qualidade.** Sem suporte ao iOS 17+. Uso viável apenas no **Modo Gravação + Envio ao PC**. |
| **Mínimo Funcional (Tempo Real 30 FPS)** | **iPhone XS, XR, 11, SE (2ª geração / 2020)** | **A12 / A13 Bionic** (8-core ANE, **5 TOPS**) | 3–4 GB | Apenas iPhone 11 | **Ótimo custo-benefício.** Roda **WASB leve (`384×224` ou `512×288` FP16)** ou **YOLOv8n FP16** a **30 FPS** + filtro cinemático puro em Swift. Requer gerenciamento térmico e tripé um pouco mais afastado (no SE 2/XR). |
| **Recomendado (Experiência Completa)** | **iPhone 12, 13, 14, SE (3ª geração)** | **A14 / A15 Bionic** (16-core ANE, **11–15,8 TOPS**) | 4–6 GB | Sim *(exceto SE 3)* | **Tempo real 30–60 FPS** com folga térmica, **WASB `512×288` FP16** + **Apple Vision Pose** (anti-rebatida visual) + lente 0.5x para enquadrar a quadra de perto. |
| **Ideal / Pro (Nível Comercial Máximo)** | **iPhone 15, 15 Pro, 16, 16 Pro** | **A16 / A17 Pro / A18** (16-core ANE, **17–38 TOPS**) | 6–8 GB | Sim | **60 FPS constantes em alta resolução** com múltiplos modelos simultâneos (WASB + Pose + Re-checagem de quadra), zero *thermal throttling* e exportação rápida de *highlights*. |

> **Regra de Ouro de Requisito Mínimo Oficial:**
> - **Para Tempo Real no App:** **iPhone XS / XR / SE (2ª geração) ou superior** (Chip **A12 Bionic+** com Neural Engine de 8 núcleos e **iOS 16.0+**, idealmente **iOS 17.0+**).
> - **Para Modo Gravação + Análise no PC:** Qualquer iPhone com câmera 1080p @ 60 FPS (desde o **iPhone 8**).

### 2.2. Requisitos de Desenvolvimento e Infraestrutura
- **Para Compilar o App iOS:**
  - **macOS** com **Xcode 15 ou superior** (Swift 5.9+, SwiftUI, CoreML).
  - *Se você desenvolve em Windows:* usar um Mac/Mac Mini, **MacinCloud** (aluguel por hora), ou pipeline automático de build no **GitHub Actions (`macos-latest`)**.
  - **Conta Apple ID gratuita:** permite instalar e testar o app no seu próprio iPhone via cabo USB (validade de 7 dias por instalação). Para distribuir via **TestFlight** ou App Store, é necessária a licença *Apple Developer Program* (US\$ 99/ano).
- **Para o Servidor Local e Laboratório de IA (Seu PC atual):**
  - Windows 10/11 ou Linux com **Python 3.10+**, FastAPI, Uvicorn, OpenCV, PyTorch e `coremltools`.
  - **Google Colab** (GPU NVIDIA T4 gratuita) para treinar/ajustar os pesos do **WASB** e do **Detector de Quadra** antes de converter para CoreML.
- **Requisitos Físicos na Quadra:**
  - **Tripé de 1,8 m a 2,2 m** ou suporte de grade/alambrado centralizado atrás da linha de fundo (altura elevada reduz oclusões pelo corpo do jogador e melhora muito a precisão da homografia).
  - **Fone Bluetooth / AirPods** (opcional, altamente recomendado para ouvir o feedback sonoro instantâneo de acerto/erro sem interromper o treino).

---

## 3. Arquitetura do Novo Projeto e Organização de Pastas

```text
TopTraining_iOS_Project/
├── ml_pipeline/                        # [PYTHON / COLAB] Treino, Validação e Exportação CoreML
│   ├── datasets/                       # Sequências consecutivas (trios de frames) para WASB e 14 keypoints
│   ├── train_wasb.py                   # Fine-tuning do WASB (3 frames empilhados -> Heatmap da bola)
│   ├── train_court_keypoints.py        # Treino/validação do detector de 14 pontos-chave da quadra
│   ├── export_coreml.py                # Converte .pt -> .mlpackage (FP16) via coremltools
│   └── benchmark_videos.py             # Valida precisão/recall nos vídeos gravados antes de ir pro iOS
│
├── local_server/                       # [PYTHON / PC] Servidor Local Enxuto (Sem Banco de Dados Externo)
│   ├── server_main.py                  # FastAPI (host 0.0.0.0:8000): Sync JSON, Ranking e Análise Pesada
│   ├── core/
│   │   └── storage.py                  # Reaproveitado 100% do projeto atual (profiles.json / ranking)
│   └── data/
│       └── profiles.json               # Perfis, sessões sincronizadas do iPhone e ranking por nível
│
└── ios_app/                            # [SWIFT / XCODE] Aplicativo Nativo iOS
    ├── TopTraining.xcodeproj
    ├── Models/                         # Modelos de IA embarcados (FP16 otimizados p/ Neural Engine)
    │   ├── WASB_BallTracker.mlpackage  # ~6–12 MB (Entrada: 3 frames 512x288 | Saída: Heatmap 1 canal)
    │   └── CourtKeypoints.mlpackage    # ~8–15 MB (Entrada: 1 frame 640x360 | Saída: 14 pontos da quadra)
    ├── Capture/
    │   ├── CameraEngine.swift          # AVFoundation (60 FPS, Shutter 1/500s, Foco Travado, CVPixelBuffer)
    │   └── MotionGuard.swift           # CoreMotion (Giroscópio: detecta se o tripé balançou)
    ├── VisionAI/
    │   ├── FrameRingBuffer.swift       # Buffer circular GPU com os últimos 3 frames consecutivos
    │   ├── BallTrackerCoreML.swift     # Executa WASB no Neural Engine e extrai centroide subpixel (u, v)
    │   ├── CourtDetectorCoreML.swift   # Executa CourtKeypoints 1x no início e calcula matriz H
    │   └── PlayerPoseHelper.swift      # (Opcional p/ A14+) VNDetectHumanBodyPoseRequest nativo da Apple
    ├── Domain/                         # Lógica Matemática Portada do nosso Python (app/core/)
    │   ├── HomographyEngine.swift      # Matriz H 3x3 (Accelerate/simd), pointInPolygon e pixel <-> metros
    │   ├── BouncePhysicsEngine.swift   # Ajuste parabólico + Filtro Anti-Rebatida (restituição e < 1)
    │   ├── GameEngine.swift            # Zonas (Básico 2 / Médio 3 / Avançado 6), Cooldown, Placar (+10/-5)
    │   └── ThermalManager.swift        # Monitora ProcessInfo.thermalState (proteção p/ iPhone SE 2)
    ├── Audio/
    │   └── SoundFeedbackEngine.swift   # AVAudioEngine (Bipes 880Hz/220Hz e voz curta no Bluetooth/AirPods)
    ├── Sync/
    │   ├── LocalSessionStore.swift     # Salva JSONs offline no armazenamento interno do iPhone
    │   └── PCServerSyncClient.swift    # URLSession -> POST http://<IP-PC>:8000/api/sync/session
    └── UI/                             # SwiftUI no estilo Stealth Dark Minimal (#09090B + #10B981)
        ├── ProfileSelectView.swift     # Tela 1: Box Central de Perfil
        ├── PlayerHubView.swift         # Tela 2: Hub do Jogador (Iniciar Treino / Ranking / Sync PC)
        ├── CourtPrepView.swift         # Tela 3: Nível + Clique na Zona-Foco na Quadra 2D
        ├── LiveTrainingView.swift      # Tela 4: Câmera + Alinhamento da Quadra + HUD Minimalista
        └── SessionSummaryView.swift    # Tela 5: Mapa de Calor da Sessão + Ranking Local
```

---

## 4. Responsabilidades Detalhadas: O Que Fica Responsável Pelo Quê

### 4.1. Pipeline de Execução por Frame no iPhone (Orçamento de Tempo para 30 FPS = `< 33,3 ms`)

| Módulo / Componente | Tecnologia | Responsabilidade Exata | Frequência de Execução | Tempo Médio (A13 / SE 2) |
| :--- | :--- | :--- | :---: | :---: |
| **`CameraEngine`** | `AVFoundation` | Captura frames `1080p` em `60 FPS`, trava foco na quadra, configura exposição/obturador rápido (`1/500s`–`1/1000s` em luz natural) para eliminar *motion blur* e entrega `CVPixelBuffer` direto na GPU (zero cópia em CPU). | 60 Hz (envia 30 Hz p/ IA no SE 2) | ~1,0 ms |
| **`MotionGuard`** | `CoreMotion` | Lê o giroscópio em baixa frequência. Se o tripé ficar estável ($\Delta \theta < 0{,}5^\circ$), mantém a rede de quadra **desligada**. Se balançar, solicita 1 recalibração automática. | 10 Hz | < 0,1 ms |
| **`CourtDetectorCoreML`** | `CoreML` + `ANE` | Localiza os **14 pontos-chave da quadra** (linhas de fundo, simples, duplas e saque). Roda **apenas 1 vez ao iniciar o treino** (ou se `MotionGuard` disparar). Descarrega da memória após calibrar (crítico p/ 3 GB de RAM do SE 2!). | Sob demanda (1× no início) | ~25 ms *(pontual)* |
| **`FrameRingBuffer`** | `CoreImage` / `Metal` | Redimensiona o frame atual na GPU para `512×288` (ou `384×224` no SE 2) e empilha os 3 últimos frames $(I_{t-2}, I_{t-1}, I_t)$ em um tensor de 9 canais FP16. | 30 Hz | ~1,5 ms |
| **`BallTrackerCoreML`** | `CoreML` + `ANE` | Roda o **`WASB_BallTracker.mlpackage`** no Neural Engine. Recebe os 3 frames empilhados e devolve um *heatmap* onde apenas a bola em movimento acende. Extrai o centroide subpixel $(u, v)$ e a confiança `conf`. | 30 Hz | **~11 a 16 ms** |
| **`HomographyEngine`** | `simd` / `Accelerate` | Aplica a matriz $H_{3\times 3}$ (calculada com os 14 keypoints via RANSAC). Testa rigorosamente se $(u, v)$ está dentro do polígono da meia-quadra e projeta para metros $(x_m, y_m)$ na quadra oficial ($8{,}23\text{ m} \times 11{,}885\text{ m}$). | 30 Hz | < 0,1 ms |
| **`BouncePhysicsEngine`** | Swift Puro | Mantém janela dos últimos 30 pontos, ajusta arcos parabólicos ($y(t) = a t^2 + b t + c$), identifica o instante exato do impacto no chão e aplica o **Filtro Anti-Rebatida** (coeficiente de restituição $e < 1$ + inversão horizontal $\Delta x$). Em iPhones A14+, cruza opcionalmente com `VNDetectHumanBodyPoseRequest` (distância até os pulsos do jogador). | 30 Hz | ~0,3 ms |
| **`GameEngine`** | Swift Puro | Aplica o filtro de 1º quique (*cooldown* `0,95s`), verifica se $(x_m, y_m)$ caiu na zona-foco (Básico 2 / Médio 3 / Avançado 6), atualiza placar (`+10` / `-5`), precisão e mapa de calor por zona. | Por evento de quique | < 0,05 ms |
| **`SoundFeedbackEngine`** | `AVAudioEngine` | Toca imediatamente o bipe de acerto (880 Hz ascendente) ou erro (220 Hz grave) no alto-falante ou fone Bluetooth sem interromper música de fundo. | Por evento de quique | < 1,0 ms |
| **`ThermalManager`** | `Foundation` | Monitora `ProcessInfo.processInfo.thermalState`: reduz FPS ou alterna para *Modo Gravação Pura* antes que o iPhone aqueça demais sob o sol. | A cada 5 s | ~0 ms |
| **TOTAL POR FRAME (30 FPS)** | — | **Folga confortável abaixo do limite de 33,3 ms!** | **30 FPS reais** | **~14 a 20 ms** |

---

### 4.2. Responsabilidades do Servidor Local no PC (`local_server/` — FastAPI)

O servidor no PC **não** faz inferência ao vivo nem desenha a interface mobile. Ele é ultra-leve e responde apenas por:
1. **Receber sessões sincronizadas (`POST /api/sync/session`):** Grava o histórico de treinos vindos do iPhone diretamente em `local_server/data/profiles.json`.
2. **Servir perfis e ranking (`GET /api/profiles`, `GET /api/ranking`):** Devolve o ranking atualizado por nível (`Básico`, `Médio`, `Avançado`) para o iPhone exibir na tela de Ranking.
3. **Análise Offline Pesada (Opcional — `POST /api/analyze_upload`):** Caso um iPhone antigo (ex.: iPhone 8) ou um treino em *Modo Gravação* envie o vídeo `.MOV` pelo Wi-Fi local, o PC processa o vídeo em lote com modelos pesados (ex.: TrackNetV3 completo + *inpainting*) e devolve o relatório completo.

---

## 5. Como Será a Implementação (Guia Técnico Passo a Passo)

### Passo 1 — Preparação e Exportação dos Modelos para CoreML (Python)
Antes de abrir o Xcode, treinamos/validamos os modelos no Python e convertemos para `.mlpackage` em **FP16** (essencial para rodar no Neural Engine com metade da RAM):

```python
# Exemplo simplificado de export_coreml.py (WASB 3-frames -> CoreML FP16)
import torch
import coremltools as ct

# 1. Carrega o modelo WASB treinado em PyTorch (entrada: batch=1, 9 canais RGB [3 frames], H=288, W=512)
model = load_wasb_model("weights/wasb_tennis_best.pt").eval()
example_input = torch.rand(1, 9, 288, 512)

# 2. Faz o trace do grafo PyTorch
traced_model = torch.jit.trace(model, example_input)

# 3. Converte para Apple CoreML (.mlpackage) em FP16 mirando CPU + GPU + Neural Engine
mlmodel = ct.convert(
    traced_model,
    convert_to="mlprogram",
    inputs=[ct.TensorType(name="frames_3xRGB", shape=example_input.shape)],
    compute_precision=ct.precision.FLOAT16,
    compute_units=ct.ComputeUnit.ALL
)

mlmodel.save("ios_app/Models/WASB_BallTracker.mlpackage")
```
*(O mesmo processo é aplicado ao `CourtKeypoints.mlpackage` e, caso queira começar ainda mais rápido no dia 1, o nosso próprio `models/yolov8_best_2.pt` já exporta nativamente com 1 linha: `YOLO("models/yolov8_best_2.pt").export(format="coreml", half=True, imgsz=512)`!)*

---

### Passo 2 — Calibração Automática + Fallback Manual no iPhone
1. O usuário coloca o iPhone no tripé atrás da linha de fundo e toca em **Iniciar Treino**.
2. `CourtDetectorCoreML` analisa o frame atual em ~25 ms e desenha o polígono verde oficial da meia-quadra sobre o preview da câmera.
3. Se todos os cantos baterem com as linhas brancas, o jogador toca em **Confirmar** (ou um timer de 3 segundos confirma automaticamente). Se houver sombra forte cobrindo um canto, o jogador pode arrastar qualquer um dos 4 cantos com o dedo.
4. `HomographyEngine.swift` calcula a matriz $H_{3\times 3}$ (usando SVD/RANSAC sobre os 14 pontos ou 4 cantos) e libera o modelo `CourtKeypoints` da RAM.

---

### Passo 3 — Loop de Rastreamento e Detecção de Quiques (Swift)
1. `CameraEngine` entrega frames a **60 FPS** com obturador rápido (`1/500s`). Em aparelhos A12/A13 (como o **iPhone SE 2**), o app processa 1 a cada 2 frames (**30 FPS na IA**), enquanto continua gravando o vídeo em 60 FPS se o usuário ativar a gravação de *highlights*.
2. `FrameRingBuffer` mantém os 3 últimos frames (`t-2, t-1, t`) e envia para `BallTrackerCoreML`.
3. O *heatmap* retornado passa por uma busca de valor máximo + refinamento subpixel (centro de massa numa janela `5×5` ao redor do pico), entregando `(u, v)` exato em pixels.
4. `BouncePhysicsEngine` verifica em tempo real:
   - Se a bola estava descendo e inverteu/freou bruscamente em $Y$;
   - Se passa pelo **Filtro Anti-Rebatida** (restituição $e < 1$ e continuidade em $X$ — e nos iPhones A14+, distância $> 45\text{ cm}$ das mãos do jogador detectadas pelo `Apple Vision`);
   - Se `HomographyEngine.isInsideCourt(u, v)` é `true`.
5. Sendo um quique válido na meia-quadra, `GameEngine` computa `+10` ou `-5`, atualiza o mapa de calor 2D e dispara o som imediato via `SoundFeedbackEngine`.

---

### Passo 4 — Contrato de Sincronização com o Servidor Local (PC FastAPI)
Ao encerrar o treino, o iPhone salva o JSON localmente (`Documents/sessions/<uuid>.json`) e tenta enviar automaticamente para o PC (ou quando o usuário clicar em **"Sincronizar com PC"** no Wi-Fi de casa):

**Endpoint novo no PC (`POST http://<IP-DO-PC>:8000/api/sync/session`):**
```json
{
  "session_id": "2026-11-26T14-30-00_Lukas",
  "player": "Lukas",
  "device_model": "iPhone SE (2nd generation)",
  "level": "medio",
  "target_zone": 2,
  "score": 80,
  "hits": 9,
  "misses": 2,
  "accuracy": 81.8,
  "duration_sec": 420,
  "events": [
    {
      "shot_number": 1,
      "time_sec": 12.4,
      "x_m": 6.12,
      "y_m": 3.85,
      "zone_id": 2,
      "is_hit": true
    }
  ]
}
```
O FastAPI no PC chama `storage.record_session(...)` (já pronto no nosso [`app/core/storage.py`](../app/core/storage.py)!), grava no `profiles.json` e devolve o Ranking atualizado em JSON.

---

### Passo 5 — Gerenciamento Térmico e Bateria (Fundamental para iPhone SE 2)
Em quadra aberta sob o sol, o superaquecimento é o maior inimigo de qualquer app de visão computacional mobile. O `ThermalManager.swift` implementa 3 níveis automáticos:

| Estado (`ProcessInfo.thermalState`) | Ação Automática do App |
| :--- | :--- |
| **`.nominal` / `.fair`** | Operação padrão (30 FPS no SE 2 / 60 FPS em iPhone 13+). Preview da câmera normal. |
| **`.serious`** | Ativa **"Modo Quadra Econômico"**: reduz brilho da tela para 15% (o jogador já está jogando, não olhando a tela!), pausa renderização do preview ao vivo mantendo apenas a IA rodando a 20–24 FPS e o áudio ativo. Reduz o calor em ~40%! |
| **`.critical`** | Pausa a inferência em tempo real com aviso sonoro (*"Modo economia térmica ativado — gravando vídeo"*) e continua gravando o vídeo em disco para análise posterior sem perder o treino. |

---

## 6. Cronograma Sugerido de Construção (MVP Realista)

| Fase | Foco | Entregável Concreto |
| :--- | :--- | :--- |
| **Fase 1 (PC / Colab)** | **IA & Física** | Validar **WASB** + **Detector de 14 Keypoints** nos 5 vídeos atuais do PC e exportar `WASB_BallTracker.mlpackage` + `CourtKeypoints.mlpackage` em FP16. *(Alternativa ultra-rápida para o Dia 1: exportar nosso `yolov8_best_2.pt` atual para `.mlpackage` e trocar pelo WASB na sequência).* |
| **Fase 2 (PC FastAPI)** | **API de Sync** | Adicionar `POST /api/sync/session` no nosso servidor local (`host="0.0.0.0"`) usando o `storage.py` já pronto. |
| **Fase 3 (Xcode / iPhone)** | **Core Camera + CoreML** | Criar o protótipo Swift no iPhone SE 2 com `AVFoundation` (60 FPS + obturador rápido), rodando o modelo `.mlpackage` no Neural Engine e medindo o tempo real em milissegundos (meta: `< 20 ms/frame`). |
| **Fase 4 (Xcode / SwiftUI)** | **App Completo + Áudio** | Portar `HomographyEngine`, `BouncePhysicsEngine` e `GameEngine`, construir as 5 telas *Stealth Dark Minimal* em SwiftUI, adicionar `SoundFeedbackEngine` (AirPods) e `ThermalManager`. |
| **Fase 5 (Quadra Real)** | **Validação em Campo** | Testar 20 minutos contínuos no iPhone SE 2 na quadra: validar precisão de quiques vs. rebatidas, estabilidade térmica e sincronização automática com o `profiles.json` do PC. |
