# Sequência de Ações — Estruturando o Top Training iOS para o iPhone SE (2ª Geração)

> **Hardware Alvo:** iPhone SE 2 (Chip **A13 Bionic**, Neural Engine 8-core / 5 TOPS, **3 GB RAM**, tela **4,7"**, câmera única grande-angular `28mm`).
> **Escopo Definido:** 100% local no iPhone (sem database externo e sem módulo de áudio Bluetooth/AirPods nesta versão), com foco em estabilidade térmica, baixa memória RAM e alta precisão de rastreamento.

---

## Sequência Prática de Ações (Ordem Exata de Execução)

### Ação 1 — Preparar e Validar os Modelos no Google Colab (Antes do iPhone)
**Objetivo:** Garantir que os dois modelos `.mlpackage` estejam quantizados em **FP16** e caibam com folga nos **3 GB de RAM** do iPhone SE 2.
1. Abrir um notebook com GPU T4 no Google Colab seguindo [`ml_pipeline/colab_setup.md`](ml_pipeline/colab_setup.md).
2. Baixar os pesos pré-treinados do **WASB (Tênis)** e do **TennisCourtDetector (14 Keypoints)**.
3. **Ajuste específico para o iPhone SE 2:**
   - Testar primeiro o **WASB em `512×288` (FP16)** usando `export_wasb_coreml.py`.
   - Se quiser ainda mais folga de bateria/calor no A13, exportar uma variante leve em **`384×224` (FP16)** (reduz em ~44% as operações por frame no Neural Engine!).
4. Exportar o detector de quadra (`export_court_coreml.py` $\to$ `CourtKeypoints.mlpackage` em FP16).
5. **Critério de conclusão:** Ter os dois pacotes (`WASB_BallTracker.mlpackage` < 15 MB e `CourtKeypoints.mlpackage` < 20 MB) salvos dentro de `TopTraining_iOS/ios_app/Models/`.

---

### Ação 2 — Subir `TopTraining_iOS/` no GitHub e Gerar o 1º `.ipa` (Sem Mac!)
**Objetivo:** Validar a compilação nativa no `macos-14` gratuito do GitHub Actions.
1. Criar um repositório novo no GitHub (ex.: `top-training-ios`) contendo **apenas** o conteúdo da pasta `TopTraining_iOS/`.
2. Fazer `git push` para a branch `main`.
3. Abrir a aba **Actions** no GitHub e acompanhar o workflow **`Build TopTraining iOS (.ipa)`** ([`.github/workflows/build_ios.yml`](.github/workflows/build_ios.yml)).
4. Baixar o artefato **`TopTraining-unsigned.ipa`** gerado ao final da execução.
5. **Critério de conclusão:** Build verde no GitHub Actions gerando o `.ipa` arm64 sem erros de compilação Swift.

---

### Ação 3 — Instalar e Testar no iPhone SE 2 via Cabo USB (Sideloadly)
**Objetivo:** Colocar o app rodando fisicamente no seu iPhone SE 2 saindo do Windows.
1. Instalar o **Sideloadly** no Windows (e garantir que o iTunes / Apple Devices esteja instalado para os drivers USB).
2. Conectar o **iPhone SE 2** via cabo Lightning no PC, arrastar o `TopTraining-unsigned.ipa` para o Sideloadly, informar seu Apple ID gratuito e clicar em **Start**.
3. No iPhone SE 2: **Ajustes $\to$ Geral $\to$ Gestão de VPN e Dispositivo $\to$ Confiar** no seu perfil de desenvolvedor.
4. **Critério de conclusão:** App **Top Training** abrindo nativamente no iPhone SE 2 com a interface *Stealth Dark Minimal*.

---

### Ação 4 — Teste Controlado em Casa (Modo "Vídeo da Galeria")
**Objetivo:** Validar precisão de quadra, bola e quiques **antes de ir para a quadra**, sem depender de tripé ou sol.
1. Copiar `treino_3.mp4` e `quadra_2.MOV` do PC para a **Galeria (Fotos)** do iPhone SE 2.
2. No app: selecionar perfil $\to$ escolher **Vídeo da Galeria** $\to$ selecionar nível `Médio` e zona-foco $\to$ escolher `treino_3.mp4` $\to$ **Iniciar**.
3. Verificar:
   - Se o `CourtKeypoints.mlpackage` alinha os 4 cantos automaticamente (e testar o botão **`Ajustar Quadra`** para arraste manual);
   - Se o `WASB_BallTracker.mlpackage` rastreia a bola suavemente no Neural Engine;
   - Se o placar e o Mapa de Calor 2D contabilizam apenas os quiques reais dentro da quadra (descartando as rebatidas).
4. **Critério de conclusão:** Resultados no iPhone SE 2 batendo com o benchmark validado no PC (`2 quiques reais` no `treino_3.mp4`).

---

### Ação 5 — Calibração de Campo e Teste Térmico no iPhone SE 2 (Quadra Real)
**Objetivo:** Validar os dois limites específicos do **iPhone SE 2** na quadra real: **enquadramento (lente 28mm)** e **temperatura (3 GB RAM / corpo compacto)**.
1. **Posicionamento do Tripé (Regra para a lente única `28mm` do SE 2):**
   - Como o SE 2 não tem lente Ultra-Wide (`0.5x`), posicionar o tripé/suporte no **alambrado do fundo a ~2,0 m de altura** centralizado atrás da linha de base para enquadrar toda a largura de simples (`8,23 m`) sem cortar as laterais.
2. **Teste de Estresse Térmico (15–20 minutos em quadra):**
   - Rodar uma sessão contínua em **Modo Câmera Ao Vivo** (`60 FPS` captura / `30 FPS` inferência WASB).
   - Observar o indicador do **`ThermalManager`** no painel direito:
     - Se passar para **`Modo Eco Térmico`** rápido demais no sol, reduzir a entrada do WASB para `384×224` e reduzir o brilho da tela do SE 2.
   - Testar balançar levemente o tripé para confirmar que o **`MotionGuard`** dispara a recalibração automática da quadra.
3. **Critério de conclusão:** Sessão de 20 minutos estável sem fechar por falta de memória (`OOM`), placar salvo localmente em `top_training_local.json` e exibido no **Resumo & Ranking Local**.

---

### Ação 6 — Próximos Passos (Somente após Ação 5 validada)
- **Fine-tuning do WASB** com clipes gravados pelo próprio **iPhone SE 2** na sua quadra (adaptando o modelo à sua iluminação e piso).
- **Conexão futura com Database / Servidor:** Criar a implementação remota do protocolo `SessionRepository` (já pronto em [`LocalSessionStore.swift`](ios_app/Sources/Domain/LocalSessionStore.swift)) sem precisar alterar nenhuma tela do app.
