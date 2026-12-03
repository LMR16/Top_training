# 02 — YOLOv8 e Roboflow — Detecção de Objetos Customizada (Baseline e Modo Comparativo)

---

## 1. O que são o YOLOv8 e o Roboflow? (Conceito Técnico)
- **YOLOv8 (*You Only Look Once*, versão 8 — Ultralytics):** É uma rede neural de **Detecção de Objetos (*Object Detection*)** em estágio único (*single-shot*). Em uma única passagem pela imagem, ela divide o quadro em grades multiescala e prevê simultaneamente **retângulos delimitadores (*bounding boxes*)** `[x1, y1, x2, y2]`, a classe do objeto (`tennis_ball`) e o nível de confiança (`conf`), aplicando **NMS (*Non-Maximum Suppression*)** para eliminar caixas duplicadas sobre o mesmo objeto.
- **Roboflow:** Plataforma web utilizada para **curadoria de dataset e anotação manual (*labeling*)**, onde cada frame extraído dos vídeos de tênis recebeu manualmente um retângulo ao redor da bola, gerando arquivos `.txt` no formato normalizado YOLO (`class x_center y_center width height`) e aplicando *data augmentation* antes do treino.
- **Transfer Learning:** Em vez de treinar a rede neural do zero (o que exigiria centenas de milhares de imagens), partimos dos pesos base `yolov8n.pt` (Nano, pré-treinado no dataset COCO) e realizamos o re-treinamento (*fine-tuning*) especializado na classe única `tennis_ball` usando uma GPU **NVIDIA Tesla T4** no **Google Colab** (reduzindo o tempo de treino de dezenas de horas na CPU local para poucos minutos).

---

## 2. Evolução Obtida e Como está sendo usado no Projeto

### 2.1. Evolução das Versões Treinadas
1. **Baseline genérico (`yolov8n.pt` — COCO):** Detectava apenas **~1,4%** dos frames com bola de tênis devido ao tamanho diminuto da bola e confusão com o fundo.
2. **Modelo Customizado de Produção (`models/yolov8_best_2.pt`, `6,21 MB`):**
   - **Precision:** `91,5%` (baixíssima taxa de falsos positivos)
   - **Recall:** `81,8%`
   - **mAP@50:** `86,1%` | **mAP@50-95:** `62,4%`
   - **Taxa bruta em `treino_3.mp4`:** `82,7%` (`177/214` frames); em `treino_1.mp4`: `80,4%` (`254/316` frames).

### 2.2. Como Roda no App PC (`trackers/ball_tracker.py`)
Para compensar o fato de o YOLOv8 olhar apenas **1 frame estático por vez**, implementamos um pipeline de proteção ao redor dele em [`trackers/ball_tracker.py`](../../trackers/ball_tracker.py):
1. **Inferência:** `self.model.predict(frame, conf=0.15, imgsz=640)`.
2. **Filtro de Movimento Real (`cv2.absdiff`):** Calcula a diferença absoluta média em escala de cinza entre o frame atual e o anterior dentro da caixa da bola; se $\Delta I < 5{,}5$, descarta a caixa (elimina bolas paradas no chão e logos estáticos).
3. **Continuidade Espacial:** Concede bônus de até $+0{,}25$ no score para caixas próximas da última posição conhecida da bola em jogo ($d \le 160 \cdot \Delta f$).
4. **Remoção de Picos Isolados (`_remove_isolated_spikes`):** Remove detecções isoladas com salto aparente $> 220\text{ px/frame}$ em relação aos vizinhos.
5. **Papel Atual no App PC:** Mantido como **opção selecionável na interface** ao lado do WASB (renderizado com **rastro cônico curto semitransparente em Azul Ciano `#38bdf8`**), permitindo demonstrar em apresentações e testes a evolução direta **YOLOv8 vs. WASB** sobre o mesmo vídeo!

---

## 3. Comparação: Papel do YOLOv8 vs. Modelos Novos (WASB e TennisCourtDetector)

| Aspecto | YOLOv8 + Roboflow (Fase 1 e 2) | WASB + TennisCourtDetector (Fase 3 e iOS) |
| :--- | :--- | :--- |
| **Tipo de Problema** | *Object Detection* (retângulos em 1 foto) | *Temporal Heatmap Tracking* (bola em 3 frames) + *Keypoint Estimation* (14 pontos da quadra) |
| **Trabalho Manual de Dataset** | Alto (anotar centenas de caixas no Roboflow) | Baixo na fase inicial (pesos pré-treinados open source em +20.000 frames de tênis) |
| **Precisão em Bolas Pequenas / Borradas** | Boa perto da câmera; cai no fundo da quadra (`41,9%` em `quadra_2.MOV`) | Muito superior (enxerga trajetória temporal e mantém alta resolução) |
| **Dependência de Heurísticas** | Exige `cv2.absdiff` + filtro de spikes para ignorar bolas paradas | Movimento é intrínseco à rede de 3 frames |
| **Velocidade na CPU do PC** | **Mais rápido na CPU pura** (~3× mais rápido que o WASB em PyTorch CPU) | Mais lento em PyTorch CPU, porém **ideal para CoreML FP16 no iPhone SE 2 (`2,46 MB`)** |
