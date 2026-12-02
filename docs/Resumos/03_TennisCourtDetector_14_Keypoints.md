# 03 — TennisCourtDetector (14 Keypoints) — Detecção Automática da Quadra

---

## 1. O que é o TennisCourtDetector? (Conceito Técnico)
O **TennisCourtDetector** (baseado no repositório open source `yastrebksv/TennisCourtDetector`) é uma rede neural de **Estimação de Pontos-Chave (*Keypoint Estimation*)** com arquitetura estilo **U-Net / Encoder-Decoder (`BallTrackerNet`)**, treinada especificamente para localizar os **14 cruzamentos oficiais das linhas brancas de uma quadra de tênis** a partir de um único frame (`640×360`).

### Mapa dos 14 Pontos-Chave Oficiais (`0` a `13`)
```text
  (0)━━━━━━(4)━━━━━━━━━━━━(6)━━━━━━(1)   <-- Linha de Fundo Distante (Duplas / Simples)
   ┃        ┃              ┃        ┃
   ┃       (8)━━━━(12)━━━━(9)       ┃    <-- Linha de Saque Distante + T
   ┃        ┃      ┃       ┃        ┃
  ━╋━━━━━━━━╋━━━━━━╋━━━━━━━╋━━━━━━━━╋━   <-- REDE (y = 11,885 m)
   ┃        ┃      ┃       ┃        ┃
   ┃      (10)━━━━(13)━━━━(11)      ┃    <-- Linha de Saque Próxima + T
   ┃        ┃              ┃        ┃
  (2)━━━━━━(5)━━━━━━━━━━━━(7)━━━━━━(3)   <-- Linha de Fundo Próxima (Duplas / Simples)
```
- **Saída da rede:** Tensor de **15 canais** (`1 × 15 × 360 × 640`): os 14 primeiros canais são *heatmaps* individuais de cada cruzamento de linha e o 15º canal é o fundo.
- **Descoberta crítica de pré-processamento (BGR vs. RGB):** Durante a validação prática no `treino_3.mp4`, descobrimos que os pesos originais (`model_tennis_court_det.pt`) foram treinados diretamente sobre imagens **BGR nativas do OpenCV** (sem conversão para RGB). Enviar RGB invertia as cores da quadra azul para alaranjado e deslocava todos os 14 pontos em ~55 px. Corrigindo para BGR + aplicando o pós-processamento geométrico, o erro médio despencou para **`2,68 px`**.

---

## 2. Como está sendo usado no Projeto

### 2.1. Pipeline de Refinamento em 3 Etapas (PC — `app/core/court_detector.py`)
No aplicativo de PC ([`app/core/court_detector.py`](../../app/core/court_detector.py)), acionado pelo botão **`Auto-Calibrar Quadra (IA 14 Pontos)`** (`POST /api/calibrate/auto`):
1. **Inferência U-Net (BGR):** Executa `models/model_tennis_court_det.pt` (`40,35 MB`) no frame atual e extrai a posição inicial de cada um dos 14 pontos via `cv2.HoughCircles` (com *fallback* por pico subpixel $5 \times 5$).
2. **Refinamento nas Linhas Brancas (`_refine_keypoint`):** Recorta uma janela `80×80 px` (em 720p) ao redor de cada ponto, binariza as linhas brancas pintadas no chão e usa `cv2.HoughLinesP` para encaixar o keypoint exatamente na **interseção analítica** entre a linha vertical e a horizontal da quadra.
3. **Homografia Global sobre 12 Combinações (`_CourtReference`):** Testa 12 conjuntos oficiais de 4 pontos entre os 14 detectados, escolhe a matriz de homografia global com menor erro euclidiano médio sobre toda a quadra e projeta exatamente os **4 cantos da meia-quadra de simples** (`Fundo Esq.`, `Fundo Dir.`, `Rede Dir.`, `Rede Esq.`).
   - *Resultado validado em `treino_3.mp4`:* **`14/14` keypoints detectados** e erro médio global de **`2,68 px`**.

### 2.2. No Aplicativo Nativo iOS (`TopTraining_iOS/` — iPhone SE 2+)
- **Conversão CoreML FP16:** Exportado via [`export_court_coreml.py`](../../TopTraining_iOS/ml_pipeline/export_court_coreml.py) para **`CourtKeypoints.mlpackage`** (**`20,20 MB`** — metade do tamanho PyTorch), já embutindo a troca de canais `RGB -> BGR` dentro do grafo da rede.
- **Execução Sob Demanda (Zero gasto contínuo de RAM/Bateria):** Em [`CourtDetectorCoreML.swift`](../../TopTraining_iOS/ios_app/Sources/VisionAI/CourtDetectorCoreML.swift), o modelo é carregado na memória **apenas 1 única vez** ao iniciar o treino (~25 ms no Neural Engine), extrai os keypoints da meia-quadra, calcula a posição da linha da rede e **é descarregado da RAM imediatamente** (essencial para os 3 GB de RAM do iPhone SE 2).
- **Recalibração Inteligente por Giroscópio (`MotionGuard.swift`):** Durante o treino, o detector fica desligado (0% de processamento); se o giroscópio (`CoreMotion`) detectar que o tripé mexeu $> 0{,}5^\circ$, ele re-executa 1 única vez automaticamente!

---

## 3. Comparação: Detecção Automática (14 Keypoints) vs. Calibração Manual Antiga

| Critério | Método Antigo: **Calibração 100% Manual (4 Cliques)** | Método Novo: **TennisCourtDetector (14 Keypoints + Fallback Manual)** |
| :--- | :--- | :--- |
| **Experiência do Usuário** | Precisava clicar e arrastar os 4 cantos toda vez que mudava o vídeo ou a posição do tripé | **1 clique no PC** ou **100% automático ao abrir a câmera no iPhone** |
| **Precisão Geométrica** | Dependente da precisão do dedo/mouse nos 4 cantos (especialmente na linha da rede, que não tem marcação pintada no chão) | Usa até **14 pontos simultâneos** + encaixe automático nas linhas brancas (`HoughLinesP`) + projeção exata da linha da rede (`2,68 px`) |
| **Estabilidade se o Tripé Mexer** | Perdia toda a calibração até o usuário pausar e recalibrar na mão | No iOS, `CoreMotion` detecta o balanço e recalibra sozinho em ~25 ms |
| **Robustez em Condições Difíceis** | Funciona mesmo com sombra extrema ou quadra sem linhas nítidas | **Mantém o arraste manual como *fallback*** (botão `Ajustar Quadra` no iPhone e arraste no PC), unindo o melhor dos dois mundos |
