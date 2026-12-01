# Guia Completo da Ação 1 — WASB + TennisCourtDetector (Teoria, Colab e Validação)

Este guia detalha passo a passo o que são os dois modelos de IA escolhidos para o **Top Training iOS**, exatamente como baixá-los/convertê-los no **Google Colab** e como **validar visualmente e numericamente** antes de compilar para o **iPhone SE 2**.

---

## 1. O que é o WASB (`WASB-SBDT`) e o que ele faz?

**WASB** significa ***Widely Applicable Strong Baseline for Sports Ball Detection and Tracking*** (artigo científico publicado para esportes de raquete/bola rápida como tênis, badminton e tênis de mesa).

### Como ele funciona por dentro (e por que vence o YOLO em tênis)
1. **Arquitetura:** Usa uma rede **HRNet (High-Resolution Network)** leve. Diferente do YOLO (que vai reduzindo muito a imagem nas camadas internas até perder objetos de `5×5 px`), a HRNet mantém **ramos paralelos em alta resolução espacial** do início ao fim.
2. **Entrada Multi-Frame (3 quadros juntos):**
   - Em vez de olhar 1 foto isolada (`3 canais RGB`), o WASB recebe **3 frames consecutivos empilhados** ($I_{t-2}, I_{t-1}, I_t$ = **`9 canais RGB`**) redimensionados para **`512×288`** (ou `384×224` para máxima leveza no iPhone SE 2).
   - Porque a rede vê os 3 quadros ao mesmo tempo, ela **aprende física de movimento**:
     - Enxerga bolas borradas (*motion blur*) em golpes de 140 km/h;
     - Enxerga bolas minúsculas (`4×4 px`) no fundo da quadra;
     - **Ignora automaticamente bolas paradas no chão** (sem precisar de `cv2.absdiff`!).
3. **Saída em Mapa de Calor (*Heatmap*):**
   - Em vez de tentar desenhar uma caixa `[x1, y1, x2, y2]` ao redor de uma bola de 6 pixels, a rede gera uma imagem de probabilidade `512×288` (valores `0.0` a `1.0`) onde **apenas o ponto exato do centro da bola brilha** (uma gaussiana 2D).
   - No Swift (`BallTrackerCoreML.swift`), pegamos o pico mais brilhante e fazemos uma média ponderada numa janela `5×5` ao redor dele para obter precisão **subpixel**.

---

## 2. O que é o `TennisCourtDetector` e o que ele faz?

O **`TennisCourtDetector`** (repositório open source `yastrebksv/TennisCourtDetector`) é uma rede neural estilo **U-Net / Encoder-Decoder** (baseada na estrutura do TrackNet) treinada especificamente para localizar os **14 cruzamentos oficiais das linhas de uma quadra de tênis** em 1 único frame (`640×360`).

### Mapa Exato dos 14 Pontos-Chave (Keypoints `0` a `13`)

```text
  (0)━━━━━━(4)━━━━━━━━━━━━(6)━━━━━━(1)   <-- Linha de Fundo Distante
   ┃        ┃              ┃        ┃
   ┃       (8)━━━━(12)━━━━(9)       ┃    <-- Linha de Saque Distante
   ┃        ┃      ┃       ┃        ┃
  ━╋━━━━━━━━╋━━━━━━╋━━━━━━━╋━━━━━━━━╋━   <-- REDE (y = 11.885 m)
   ┃        ┃      ┃       ┃        ┃
   ┃      (10)━━━━(13)━━━━(11)      ┃    <-- Linha de Saque Próxima
   ┃        ┃              ┃        ┃
  (2)━━━━━━(5)━━━━━━━━━━━━(7)━━━━━━(3)   <-- Linha de Fundo Próxima
```

- **Saída da rede:** 15 canais (`0..13` = *heatmap* de cada um dos 14 pontos-chave; canal `14` = fundo).
- **Como obtemos os 4 cantos da Meia-Quadra de Simples a partir desses 14 pontos:**
  - Para a **Meia-Quadra Próxima** (onde o jogador próximo está): pegamos os keypoints **`5` (Fundo Esq. `0, 0`), `7` (Fundo Dir. `8.23, 0`), `11` (Saque Dir. `8.23, 5.485`) e `10` (Saque Esq. `0, 5.485`)**.
  - Com esses 4 pontos calculamos a matriz de homografia $H$ da meia-quadra e projetamos via $H^{-1}$ a posição exata da **Rede Esquerda `(0, 11.885)`** e da **Rede Direita `(8.23, 11.885)`**!
  - Para a **Meia-Quadra Oposta (Distante)**: basta usar **`4, 6, 9, 8`** da mesma forma.
- **Vantagem no iPhone SE 2:** Como ele só precisa rodar **1 única vez** quando você posiciona o celular no tripé (e fica desligado da memória durante o treino, só reativando se o giroscópio `CoreMotion` acusar movimento), o custo contínuo na bateria é **0%**.

---

## 3. Passo a Passo Completo no Google Colab (Do Zero até os `.mlpackage`)

