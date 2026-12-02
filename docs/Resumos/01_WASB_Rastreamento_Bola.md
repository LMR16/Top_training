# 01 — WASB (*Widely Applicable Strong Baseline*) — Rastreamento Temporal da Bola

---

## 1. O que é o WASB? (Conceito Técnico)
O **WASB** (*Widely Applicable Strong Baseline for Sports Ball Detection and Tracking*, publicado na conferência BMVC 2023 pela NTT Communications) é uma arquitetura de rede neural convolucional projetada especificamente para **detectar e rastrear bolas pequenas e ultrarrápidas** em esportes como tênis, badminton, tênis de mesa e futebol.

Diferente de detectores genéricos de objetos, o WASB combina **três pilares fundamentais**:
1. **Backbone HRNet (*High-Resolution Network*) leve (~1,48 milhão de parâmetros):** Em vez de reduzir drasticamente a resolução da imagem nas camadas intermediárias (onde uma bola de `6×6 px` desapareceria), a HRNet mantém **ramos paralelos em alta resolução espacial** do início ao fim da rede, fundindo contexto global e detalhe fino continuamente.
2. **Entrada Temporal Multi-Frame (3 quadros empilhados):** Em vez de analisar 1 fotografia isolada (`3 canais RGB`), o WASB recebe os **3 frames consecutivos** ($I_{t-2}, I_{t-1}, I_t$) concatenados no eixo de canais, formando um tensor de **`9 canais`** (`1 × 9 × 288 × 512`). Por enxergar o deslocamento temporal dentro da própria convolução, a rede aprende a física do movimento da bola.
3. **Saída por Mapa de Calor (*Heatmap*) + Refinamento Subpixel:** Em vez de prever retângulos (*bounding boxes*), a rede produz uma matriz de probabilidades em $[0, 1]$ via função sigmoide onde **apenas o centro da bola em movimento acende** como uma mancha gaussiana 2D. A coordenada exata $(c_x, c_y)$ é extraída pelo centro de massa ponderado numa janela $5 \times 5$ ao redor do pico máximo (`argmax`):
   $$c_x = \frac{\sum_{i,j \in 5\times 5} x_{i,j} \cdot H(i,j)}{\sum_{i,j \in 5\times 5} H(i,j)}, \qquad c_y = \frac{\sum_{i,j \in 5\times 5} y_{i,j} \cdot H(i,j)}{\sum_{i,j \in 5\times 5} H(i,j)}$$

---

## 2. Como está sendo usado no Projeto

### 2.1. No Aplicativo de PC (`Top_training/`)
- **Implementação:** [`trackers/wasb_tracker.py`](../../trackers/wasb_tracker.py) + [`trackers/_hrnet_wasb.py`](../../trackers/_hrnet_wasb.py), carregando os pesos PyTorch `models/wasb_tennis_best.pth.tar` (`5,82 MB`).
- **Fluxo de execução:**
  - Mantém uma fila deslizante (`self.ring`) com os 3 últimos frames redimensionados para `512×288` e normalizados com média/desvio padrão ImageNet ($\mu = [0.485, 0.456, 0.406]$, $\sigma = [0.229, 0.224, 0.225]$).
  - Roda inferência em **PyTorch** (CPU no notebook comum ou GPU CUDA quando disponível) e devolve `{1: [x1, y1, x2, y2]}` compatível com a interpolação e com o detector de quiques.
  - Salva as detecções em cache binário (`stubs/<video>_wasb_tennis_best_detections.pkl`) para que análises repetidas abram em `< 0,2 s`.
  - **Visualização diferenciada:** No player web ([`app/app_main.py`](../../app/app_main.py)), o WASB exibe um **rastro cônico curto (~9 frames) e semitransparente em Verde Esmeralda (`#10b981`)**, permitindo comparar visualmente com o **YOLOv8 (Azul Ciano)**.

### 2.2. No Aplicativo Nativo iOS (`TopTraining_iOS/` — iPhone SE 2+)
- **Conversão:** Exportado via [`ml_pipeline/export_wasb_coreml.py`](../../TopTraining_iOS/ml_pipeline/export_wasb_coreml.py) com **`coremltools`** para o formato **`WASB_BallTracker.mlpackage`** em **quantização FP16** — ocupando apenas **`2,46 MB`**!
- **Otimização embutida:** A normalização ImageNet (`(x - mean) / std`) e a sigmoide final já ficam soldadas dentro do próprio grafo CoreML.
- **Execução em Hardware Dedicado:** No **iPhone SE 2 (Apple A13 Bionic)**, [`FrameRingBuffer.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/FrameRingBuffer.swift) prepara os 3 frames na GPU (`CoreImage`) e [`BallTrackerCoreML.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/BallTrackerCoreML.swift) despacha o tensor diretamente para o **Apple Neural Engine (ANE — 8 núcleos / 5 TOPS)** com `computeUnits = .all`, rodando em **~11 a 16 ms por frame** (~30 FPS reais em quadra, muito mais rápido que a CPU de um PC comum!).

---

## 3. Comparação Direta: WASB vs. Método Antigo (YOLOv8)

| Critério Técnico | Método Antigo: **YOLOv8 (`yolov8_best_2.pt`)** | Método Novo: **WASB (`wasb_tennis_best`)** |
| :--- | :--- | :--- |
| **Entrada da Rede** | 1 frame isolado (`3 canais RGB`, `640×640`) | **3 frames consecutivos** (`9 canais RGB`, `512×288`) |
| **Tipo de Saída** | Caixa delimitadora `[x1, y1, x2, y2]` + confiança | **Mapa de calor (*heatmap*)** com centroide subpixel |
| **Detecção Bruta no `treino_3.mp4`** | `82,7%` (`177/214` frames) | **`95,3%`** (`204/214` frames — **`~96,2%`** dos frames úteis!) |
| **Bolas com *Motion Blur* (golpes fortes)** | Perde detecção quando a bola vira um rastro alongado | **Excelente** — reconhece o padrão de deslocamento entre 3 quadros |
| **Bolas Distantes (fundo da quadra)** | Degradação severa (`< 4×4 px` após *downscale* $3\times$) | **Alta retenção** graças aos ramos paralelos de alta resolução da HRNet |
| **Bolas Paradas no Chão** | Detecta como falso positivo (exigia filtro externo `cv2.absdiff`) | **Ignora nativamente** (se não move nos 3 frames, o heatmap não acende) |
| **Custo na CPU do PC vs. NPU do iPhone** | Mais leve na CPU do PC (~120 ms/frame) | Mais pesado na CPU do PC (~400 ms/frame), mas **ultrarrápido no Neural Engine do iPhone (~14 ms/frame em FP16 / 2,46 MB)** |
