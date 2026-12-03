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

## 2. Próxima Etapa — App PC (`app_pc/`)

- [ ] **Visual Hawk-Eye Minimal Pro no PC (`app_pc/app_main.py` & `app_pc/static/app.js`):**
  - Substituir círculo/rastro atual pelo micro-anel fino (`~3 px`), rastro ultrafino (7 frames) e elipse achatada de impacto no piso com desvanecimento após ~2s (mantendo todos os quiques no Mapa 2D).
- [ ] **Filtro "Só onde existe a bola" no Player PC + Exportação de Clipes:**
  - Calcular automaticamente os intervalos ativos (`active_segments`) a partir das detecções do WASB/YOLO.
  - Botão toggle **"Só com bola"** no player web (pulando tempos mortos automaticamente).
  - Endpoint `POST /api/export_highlights` para gerar e baixar um `.mp4` enxuto contendo apenas os lances reais do treino.
- [ ] **Calibração com Zoom/Lupa no Canvas PC:**
  - Lupa de precisão ao arrastar os 4 cantos no canvas web + botão rápido `Recalibrar IA`.

---

## 3. Ideias Futuras (V3)

- [ ] **Fine-tuning do WASB** com clipes gravados pelo próprio iPhone SE 2 na quadra de treino.
- [ ] **Sincronização opcional em nuvem / banco de dados** implementando o protocolo `SessionRepository` (já desacoplado no iOS) para unificar histórico entre PC e iPhone.
- [ ] **Estatísticas avançadas por sessão:** evolução de precisão ao longo das semanas, velocidade estimada da bola pós-quique e exportação de relatório PDF do treino.
