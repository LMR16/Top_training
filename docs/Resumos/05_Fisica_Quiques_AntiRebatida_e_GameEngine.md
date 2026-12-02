# 05 — Física de Quiques, Filtro Anti-Rebatida e `GameEngine`

---

## 1. O Problema Físico: Quique no Chão vs. Rebatida de Raquete
Em vídeos gravados atrás da linha de fundo, a coordenada vertical $Y$ da imagem cresce para baixo (topo = $0$, fundo = altura). Quando a bola desce em direção ao chão, $Y$ aumenta; quando sobe, $Y$ diminui.

O problema clássico da detecção ingênua de quiques (*"todo máximo local em $Y$ é um quique"*) é que **dois eventos totalmente diferentes** produzem um máximo local em $Y$:
1. **Quique real no solo:** A bola cai sob gravidade, toca o piso e sobe com perda de energia (coeficiente de restituição do tênis $e \approx 0{,}53\text{ a }0{,}75 < 1$). Além disso, quando a bola vem rápida na direção da câmera, o avanço em perspectiva ($+Y$) compensa parcialmente a subida física ($-Y$), fazendo com que o quique apareça como uma **freada brusca / leve inversão em $Y$**.
2. **Rebatida de raquete (*Racket Stroke*):** Quando o jogador na parte inferior da imagem rebate a bola de volta para o outro lado da rede, a bola atinge o ponto mais baixo visualmente na raquete e dispara para cima na tela com **forte injeção de energia cinética** e frequentemente com **inversão do sentido horizontal $\Delta x$**.

---

## 2. Como Funciona o Novo Algoritmo (`detect_bounces` + `GameEngine`)

### 2.1. Cinemática Anti-Rebatida (PC: `trackers/ball_tracker.py` | iOS: `BouncePhysicsEngine.swift`)
O algoritmo analisa uma janela deslizante de 9 frames $[i-4,\ i+4]$ e aplica **4 verificações sequenciais**:
1. **Descarte de saltos / cortes:** Se a distância entre frames adjacentes exceder `220 px` (ou `0,20` normalizado no iOS), o trecho é ignorado.
2. **Detecção dupla de quique:**
   - *Quique Clássico:* $y_i$ é máximo local na janela com $\Delta y_{\text{queda},3} \ge 6\text{ px}$ e $\Delta y_{\text{subida},3} \ge 5\text{ px}$.
   - *Quique em Perspectiva:* Bola rápida vindo para a câmera ($\Delta y_{\text{queda},3} \ge 28\text{ px}$) que freia abruptamente ao tocar o piso ($\Delta y_{\text{subida},3} \ge 0{,}5\text{ px}$ e derivada $\le 0$).
3. **Filtro Físico Anti-Rebatida (Restituição $e < 1$):**
   - **Regra de Super-Aceleração:** Se nos 4 frames seguintes a bola sobe muito mais rápido do que caiu ($\Delta y_{\text{subida},4} > 95\text{ px}$ **e** $\Delta y_{\text{subida},4} > 1{,}32 \cdot \max(\Delta y_{\text{queda},4},\ 8\text{ px})$), houve injeção de energia pela raquete $\Rightarrow$ **Descartado!**
   - **Regra de Inversão Horizontal:** Se o sentido horizontal inverte abruptamente ($\Delta x_{\text{antes}} \cdot \Delta x_{\text{depois}} < 0$) combinado com disparo para o fundo ($\Delta y_{\text{subida},3} \ge 45\text{ px}$) $\Rightarrow$ **Descartado!**
4. **Latência no iOS em Tempo Real:** Como o algoritmo precisa apenas de 4 frames posteriores para confirmar a física do impacto, a latência em 30 FPS no iPhone SE 2 é de apenas **~130 ms** (praticamente instantâneo ao olho humano) e o custo de CPU é **`< 0,3 ms`**!

### 2.2. Motor de Regras e Gamificação (`app/core/game_engine.py` | `GameEngine.swift`)
1. **Divisão da Meia-Quadra ITF ($8{,}23\text{ m} \times 11{,}885\text{ m}$):**
   - **Básico (2 zonas):** Esquerda e Direita ($4{,}115\text{ m}$ cada).
   - **Médio (3 zonas):** Coluna Esquerda, Central e Direita ($2{,}743\text{ m}$ cada).
   - **Avançado (6 zonas — Grade $3 \times 2$):** Separa profundidade pela linha de saque ($S = 5{,}485\text{ m}$): 3 zonas **Fundas** + 3 zonas **Curtas (Saque)**.
2. **Filtro de 1º Quique (*Cooldown*):** Após um quique válido na quadra, bloqueia novos registros por **`0,95 s`** (vídeo / iOS) para que o 2º e 3º quiques da mesma bola não pontuem duplicadamente.
3. **Pontuação e Mapa de Calor:**
   - Quique na **Zona-Foco:** **`+10 pontos`** (Acerto, verde).
   - Quique em outra zona **dentro da área calibrada:** **`-5 pontos`** (Erro, mínimo `0`, vermelho).
   - Quique **fora da área calibrada:** **Ignorado**.
   - Gera `zoneStats` por zona (`✓ Acertos | ✗ Erros`), precisão percentual e destaque das zonas de maior concentração de acertos e erros.

---

## 3. Comparação Real no Vídeo `treino_3.mp4` (Antes vs. Depois)

| Métrica no `treino_3.mp4` (Nível Médio, Alvo = Coluna Direita) | Algoritmo Antigo (Máximo Local Simples) | Algoritmo Novo (Anti-Rebatida + Polígono Estrito) |
| :--- | :---: | :---: |
| **Rebatidas de raquete contadas como quique** | **3 falsos positivos** (frames `10`, `94`, `181`) | **0** (todas descartadas pela lei de restituição) |
| **Quiques do outro lado da rede contabilizados** | **1 falso positivo** (frame `46`, forçado p/ dentro da quadra) | **0** (bloqueado pelo `pointPolygonTest`) |
| **Quiques reais no piso da meia-quadra detectados** | Perdia os quiques em perspectiva (frames `81` e `173`) | **2/2 cravados** (Frame `81` aos `2,70s` Esq. e Frame `173` aos `5,77s` Dir.) |
| **Precisão da Avaliação Final** | Incorreta (`25%` — 1 acerto / 3 erros falsos) | **100% fiel ao lance real** (`50%` — 1 acerto / 1 erro real, `10 pts`) |
