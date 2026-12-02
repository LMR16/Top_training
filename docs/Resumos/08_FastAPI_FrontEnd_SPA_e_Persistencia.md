# 08 — FastAPI, Interface Web SPA (*Stealth Dark Minimal*) e Persistência

---

## 1. Servidor Web Back-End no PC: FastAPI + Uvicorn + Pydantic
O aplicativo de PC ([`app/app_main.py`](../../app/app_main.py)) adota uma arquitetura cliente-servidor local rodando em `http://127.0.0.1:8000`, iniciada por duplo clique no executável nativo Windows **[`TopTraining.exe`](../../TopTraining.exe)** (compilado em C# `/target:winexe` para abrir sem janela preta de terminal).

- **FastAPI + Uvicorn:** Framework web assíncrono em Python de altíssimo desempenho, com validação estrita de payloads via **Pydantic** (`CalibrateRequest`, `StartTrainingRequest`, `AutoCalibrateRequest`).
- **Principais Endpoints REST & Streaming:**
  - `GET /api/init` — Lista vídeos, câmeras, perfis, calibração atual, zonas e modelos disponíveis (`wasb`, `yolo`, `court_auto`).
  - `POST /api/videos/upload` — Importa vídeos de qualquer pasta do PC via *streaming* (`request.stream()`) direto para `src/input_videos/` sem depender de bibliotecas extras.
  - `POST /api/calibrate` e `POST /api/calibrate/auto` — Calibração manual de 4 pontos ou **Auto-Calibração IA (14 Keypoints)** salva por fonte.
  - `POST /api/training/start` — Dispara a thread de análise completa em lote (com **WASB** ou **YOLOv8**), gera o cache `.pkl` em `stubs/` e inicia o loop de reprodução interativa.
  - `GET /api/training/video_feed` — Stream contínuo **MJPEG** (`StreamingResponse` com `multipart/x-mixed-replace`) em `960×540` com polígono da quadra, rastro translúcido curto (Verde WASB / Azul YOLOv8) e anéis de impacto com efeito *ripple*.
  - `POST /api/training/video_control` — Controles de `toggle_pause`, `restart` e `seek` (salto instantâneo para o frame exato de qualquer quique).
  - `POST /api/shutdown` — Encerra o servidor Python com segurança ao clicar no botão **Sair**.
- **Middleware Anti-Cache:** Garante que atualizações em HTML/CSS/JS sejam sempre carregadas imediatamente pelo navegador (`Cache-Control: no-store`).

---

## 2. Interface Front-End SPA (*Stealth Dark Minimal*)
Construída em **HTML5 + CSS3 + JavaScript Puro (Vanilla JS)** sem frameworks pesados ([`app/static/index.html`](../../app/static/index.html), [`style.css`](../../app/static/style.css), [`app.js`](../../app/static/app.js)):

- **Evolução de UX (Antiga vs. Atual):**
  - *Antes:* Barra superior poluída com 5 abas fixas, textos longos de regras e tela de treino com 3 colunas apertadas.
  - *Agora (*Stealth Dark Minimal*):* Paleta preto fosco (`#09090B`) + grafite translúcido (`blur`) + verde esmeralda (`#10B981`), tela cheia sem scroll global (`100vh`), **foco único por tela** com controles flutuantes discretos nos cantos (`← Voltar`, perfil ativo, `Sair`) e camada pronta para imagem de fundo temática (`bg_tennis.jpg`).
- **Fluxo de Telas (Replicado também em SwiftUI no iPhone SE 2):**
  1. **Box Central de Perfil** $\to$ **Hub do Jogador** (`Iniciar Treino`, `Calibrar Quadra`, `Ranking`).
  2. **Preparação do Treino:** Fonte (`Vídeo` + botão `Procurar...`), chave de modelo (**● WASB Verde** vs. **● YOLOv8 Azul**), Nível (`Básico / Médio / Avançado`) e **Canvas 2D da Quadra** para clicar na Zona-Foco.
  3. **Calibração:** Canvas interativo de 4 pontos arrastáveis + seletor de vídeo na mesma tela + botão **`Auto-Calibrar Quadra (IA 14 Pontos)`** + validação métrica em tempo real (`UC09`).
  4. **Treino & Vídeo (2 Colunas Limpas — 78% / 22%):** Vídeo grande à esquerda com barra *seek* e pílulas de salto rápido para cada quique (`#1 (2.7s) ✗`); à direita, Placar compacto + **Mini-Quadra 2D com Mapa de Calor (`✓ Acertos | ✗ Erros`)**.
  5. **Popup Automático `"Vídeo Analisado"`** + **Tela de Resumo & Ranking por Nível**.

---

## 3. Persistência Local (JSON + Pickle) vs. Banco de Dados Futuro
Para manter a fase atual **100% local, simples e zero-configuração** (tanto no PC quanto no iPhone SE 2):

| Ambiente | Onde os dados ficam salvos | O que é armazenado | Preparação para Banco de Dados (V2) |
| :--- | :--- | :--- | :--- |
| **App PC** | [`app/data/profiles.json`](../../app/data/profiles.json)<br>[`app/data/homografia.json`](../../app/data/homografia.json)<br>`stubs/*.pkl` | Perfis, histórico de sessões, ranking por nível, matrizes de calibração por fonte (`by_source`) e cache binário de detecções por vídeo/modelo. | Toda leitura/escrita está isolada na classe [`StorageManager`](../../app/core/storage.py). |
| **App iOS (`TopTraining_iOS/`)** | `Documents/top_training_local.json` (armazenamento interno do iPhone) | Perfis locais, sessões, eventos de quique e ranking local no próprio iPhone (100% offline na quadra). | Abstraído atrás do protocolo Swift **`SessionRepository`** ([`LocalSessionStore.swift`](../../TopTraining_iOS/ios_app/Sources/Domain/LocalSessionStore.swift)): basta criar uma nova implementação remota/SQLite no futuro sem alterar nenhuma tela SwiftUI! |
