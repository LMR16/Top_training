# 07 — Ecossistema Python: OpenCV, PyTorch, NumPy, Pandas e Google Colab

---

## 1. Papel Exato de Cada Tecnologia do Ecossistema Python no Projeto

| Biblioteca / Plataforma | Conceito | Onde e Como é Usada no Top Training |
| :--- | :--- | :--- |
| **PyTorch** (`torch`, `torchvision`) | Framework de Deep Learning para criação, treinamento, inferência e exportação (`torch.jit.trace`) de redes neurais em CPU/GPU CUDA. | Base de **todos** os modelos do projeto: executa o **YOLOv8** (`ultralytics`), o **WASB HRNet** ([`wasb_tracker.py`](../../trackers/wasb_tracker.py)) e o **TennisCourtDetector** ([`court_detector.py`](../../app/core/court_detector.py)) no App PC, e realiza o *trace* para exportação CoreML no Colab. |
| **OpenCV** (`cv2`) | Biblioteca líder em Visão Computacional e processamento de vídeo/imagem de alto desempenho (núcleo em C++). | • Decodificação de vídeos `.mp4`/`.MOV` (`cv2.VideoCapture`) e codificação MJPEG (`cv2.imencode`).<br>• Filtro de movimento real (`cv2.absdiff`) no modo YOLOv8.<br>• Refinamento de linhas da quadra (`cv2.HoughCircles`, `cv2.HoughLinesP`).<br>• Homografia 2D (`cv2.findHomography`, `cv2.perspectiveTransform`, `cv2.pointPolygonTest`).<br>• Desenho do **rastro cônico curto semitransparente** (`cv2.addWeighted` verde WASB / azul YOLOv8) e anéis de impacto com efeito *ripple*. |
| **NumPy** (`numpy`) | Computação numérica vetorizada e álgebra linear matricial de alta velocidade. | Manipulação dos arrays de imagem (`H × W × 3`), normalização ImageNet (`(img - mean) / std`), concatenação dos 3 frames em 9 canais (`np.concatenate`), cálculo de distâncias euclidianas (`np.hypot`, `np.linalg.norm`) e erro médio de reprojeção da homografia. |
| **Pandas** (`pandas`) | Manipulação de séries temporais e tabelas numéricas. | Em [`trackers/ball_tracker.py`](../../trackers/ball_tracker.py): converte as posições detectadas da bola em um `DataFrame` (`x1, y1, x2, y2`) e aplica **`df.interpolate(method='linear', limit=12, limit_area='inside')`**, preenchendo automaticamente curtas oclusões (até `0,4 s` a 30 FPS) quando a bola passa atrás do jogador ou da rede. |
| **Google Colab (GPU NVIDIA T4)** | Ambiente Jupyter na nuvem com GPU NVIDIA Tesla T4 gratuita (16 GB VRAM). | Usado em **3 momentos estratégicos**: (1) Treinamento do `yolov8_best_2.pt` (que levaria dezenas de horas em CPU local); (2) Validação rápida do **WASB + TennisCourtDetector** nos vídeos de teste ([`validate_models.py`](../../TopTraining_iOS/ml_pipeline/validate_models.py)); (3) Conversão dos pesos PyTorch para **CoreML FP16 (`.mlpackage`)** com `coremltools`. |

---

## 2. Análise Crítica de Desempenho: CPU Local vs. GPU vs. Aceleração Local vs. Serverless

Um ponto importante identificado nos testes práticos no App PC é que, na **primeira vez** que um vídeo novo é analisado na CPU do computador (sem GPU NVIDIA dedicada), o PyTorch em `FP32` (`batch=1`) leva alguns minutos para processar 300 frames no WASB (enquanto nas vezes seguintes abre em `< 0,2 s` graças ao cache `.pkl` em `stubs/`).

| Alternativa de Execução | Velocidade (Vídeo 10s / 300 frames) | Custo / Complexidade | Viabilidade para Usuário Final |
| :--- | :---: | :---: | :--- |
| **PyTorch CPU (`FP32`, atual no PC)** | `~120 a 180 s` (WASB) / `~45 s` (YOLO) | Grátis / Offline | Bom para prototipagem e replay com cache `.pkl`; lento em vídeos novos. |
| **ONNX Runtime (`DirectML` GPU integrada / `OpenVINO`) + Batch 8** | **`~20 a 40 s`** (`3× a 6×` mais rápido) | Grátis / 100% Offline | **Melhor opção local para PC comum** sem placa NVIDIA (usa a GPU integrada do Windows). |
| **GPU Dedicada NVIDIA (CUDA FP16)** | **`2 a 4 s`** | Exige placa GTX/RTX | Excelente em PCs gamer / workstations. |
| **Google Colab Híbrido (Túnel)** | `~3 a 5 s` | Grátis, mas **temporário** | Serve apenas para apresentações acadêmicas; **inviável em produção** (desconecta por inatividade e viola termos como servidor contínuo). |
| **GPU Serverless (Modal / RunPod)** | **`3 a 6 s`** | ~R\$ 0,01 por vídeo (US\$ 0 ocioso) | Solução profissional na nuvem, 100% invisível ao usuário. |
| **Apple Neural Engine (iPhone SE 2 — CoreML FP16)** | **`~6 a 10 s` (Galeria) / 30 FPS Ao Vivo** | **Zero custo recorrente / Offline** | **Solução ideal para uso real na quadra!** |
