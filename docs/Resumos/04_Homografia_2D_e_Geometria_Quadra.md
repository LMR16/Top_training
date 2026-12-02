# 04 — Homografia 2D e Geometria Projetiva da Quadra

---

## 1. O que é Homografia 2D? (Conceito Técnico)
Uma câmera atrás da linha de fundo vê a quadra de tênis em **perspectiva** (um trapézio onde as linhas paralelas convergem ao fundo e 10 pixels perto da rede equivalem a muito mais metros do que 10 pixels perto da câmera).

A **Homografia Planar ($H_{3\times 3}$)** é uma transformação projetiva linear em coordenadas homogêneas que mapeia biunivocamente qualquer ponto $(u, v)$ em **pixels da imagem** para sua coordenada real $(x_m, y_m)$ em **metros no plano do chão da quadra ($z = 0$)**:
$$\begin{bmatrix} s \cdot x_m \\ s \cdot y_m \\ s \end{bmatrix} = \begin{bmatrix} h_{11} & h_{12} & h_{13} \\ h_{21} & h_{22} & h_{23} \\ h_{31} & h_{32} & 1 \end{bmatrix} \begin{bmatrix} u \\ v \\ 1 \end{bmatrix}, \qquad x_m = \frac{s \cdot x_m}{s}, \quad y_m = \frac{s \cdot y_m}{s}$$

Como a matriz $H$ possui 8 graus de liberdade independentes, bastam **4 pares de pontos correspondentes não-colineares** (os 4 cantos da meia-quadra de simples da ITF) para resolver o sistema linear $8 \times 8$ (**DLT — Direct Linear Transform**).

### Sistema de Coordenadas Adotado no Top Training (Padrão ITF)
- **Origem $(0{,}00\text{ m},\ 0{,}00\text{ m})$:** Canto 1 — Fundo Esquerdo (linha de base de simples).
- **Largura ($W$, eixo $X$):** `8,23 m` (largura oficial de simples).
- **Profundidade ($L$, eixo $Y$):** `11,885 m` (da linha de base até a rede).
- **Linha de Saque ($S$):** a `6,40 m` da rede $\Rightarrow y = 11{,}885 - 6{,}40 = 5{,}485\text{ m}$ a partir da linha de base.

---

## 2. Como está sendo usado no Projeto

### 2.1. No Aplicativo de PC (`app/core/homography.py`)
- Calcula $H$ e sua inversa $H^{-1}$ via `cv2.findHomography(src_pts, dst_pts)`.
- Calcula o **erro médio de reprojeção** em pixels (validação `UC09` / `RNF04`), permitindo ao usuário clicar em qualquer ponto da imagem na tela de calibração e conferir em tempo real a posição convertida em metros (`POST /api/validate_point`).
- **Persistência por Fonte (`by_source`):** Em [`app/data/homografia.json`](../../app/data/homografia.json), cada vídeo ou câmera guarda sua própria calibração de 4 pontos; ao trocar de vídeo, a matriz $H$ correspondente é restaurada automaticamente.
- **Validação Estrita de Limites:** Antes de aceitar um quique, executa `cv2.pointPolygonTest(poly_px, (u, v), True)` com tolerância de linha de `5 px` na imagem e `8 cm` em metros — descartando rigorosamente qualquer impacto fora da área calibrada.

### 2.2. No Aplicativo Nativo iOS (`TopTraining_iOS/` — `HomographyEngine.swift`)
- Para **não precisar embutir a biblioteca pesada OpenCV C++ (~40 MB)** no aplicativo iOS, implementamos a Homografia **100% em Swift nativo** usando vetores/matrizes SIMD acelerados por hardware (`simd_double3x3`):
  - **Solver DLT $8 \times 8$ próprio** (eliminação gaussiana com pivoteamento parcial) operando em coordenadas normalizadas $(0..1)$, independente da resolução da câmera ou do vídeo da galeria!
  - **Teste de Inclusão em Polígono (*Ray-Casting* + distância ponto-segmento):** Bloqueia com precisão subcentimétrica qualquer quique fora da meia-quadra, executando em **`< 0,1 ms`** na CPU do iPhone SE 2.

---

## 3. Evolução em Relação à Versão Antiga

| Aspecto | Versão Antiga (`homography.py` v1 / `game_engine.py` v1) | Versão Atual (PC + iOS) |
| :--- | :--- | :--- |
| **Quiques fora da área calibrada** | No modo vídeo, fazia *clamp* forçando bolas do outro lado da rede para dentro da meia-quadra (gerando falsos erros no mapa!) | **Bloqueio estrito duplo** (`pointPolygonTest` em pixels + limites métricos ITF): bolas fora dos 4 cantos são 100% ignoradas |
| **Troca de vídeo / câmera** | Uma única calibração global sobrescrevia a anterior ao trocar de vídeo | Calibração salva **por fonte (`by_source`)** no PC e **automática via 14 Keypoints + Giroscópio** no iOS |
| **Dependência de Biblioteca** | Dependia de OpenCV para tudo | OpenCV no PC; **Swift puro (`simd`) no iOS** (zero bloat binário) |
