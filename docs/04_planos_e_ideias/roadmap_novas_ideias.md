# Roadmap & Novas Ideias — Top Training (iOS + PC)

Documento vivo concentrando as ideias consolidadas de produto e engenharia para o **App iOS** e o **App PC**, pensando no cenário real de quadra (jogador treinando com robô lançador de bolas + celular no tripé).

---

## 1. Concluído no App iOS (`app_ios/`)

- [x] **Gravador Híbrido Inteligente (5 / 10 / 15 min):** substitui o antigo "tempo real" na câmera por gravação HEVC 1080p @ 30 FPS (`AVAssetWriter`) + pré-análise WASB em fila paralela com fallback térmico automático.
- [x] **Configurações Persistentes (`⚙`):** atraso inicial configurável (`0s, 5s, 10s, 15s, 30s, 1 min, 2 min`), bipes sonoros no alto-falante (3-2-1 e início/fim), modo tela escurecida no sol e escolha de 30/60 FPS.
- [x] **Filtro "Só onde existe a bola" + Exportação Compacta:** pula tempos mortos automaticamente no Player (`Só bola`) e exporta `.mp4` apenas com os lances via `AVMutableComposition`, com opção de salvar na Galeria e apagar o vídeo bruto.
- [x] **Visual Hawk-Eye Minimal Pro:** micro-anel fino (~3 pt) amarelo-lima/branco, rastro ultrafino (7 frames) e marca de quique em elipse achatada no piso com pulso suave que desvanece após ~2s no vídeo.
- [x] **Calibração de Precisão:** botão **`Recalibrar IA`** sob demanda + **Lupa Flutuante 3× com mira `+`** acima do dedo + **Zoom por pinça (até 4×)**.

---

## 2. Concluído no App PC (`app_pc/`)

- [x] **Visual Hawk-Eye Minimal Pro no PC (`app_pc/app_main.py`):**
  - Substituído círculo/rastro antigo pelo micro-anel fino (`4 px`, amarelo-lima WASB / ciano YOLOv8), rastro ultrafino (7 frames) e elipse achatada de impacto no piso com desvanecimento suave após ~2.2s (mantendo todos os quiques no Mapa 2D).
- [x] **Filtro "Só onde existe a bola" no Player PC + Exportação de Clipes (`app_pc/app_main.py` & `app_pc/static/`):**
  - Cálculo automático dos intervalos ativos (`_compute_active_segments`) a partir das detecções brutas + quiques.
  - Botão toggle **"Só bola"** no player web com marcadores visuais na seekbar (pulando tempos mortos automaticamente).
  - Endpoint `POST /api/training/export_highlights` + botão **"Exportar Lances"** para baixar um `.mp4` enxuto contendo apenas os trechos onde a bola aparece.
- [x] **Calibração com Lupa 3× + `Recalibrar IA` no Canvas PC (`app_pc/static/app.js`):**
  - Lupa circular 3× com mira `+` e alças vazadas de precisão ao arrastar qualquer um dos 4 cantos + botão rápido `Recalibrar IA` no topo do canvas.

---

## 3. Ideias Futuras (V3)

- [ ] **Fine-tuning do WASB** com clipes gravados pelo próprio iPhone SE 2 na quadra de treino.
- [ ] **Sincronização opcional em nuvem / banco de dados** implementando o protocolo `SessionRepository` (já desacoplado no iOS) para unificar histórico entre PC e iPhone.
- [ ] **Estatísticas avançadas por sessão:** evolução de precisão ao longo das semanas, velocidade estimada da bola pós-quique e exportação de relatório PDF do treino.