Abra o [Google Colab](https://colab.research.google.com/) $\to$ **Ambiente de execução $\to$ Alterar tipo de ambiente $\to$ GPU T4**.

### Passo 1 — Instalar dependências e clonar os dois repositórios
```bash
!pip install -q coremltools>=7.2 opencv-python-headless gdown

!git clone https://github.com/nttcom/WASB-SBDT.git
!git clone https://github.com/yastrebksv/TennisCourtDetector.git
!mkdir -p weights videos_teste outputs
```

### Passo 2 — Baixar os Pesos Pré-Treinados Direto no Colab (1 comando cada!)
1. **Peso do WASB Tênis — `wasb_tennis_best.pth.tar` (~6,1 MB — link oficial do `MODEL_ZOO.md`):**
   ```bash
   !gdown 14AeyIOCQ2UaQmbZLNQJa1H_eSwxUXk7z -O weights/wasb_tennis_best.pth.tar
   ```
2. **Peso do TennisCourtDetector — `model_tennis_court_det.pt` (link oficial do `yastrebksv/TennisCourtDetector`):**
   ```bash
   !gdown 1f-Co64ehgq4uddcQm1aFBDtbnyZhQvgG -O weights/model_tennis_court_det.pt
   ```
3. **Subir seus vídeos de validação:**
   - Faça upload dos arquivos do nosso projeto (`src/input_videos/treino_3.mp4` e `src/input_videos/quadra_2.MOV`) para `videos_teste/` no Colab, além dos scripts `validate_models.py`, `export_wasb_coreml.py` e `export_court_coreml.py` desta pasta.

### Passo 3 — Validar Visualmente e Numericamente ANTES de Exportar para iOS
Execute o script [`validate_models.py`](validate_models.py) no Colab sobre os seus vídeos reais:

```bash
!python validate_models.py \
  --video videos_teste/treino_3.mp4 \
  --wasb-repo WASB-SBDT \
  --wasb-weights weights/wasb_tennis_best.pth.tar \
  --court-repo TennisCourtDetector \
  --court-weights weights/model_tennis_court_det.pt \
  --out-dir outputs/
```

### Passo 4 — Exportar os 2 Modelos para CoreML FP16 (Prontos para o iPhone SE 2)
```bash
# 1) Exporta WASB (512x288 FP16 — padrão recomendado)
!python export_wasb_coreml.py \
  --weights weights/wasb_tennis_best.pth.tar \
  --wasb-repo WASB-SBDT \
  --width 512 --height 288 \
  --out outputs/WASB_BallTracker.mlpackage

# (Opcional p/ ultra economia térmica no SE 2: --width 384 --height 224)

# 2) Exporta Detector de Quadra (640x360 FP16)
!python export_court_coreml.py \
  --weights weights/model_tennis_court_det.pt \
  --court-repo TennisCourtDetector \
  --out outputs/CourtKeypoints.mlpackage

# 3) Compacta os dois .mlpackage para baixar pro seu Windows
!cd outputs && zip -r CoreML_Models.zip WASB_BallTracker.mlpackage CourtKeypoints.mlpackage
```

Depois de baixar `CoreML_Models.zip` no Windows, extraia os dois `.mlpackage` dentro de:
- `TopTraining_iOS/ios_app/Models/WASB_BallTracker.mlpackage`
- `TopTraining_iOS/ios_app/Models/CourtKeypoints.mlpackage`

---

## 4. Como Validar se os Modelos Ficaram Bons (Critérios Objetivos)

A validação acontece em **3 níveis** (todos gerados automaticamente pelo `validate_models.py`):

### Nível 1 — Validação Visual da Quadra (`outputs/court_validation.jpg`)
Abra a imagem gerada e confira:
- Os **14 pontos coloridos** caíram exatamente sobre os cruzamentos das linhas brancas?
- O **polígono verde da meia-quadra** (calculado via homografia $H$ a partir dos pontos `5, 7, 11, 10` ou `4, 6, 9, 8`) está perfeitamente alinhado com a linha de base e a linha da rede?
- **Métrica numérica alvo:** Erro médio de reprojeção da homografia **`< 4,0 px`** em `1080p` (e pelo menos `>= 4` keypoints detectados com confiança `> 0,4`).
- *Se falhar na sua quadra específica (ex.: piso de saibro ou câmera muito baixa):* significa que você usará o botão **`Ajustar Quadra`** manual no iPhone inicialmente e fará *fine-tuning* com 50 fotos da sua quadra depois.

### Nível 2 — Validação do WASB vs. Nosso YOLOv8 (`outputs/wasb_validation.mp4`)
Compare a taxa de detecção bruta impressa no terminal com o nosso benchmark anterior (`yolov8_best_2.pt`):

| Vídeo | Baseline Atual (`yolov8_best_2.pt` bruto) | Meta Mínima p/ Aprovar o WASB |
| :--- | :---: | :---: |
| **`treino_3.mp4`** | `82,7%` (177/214 frames) | **`>= 90%`** (detectando inclusive a bola no fundo da quadra!) |
| **`quadra_2.MOV`** | `41,9%` (166/396 frames) | **`>= 65%`** (menos buracos quando a bola se afasta) |

Além da porcentagem, assista ao `outputs/wasb_validation.mp4` e verifique:
1. A bolinha verde segue a bola real sem pular para tênis/linhas/bolas paradas no chão?
2. Nos momentos de golpe forte (*motion blur*), o WASB continua marcando o centro do rastro?

### Nível 3 — Validação da Conversão CoreML FP16 (Sanidade Numérica)
Antes de mandar para o iPhone, confirme no terminal do Colab:
- **Tamanho em disco:** `WASB_BallTracker.mlpackage` deve ficar entre **6 MB e 15 MB**; `CourtKeypoints.mlpackage` entre **8 MB e 20 MB** (leve o suficiente para os 3 GB de RAM do iPhone SE 2).
- **Diferença FP32 vs. FP16:** Ao rodar o mesmo trio de frames no PyTorch e no CoreML (no macOS/iPhone), a coordenada `(u, v)` do pico do heatmap deve diferir em **menos de `1,5 px`** — garantindo que a quantização FP16 não degradou a precisão.
