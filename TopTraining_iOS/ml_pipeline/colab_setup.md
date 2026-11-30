# Guia Rápido (Google Colab) — Obter e Exportar WASB + Detector de Quadra para CoreML

Como os pesos pré-treinados do **WASB (Tênis)** e do **TennisCourtDetector (14 Keypoints)** são open source em PyTorch, você consegue gerar os dois arquivos `.mlpackage` em **menos de 10 minutos no Google Colab**:

## 1. Preparar Ambiente no Colab
```bash
!pip install coremltools>=7.2 torch torchvision opencv-python
```

## 2. Exportar o WASB (Rastreamento de Bola em 3 Frames)
```bash
!git clone https://github.com/nttcom/WASB-SBDT.git
# Baixe o checkpoint pré-treinado de tênis (wasb_tennis_best.pth.tar) seguindo o README do WASB-SBDT
# e coloque em ml_pipeline/weights/wasb_tennis_best.pth.tar

!python export_wasb_coreml.py \
  --weights weights/wasb_tennis_best.pth.tar \
  --wasb-repo WASB-SBDT \
  --out WASB_BallTracker.mlpackage
```

> **Fine-tuning na sua quadra (Opcional):** Para melhorar ainda mais a precisão nas suas quadras de treino, use o `yolov8_best_2.pt` do projeto anterior para gerar um CSV inicial `(frame, visibility, x, y)` dos seus vídeos, revise os frames com erro e rode o script de treino do `WASB-SBDT` por 15–20 épocas na GPU T4 do Colab.

## 3. Exportar o Detector Automático de Quadra (14 Keypoints)
```bash
!git clone https://github.com/yastrebksv/TennisCourtDetector.git
# Baixe o peso pré-treinado model_tennis_court_det.pt do repositório TennisCourtDetector

!python export_court_coreml.py \
  --weights weights/model_tennis_court_det.pt \
  --court-repo TennisCourtDetector \
  --out CourtKeypoints.mlpackage
```

## 4. Colocar no Projeto iOS
Baixe os dois diretórios `.mlpackage` gerados no Colab e coloque em:
- `TopTraining_iOS/ios_app/Models/WASB_BallTracker.mlpackage`
- `TopTraining_iOS/ios_app/Models/CourtKeypoints.mlpackage`

Ao fazer `git push`, o GitHub Actions empacota ambos dentro do `TopTraining-unsigned.ipa` automaticamente!
