# Effector Mobile — guia do projeto

Guia completo para o Claude que vai desenvolver o app no MacBook. Junta tudo o que foi conversado e decidido com o
usuário antes de o repositório existir. **Leia inteiro antes de começar.** Quando uma decisão mudar, atualize este
arquivo (e diga ao usuário o que mudou).

Sumário:
1. Contexto e objetivo
2. Decisões já tomadas
3. Escopo da v1 (o que entra e o que fica de fora)
4. Interface (telas e comportamento)
5. Arquitetura técnica
6. O motor copiado do desktop (`core/`) e o que adaptar
7. Assets (texturas, fontes, ícone)
8. Roteiro por etapas
9. Riscos e cuidados
10. Ideias para depois da v1

---

## 1. Contexto e objetivo

O **Effector** é um editor de fotos em camadas para computador, feito em Rust com wgpu e egui. Ele tem efeitos
analógicos, digitais, de lente, de impressão, 100 presets de fábrica, máscaras, galeria e álbuns, com interface no
estilo do Lightroom Classic. Repositório: `https://github.com/davipmelo/effector` (versão 1.0.0 quando este projeto
começou).

O **Effector Mobile** é um app de iPhone **só para o próprio usuário**, para:

> editar fotos rápido e postar num story ou no feed do Instagram.

O objetivo principal é **exportar nos formatos das redes sociais** (recorte + canvas) com os looks do Effector.

**É outro aplicativo**, não uma versão do desktop. O usuário não quer que o desktop seja afetado:

- Repositório próprio (`davipmelo/effector-mobile`, público), versões e releases próprios.
- O motor foi **copiado** do desktop (ponto de partida). A partir daí, a cópia é independente: uma correção ou um
  efeito novo no desktop **não** chega aqui sozinho, e vice-versa. O usuário entende e aceitou essa troca.
- Não mexa no repositório do desktop.

Público: só o usuário. Não vai para a App Store. Sem contas, login, servidor, analytics ou anúncios.

## 2. Decisões já tomadas

| Assunto | Decisão |
|---|---|
| Plataforma | **App nativo para iPhone**. A versão web foi descartada porque o usuário tem Mac, e o nativo é melhor em memória, integração com o Fotos e gestos. |
| Aparelho | iPhone 15 Pro Max (A17 Pro, 8 GB), iOS 26. **Deployment target: iOS 26.** Só iPhone, sem iPad, em retrato. |
| Mac | MacBook Pro M1 Pro. Desenvolvimento todo no Mac, com o Claude Code lá. |
| Motor | O Rust do desktop (copiado em `core/`), rodando no Metal via wgpu. |
| Interface | **SwiftUI**, com visual e fluxo inspirados no **Lightroom Mobile**: foto no centro e abas de ferramentas embaixo. |
| Idioma | Interface **só em inglês**. Os nomes dos efeitos e presets no código do motor já são em inglês. |
| Nome e ícone | **"Effector"** na tela de início, **mesmo ícone do desktop** (`assets/icons/icon.png`). |
| Bundle ID | Sugestão: `com.davipmelo.effector-mobile`. Confirme com o usuário na etapa 0. |
| Formatos de entrada | **Só HEIC e JPEG** (o que o iPhone e o Fotos entregam). **Sem RAW** na v1. |
| Galeria | Histórico simples das fotos importadas/editadas, **só com referência** à foto do app Fotos. Se a foto original for apagada do Fotos, ela sai do Effector, e o usuário acha isso normal. |
| Presets | Os 100 de fábrica + **presets próprios** criados no celular. |
| Camadas | Pilha de camadas com opacidade, modo de mesclagem, mostrar/ocultar, reordenar, duplicar e apagar. **Sem máscaras.** |
| Recorte e canvas | Entram na v1, com várias proporções (Instagram em destaque). |
| Exportação | Tamanhos **1080**, **2048** e **Original** (o 4096 foi descartado pelo usuário). JPEG sRGB. Salvar no Fotos e compartilhar. |
| Desfazer/refazer | Sim, durante a edição. A edição fica salva ao sair, e o histórico de passos recomeça ao reabrir. |
| Antes/depois | Sim: segurar o dedo na foto mostra o original. |
| Texturas | **40 dentro do app**: 10 de Dust, Grunge, Paper e Plastic. A categoria **Glass foi retirada**. Escolha aleatória (o usuário pode trocar depois). Já estão em `assets/textures/`. |
| Conta Apple | Começa com a conta grátis ("Personal Team": o app expira a cada 7 dias). O usuário decide depois se paga os US$ 99/ano. |

## 3. Escopo da v1

### Entra

1. **Galeria (tela inicial):** grade com as miniaturas das fotos já editadas, da mais recente para a mais antiga, e
   um botão para importar uma foto do Fotos.
2. **Editor** de uma foto por vez: prévia rápida, zoom com pinça, antes/depois, desfazer/refazer.
3. **Presets:** os 100 de fábrica, nas 10 categorias do desktop, com miniatura feita a partir da foto atual.
   Salvar a pilha atual como preset próprio, renomear e apagar presets próprios.
4. **Efeitos:** os efeitos visíveis do desktop, nas 8 categorias (Adjust & Color, Print & Pixel, Film & Light,
   Lens Filters, Blur, Distort, Glitch & Retro, Overlays & Tracking). Cada efeito adicionado vira uma camada. Os
   "Looks" prontos de cada efeito também entram.
5. **Camadas:** lista, seleção, opacidade, modo de mesclagem (os 18 do desktop), mostrar/ocultar, reordenar,
   duplicar e apagar. Grupos: a v1 não cria grupos, mas precisa **mostrar e renderizar** corretamente pilhas que
   tenham grupos (o renderer já faz isso).
6. **Controles dos parâmetros** gerados a partir das definições do motor (ver 5.4).
7. **Recorte (Crop):** proporções e alças de arrastar.
8. **Canvas:** encaixa a foto numa proporção com fundo de cor, degradê ou foto desfocada, margem, deslocamento,
   cantos arredondados e sombra.
9. **Exportar:** tamanho (1080 / 2048 / Original), **Save to Photos** e **Share…** (menu do iOS, para mandar direto
   ao Instagram).

### Fica de fora da v1

- Máscaras (linear, radial, pincel, assunto, fundo) e tudo o que depende delas.
- Detecção de assunto por IA: o modelo ONNX e o `tract` do desktop **não** vêm. Os efeitos que usam o assunto
  (Background Blur, Lens Emulation, opção "depth aware") usam o modo 2D que já existe quando não há matte.
- RAW, LUTs `.cube`, presets do Lightroom (`.xmp`/`.lrtemplate`), importar ou exportar `.effectorpreset` entre os
  apps, imagem própria na Sobreposição de Imagem (só as 40 texturas do app), sincronizar ajustes entre fotos,
  álbuns, classificação, estrelas, bandeiras, rótulos, filtros de metadados, histograma, paleta de comandos,
  atalhos de teclado, iPad, paisagem, outros idiomas.
- Efeitos marcados `.hidden()` no motor (existem só para projetos antigos).

## 4. Interface

Visual escuro, inspirado no Lightroom Mobile: a foto é a protagonista e os controles ficam embaixo, ao alcance do
polegar. Use componentes nativos do SwiftUI sempre que possível (sheets, menus, `ColorPicker`, `PhotosPicker`,
`ShareLink`), haptics leves ao zerar um controle e ao encaixar o recorte, e respeite as áreas seguras, o Dynamic Type
e o "Reduce Motion".

### 4.1 Galeria (tela inicial)

- Título "Effector". Grade de miniaturas (3 colunas) das fotos editadas, ordenadas pela última edição.
- Botão **Import** (ou "+") abre o seletor de fotos do iOS. Uma foto escolhida abre direto no editor.
- Tocar numa miniatura abre a foto no editor com a edição salva.
- Toque longo → menu com **Remove from History** (não apaga a foto do Fotos).
- Estado vazio: texto curto convidando a importar a primeira foto.
- Se a foto de um item não existir mais no Fotos, o item sai do histórico em silêncio. Isso foi combinado com o
  usuário.

### 4.2 Editor

```
┌───────────────────────────────┐
│ ‹ Gallery    ↶  ↷        Export│  barra do topo
│                               │
│                               │
│            [ FOTO ]           │  pinça = zoom, arrastar = mover,
│                               │  toque duplo = encaixar,
│                               │  segurar = antes (original)
│                               │
├───────────────────────────────┤
│   painel da aba selecionada   │  sheet baixa (a foto continua visível)
├───────────────────────────────┤
│ Presets  Effects  Layers  Crop  Canvas │  barra de abas
└───────────────────────────────┘
```

- **Topo:** voltar para a Galeria (a edição é salva automaticamente), desfazer, refazer e Export.
- **Antes/depois:** segurar o dedo na foto mostra a original **com o recorte aplicado**, sem efeitos nem canvas.
  Soltar volta.
- **Abas embaixo:** Presets · Effects · Layers · Crop · Canvas. O painel de cada aba ocupa a parte de baixo e deixa
  a foto visível. Quando o conteúdo for grande (lista de parâmetros), permita expandir o painel.

### 4.3 Aba Presets

- Linha de chips com as categorias (as 10 de fábrica + **My Presets**).
- Faixa ou grade de miniaturas **da foto atual** com cada preset aplicado. Gere em baixa resolução (~160–200 px),
  em segundo plano, com cache. Na primeira abertura, mostre placeholders enquanto as miniaturas chegam.
- Tocar aplica o preset. Faça como o desktop: confira em `presets.rs`/`app.rs` se o preset substitui a pilha ou soma
  camadas, e mantenha o mesmo comportamento. A aplicação entra no desfazer.
- Botão **Save Preset** (salva a pilha atual com um nome). Em presets próprios, toque longo → Rename / Delete.
- Presets que usam algo fora da v1 (máscaras, LUT, preset do Lightroom): ignore essas partes, ou esconda o preset
  se ele ficar sem sentido. Nenhum preset de fábrica usa textura (conferido no desktop).

### 4.4 Aba Effects

- Lista das 8 categorias → lista dos efeitos da categoria, com nome e ícone (o motor já traz um nome de SF Symbol
  por categoria em `effects/mod.rs`).
- Tocar num efeito cria uma camada nova no topo e abre os controles dela.
- Opcional, se ficar bom: prévia ao pressionar e segurar um efeito, como a prévia ao passar o mouse no desktop.

### 4.5 Aba Layers

- Lista vertical (topo da pilha em cima, como no desktop): nome da camada, olho para mostrar/ocultar e indicador do
  modo de mesclagem.
- Arrastar para reordenar, deslizar para apagar e menu (…) com Duplicate / Delete / Rename.
- Ao selecionar uma camada: **Opacity** (slider), **Blend** (menu com os 18 modos) e botão **Edit** para os
  parâmetros.
- **Editor de parâmetros da camada:** no topo, os **Looks** do efeito (chips). Embaixo, os controles na ordem do
  motor, respeitando a visibilidade condicional (`Visible` / `when(...)`).

### 4.6 Controles por tipo de parâmetro (`ParamKind` em `core/src/model.rs`)

| Tipo | Controle no iPhone |
|---|---|
| `Slider` | Slider horizontal com nome e valor. **Toque duplo no nome zera** para o padrão. Respeite `step`, `unit` e `curve` (sliders não lineares). |
| `Toggle` | `Toggle` |
| `Choice` | `Menu`/`Picker` (com grupos, se houver) |
| `Segmented` | `Picker` segmentado (se não couber, vira `Menu`) |
| `Color` | `ColorPicker` do iOS |
| `Gradient` | Faixa do degradê com paradas arrastáveis + `ColorPicker` da parada selecionada (versão simples aceitável na v1) |
| `Palette` | Lista de cores (chips) com `ColorPicker`; paletas prontas do motor (`swatches.rs`) num menu |
| `Curves` | Editor de curva quadrado (canais RGB/R/G/B), pontos arrastáveis, toque duplo apaga ponto |
| `Wheel` / `WheelRow` | Roda de cor (matiz/saturação) + slider de luminância. Pode ser uma roda por vez num seletor |
| `Image` | Grade com as miniaturas das 40 texturas, agrupadas por categoria |
| `Seed` | Botão "Shuffle" + valor |
| `Text` | `TextField` |
| `Lut`, `LrPreset` | Fora da v1: esconda |

### 4.7 Aba Crop

- Retângulo de recorte sobre a foto, com alças nos cantos e lados, arrastar dentro para mover e grade dos terços
  durante o arraste.
- Chips de proporção. No topo, os atalhos **Story 9:16**, **Feed 4:5**, **Square 1:1** e **Landscape 1.91:1**.
  Depois: Free, Original, 3:4, 2:3, 3:2, 4:3, 5:4, 16:9 e Custom (o desktop tem a lista em
  `ui/canvas_view.rs::CROP_ASPECTS`, que não foi copiado porque é UI; inclua também 1.85:1, 2:1, 2.35:1 e 2.7:1).
- Botão para alternar retrato/paisagem da proporção e **Reset**.
- Modelo: `CropRect` (x, y, w, h normalizados 0..1). O recorte guardado é sempre em coordenadas da foto inteira.
- Rotação livre e espelhar **não** existem no motor. Ficam fora da v1.

### 4.8 Aba Canvas

- Liga/desliga. Proporções de `CANVAS_RATIOS` (`model.rs`): Social (4:5, 1:1, 9:16, 3:4, 1.91:1), Screen, Print e
  Custom.
- Fundo: **Color**, **Gradient** (duas cores) ou **Blur** (a própria foto desfocada).
- Sliders: Padding, Offset X/Y, Corner Radius, Shadow e Blur (do fundo). Cores com `ColorPicker`.
- Modelo: `CanvasSpec`. O render já existe em `canvas.rs`.

### 4.9 Exportar

Sheet com:

- **Size:** `1080` · `2048` · `Original`. **1080 e 2048 são a largura da imagem final** em pixels (a regra do
  Instagram é largura 1080: story 1080×1920, feed 1080×1350). Se a foto final for menor que o tamanho escolhido,
  **não amplie**: exporte no tamanho dela. `Original` = resolução total. Se ela passar do limite seguro de memória
  (ver 9), avise e ofereça 2048.
- Formato: **JPEG, sRGB, qualidade ~0.92**, orientação já aplicada (sem tag de rotação), metadados mínimos (data de
  captura pode ir; localização não).
- Botões: **Save to Photos** (permissão de "só adicionar") e **Share…** (menu de compartilhar do iOS).
- Mostrar progresso durante o render em tamanho cheio e um aviso de sucesso discreto.

## 5. Arquitetura técnica

### 5.1 Estrutura do repositório (meta)

```
effector-mobile/
├─ CLAUDE.md            regras + resumo (lido em toda sessão)
├─ README.md            descrição pública curta
├─ CHANGELOG.md         criado no primeiro release
├─ docs/GUIA.md         este arquivo
├─ core/                crate Rust `effector_core` (staticlib) — o motor
│  ├─ Cargo.toml        (a criar; o do desktop está em Cargo.toml.desktop como referência)
│  ├─ build.rs          (a criar a partir de build.rs.desktop: só a parte dos kernels)
│  └─ src/              motor copiado + `ffi.rs` (a API para o Swift)
├─ ios/                 projeto Xcode (SwiftUI) — a criar na etapa 0
│  └─ Effector/…
├─ assets/
│  ├─ textures/         40 texturas + thumbs/ + manifest.json
│  ├─ fonts/            fontes usadas pelos efeitos de texto (+ licenças OFL)
│  └─ icons/            icon.png / icon.icns / icon.ico do desktop
└─ scripts/             build do XCFramework etc. (a criar)
```

### 5.2 Ponte Rust ↔ Swift

- **Recomendado: UniFFI** (Mozilla), com proc-macros (`#[uniffi::export]`), para gerar os bindings Swift. Compile
  o crate como `staticlib` para `aarch64-apple-ios` (iPhone) e `aarch64-apple-ios-sim` (simulador no Mac M1),
  empacote num **XCFramework** com um script em `scripts/` e adicione ao projeto Xcode. Verifique a versão atual
  do UniFFI e se existe uma ferramenta pronta (por exemplo, `cargo-swift`) antes de escrever o script na mão.
  Pesquise e cite as fontes ao usuário.
- **API pequena e de alto nível**: o Swift não precisa conhecer os tipos internos. Troque o estado em **JSON**
  (`DocumentState`, `Preset` e a lista de efeitos já são serde). Esboço:

```text
engine_init(assets_dir)                       // fontes, texturas, inicializa wgpu (Metal)
effects_catalog_json() -> String               // efeitos visíveis: id, nome, categoria, símbolo, params (tipo, min/max/def, opções, visibilidade*) e looks
factory_presets_json() -> String
load_source(id, rgba8_srgb, w, h)              // foto já decodificada pelo iOS (prévia ou tamanho cheio)
render_preview(doc_json, max_side) -> Frame    // Frame = rgba8 + w + h (ou textura, ver 5.3)
render_thumbnail(doc_json, max_side) -> Frame  // miniaturas de presets / galeria
render_export(doc_json, target_width?) -> Frame
visible_params(effect_id, params_json) -> [String]  // *a visibilidade condicional é uma closure Rust: o Swift pergunta ao motor
default_params(effect_id) / look_values(effect_id, look_id)
```

- Erros: nunca deixe um `panic` atravessar o FFI. Use `catch_unwind`, devolva erro tipado e registre num log em
  arquivo (como o `effector.log` do desktop).

### 5.3 Render e prévia

- O `wgpu` usa o **Metal** no iOS. O motor compila os kernels GLSL com o naga em tempo de execução (feature
  `glsl` / `glsl-in`). Confira se isso funciona no iOS. Se a compilação de todos os kernels na primeira abertura
  ficar lenta, compile sob demanda (o desktop já guarda os kernels num `HashMap`) ou pré-aqueça em segundo plano.
- **Prévia em resolução reduzida:** decodifique a foto para a prévia com o lado maior em ~2560 px (a tela do
  15 Pro Max tem 2796×1290). Só a exportação usa a resolução total. Isso garante sliders instantâneos e pouca
  memória.
- **Caminho simples primeiro:** o Rust renderiza, lê de volta para RGBA8 e o Swift mostra como `CGImage`/`Image`.
  Em ~2560 px isso deve custar poucos milissegundos. Se medir lento, troque por apresentação direta numa
  `CAMetalLayer` (o wgpu cria superfície a partir dela). Projetos de referência: `wgpu-in-app` e o crate
  `app-surface`.
- **Fila "o último vence":** enquanto o dedo arrasta um slider, descarte os pedidos intermediários e renderize
  sempre o estado mais recente. Use um ator ou fila serial no Swift e uma thread de render no Rust. O `Renderer` já
  tem cache por camada (hash de tudo abaixo), então mexer numa camada só refaz dali para cima.
- **Tamanhos relativos:** os parâmetros de tamanho são relativos a uma imagem de 1000 px (`REFERENCE_SIZE`), então
  a prévia e a exportação ficam iguais em qualquer resolução. Não mude isso.

### 5.4 Fotos, cores e orientação

- **Decodificação pelo iOS (ImageIO), não pelo Rust:** o crate `image` não lê HEIC. Use `CGImageSource`: para a
  prévia, `CGImageSourceCreateThumbnailAtIndex` com lado máximo e
  `kCGImageSourceCreateThumbnailWithTransform = true` (já aplica a orientação EXIF). Para a exportação, a imagem
  inteira com a orientação aplicada.
- **Cor:** o pipeline do desktop é **sRGB** (ele converte para sRGB na importação com `qcms`). As fotos do iPhone
  vêm em **Display P3**. Desenhe a imagem num `CGContext` **sRGB** de 8 bits por canal antes de mandar ao Rust,
  para manter as cores iguais às do desktop e corretas no Instagram. Exporte com perfil sRGB.
- Data de captura (EXIF `DateTimeOriginal`) é usada por efeitos de carimbo de data. Leia com ImageIO e passe ao
  motor (`Extras.taken`).

### 5.5 Persistência

Tudo local, na pasta Application Support do app:

- `history.json` (ou SwiftData): uma entrada por foto com `id`, `assetLocalIdentifier` (do Fotos), `createdAt`,
  `updatedAt`, `document` (o `DocumentState` em JSON: camadas + recorte + canvas) e o caminho da miniatura.
- `thumbs/<id>.jpg`: miniatura da foto **editada** (~400 px) para a Galeria.
- `presets/` ou `presets.json`: presets próprios no **mesmo formato `Preset` do desktop** (serde camelCase). Assim
  um intercâmbio futuro com o desktop é de graça.
- Salvar automaticamente ao sair do editor, ao mandar o app para segundo plano e a cada mudança, com debounce.
- Desfazer/refazer: pilha de snapshots do `DocumentState` (JSON ou struct) na sessão, limite de ~100 passos.

### 5.6 Acesso ao Fotos

- Use `PhotosPicker`/`PHPickerViewController` configurado com `PHPhotoLibrary.shared()` para receber o
  **`assetIdentifier`** (sem isso não dá para reabrir depois).
- Para reabrir fotos do histórico, o app precisa de **acesso de leitura** (`PHPhotoLibrary.requestAuthorization(for: .readWrite)`).
  O usuário vai escolher **"Allow Full Access"**: com acesso limitado, fotos antigas podem não abrir. Trate o caso
  limitado/negado com uma mensagem clara.
- Para salvar, `PHPhotoLibrary.shared().performChanges` com `PHAssetCreationRequest` (permissão `.addOnly`
  basta, se a de leitura não tiver sido dada).
- Textos de permissão no `Info.plist` (`NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`), em
  inglês e curtos.

## 6. O motor copiado (`core/`)

Copiado do Effector desktop **1.0.0, commit `f70abb5`**, sem alterações. **Ainda não compila sozinho:** ele ainda
referencia módulos do desktop que não vieram. Adaptar o motor é a etapa 1.

### 6.1 Arquivos que vieram

| Arquivo | Papel |
|---|---|
| `model.rs` | `LayerNode`, `Params`/`ParamValue`/`ParamDef`/`ParamKind`, `BlendMode`, `CropRect`, `CanvasSpec`/`CANVAS_RATIOS`, `DocumentState`, máscaras (tipos), migrações de formatos antigos |
| `gpu.rs` | Dispositivo wgpu, compilação dos kernels, pool de texturas, `Ctx` (contexto por render, blur/resize) |
| `renderer.rs` | Aplica a pilha de camadas sobre a foto, com cache por hash. `Extras` (matte do assunto, recorte, proporção, data) |
| `effects/*.rs` | Um arquivo por grupo de efeitos. Registro em `effects/mod.rs::all()`. `looks080.rs` e `palettes080.rs` têm os Looks e paletas |
| `shaders/` | `header.glsl`, `prelude.glsl` e **103 kernels** `kernels/k_*.glsl`. Bindings: 0 = saída rgba16f, 1 = floats `u`, 2 = floats `ex`, 3–6 = samplers, 7+ = texturas de entrada |
| `canvas.rs` | Render do Canvas |
| `overlay.rs` | Texto/HUD desenhado em CPU (tiny-skia + ab_glyph), embute fontes de `../assets/fonts` com `include_bytes!` (**ajuste os caminhos**) |
| `textures.rs` | Biblioteca de texturas do desktop (baixa do release `textures-v1`). **Troque por leitura das 40 texturas empacotadas** e remova a parte de egui, download e zip |
| `presets.rs` / `presets_factory.rs` | Struct `Preset` e os 100 presets de fábrica |
| `swatches.rs` | Paletas e degradês prontos |
| `exif.rs` | Data de captura |
| `imageio.rs` | `SourceImage` e upload para a GPU. A decodificação dela fica obsoleta (o iOS decodifica); mantenha só o que o renderer usa |
| `brush.rs`, `subject.rs` | Máscaras de pincel e assunto por IA. **Fora da v1:** transforme em stubs (o assunto sempre `None`) ou remova as referências no renderer. Os efeitos já têm o modo sem matte |
| `export.rs` | Referência de como o desktop redimensiona e exporta (no mobile, o JPEG é gravado pelo iOS) |
| `rendertest.rs` | Teste headless do desktop (`--render-test`, `--lint`, `--fuzz`). **Vale muito manter** como teste do motor no Mac (`cargo run --bin …` / `cargo test`) |
| `shadercheck.rs` | Valida que todos os kernels compilam (era `src/bin/shadercheck.rs`) |
| `l10n.rs` | Tradução PT do desktop. **Não precisa:** a interface é em inglês. Troque `crate::l10n::tr(x)` por `x` e apague |
| `Cargo.toml.desktop`, `build.rs.desktop` | Referência. O `build.rs` gera `kernels.rs` embutindo os `.glsl`; descarte a parte do ícone do Windows |

### 6.2 Dependências

- **Manter:** `wgpu` (features `glsl`, `naga-ir`; confira as features de Metal), `naga` (`glsl-in`, `wgsl-out` se o
  motor usar), `bytemuck`, `half`, `serde`, `serde_json`, `uuid`, `pollster`, `rayon`, `tiny-skia`, `ab_glyph`,
  `fast_image_resize`, `image` (só se ainda for usado; sem decoders desnecessários), `base64`.
- **Remover:** `eframe`, `egui`, `egui-wgpu`, `rfd`, `arboard`, `open`, `ureq`, `dirs`, `sys-locale`, `zip`,
  `tract-onnx`, `rusqlite`, `rawler`, `jpeg-decoder`, `jpeg-encoder`, `qcms` (a cor é resolvida no iOS),
  `windows`, `winresource`.
- **Adicionar:** `uniffi` (e `uniffi` em build-dependencies, se for preciso).
- `crate-type = ["staticlib", "lib"]`, `edition = "2024"` (igual ao desktop).

### 6.3 O que o renderer espera

- O desktop recorta a foto **antes** de renderizar (`worker.rs`, que não veio) e passa `Extras.crop` para os efeitos
  que desenham em coordenadas da imagem. Reproduza isso no FFI: recorte a fonte e depois chame
  `Renderer::render(layers, source, key, is_export, canvas, extras)`.
- `source_key` precisa mudar sempre que a foto ou o recorte mudar (é a chave do cache).
- `is_export = true` na exportação (alguns efeitos mudam a qualidade).
- O canvas é aplicado por último, dentro do `render`.

### 6.4 Testes do motor

- `cargo test` + o teste headless adaptado do `rendertest.rs`: renderizar todos os presets e uma amostra de cada
  efeito numa imagem de teste, comparar e acusar pânicos ou NaN. O `--lint` do desktop confere chaves, padrões,
  looks e presets, e compila todos os shaders: mantenha-o.
- Rode no Mac (Metal) antes de ligar o Swift. Isso pega a maior parte dos problemas sem precisar do iPhone.

## 7. Assets

### 7.1 Texturas (`assets/textures/`)

40 texturas do pacote `textures-v1` do desktop (JPEG em tons de cinza, lado maior 2560 px, ~39 MB no total), com
miniaturas de 256 px em `thumbs/` e um `manifest.json` só com elas (mesmo formato do desktop: `id`, `name`, `file`,
`thumb`, `w`, `h`). Escolhidas aleatoriamente (semente fixa), como o usuário pediu:

| Categoria | Itens |
|---|---|
| Dust | dust-1 … dust-10 (a categoria inteira tem só 10) |
| Grunge | 1, 4, 10, 12, 15, 16, 17, 19, 25, 30 |
| Paper | 1, 4, 8, 14, 21, 38, 45, 51, 57, 61 |
| Plastic | 5, 14, 27, 35, 45, 66, 89, 96, 99, 100 |

- O usuário tem licença dessas texturas: pode distribuir. Não levante essa questão de novo.
- As referências nos parâmetros continuam `tex:<categoria>/<nome>` (ex.: `tex:dust/dust-1`). Uma textura que não
  existir (ex.: Glass, de um preset vindo do desktop) deve cair num padrão (`dust/dust-1`) em vez de quebrar.
- O usuário pode querer trocar algumas depois: é só substituir os arquivos e o `manifest.json`.
- Vão no bundle do app como "folder reference" (pasta azul no Xcode), para manter a estrutura.

### 7.2 Fontes (`assets/fonts/`)

Fontes usadas pelos efeitos com texto (carimbo de data, HUD, ASCII etc.), com as licenças OFL. As fontes de ícones
do desktop (Phosphor) e a licença do modelo de IA não vieram. Se alguma fonte não for usada por nenhum efeito
visível, pode sair.

### 7.3 Ícone (`assets/icons/`)

O mesmo do desktop. `icon.png` já tem 1024×1024: use-o como App Icon do iOS. O iOS 26 aceita uma imagem única no Asset Catalog. Confira se o ícone
fica bom com os cantos arredondados do iOS e nos modos escuro/tinted.

### 7.4 Tamanho esperado do app

Motor + interface + fontes: ~25–40 MB. Com as texturas: **~70–85 MB**.

## 8. Roteiro por etapas

O usuário quer **tudo até a etapa 3 junto na v1** (presets + camadas + efeitos + recorte + canvas + galeria +
exportação). As etapas abaixo são a ordem de construção. Cada uma termina com algo testável no iPhone e com o OK do
usuário antes de seguir (regras do `CLAUDE.md`).

### Etapa 0 — preparar o Mac e prova de conceito

1. Conferir com o usuário: Xcode instalado (versão compatível com o iOS 26), `rustup` com os alvos
   `aarch64-apple-ios` e `aarch64-apple-ios-sim`, Apple ID no Xcode (Personal Team), iPhone com **Modo de
   Desenvolvedor** ligado e confiando no Mac.
2. Confirmar o bundle ID.
3. **Prova de conceito**, a parte que decide se o caminho está certo: um app mínimo que escolhe uma foto do Fotos,
   aplica um preset de fábrica pesado (ex.: "Metro Halation", com bloom/halation/film), mostra o resultado e salva no
   Fotos.
4. **Medir no iPhone** e relatar ao usuário: tempo da primeira abertura (compilação dos shaders), tempo de render da
   prévia (~2560 px) e de mexer num slider, tempo e pico de memória da exportação de uma foto de **24 MP** e de
   **48 MP**.
5. Com base nas medidas, decidir a prévia (leitura de volta × `CAMetalLayer`) e o limite seguro de resolução no
   `Original`.

**Resultado (13/12/2026) — concluída.** Mac: Xcode 27.2, simulador iOS 27.2, bundle ID
`com.davipmelo.effector-mobile`, Personal Team `NW7978P89W`. Para fazer a prova de conceito, o motor já foi adaptado
(boa parte da etapa 1: ver abaixo). Medidas no iPhone 15 Pro Max (build Release, foto de 24 MP, preset Metro
Halation com 5 camadas):

| Medida | Resultado |
|---|---|
| Iniciar o motor (dispositivo Metal) | 23 ms |
| Compilar os 103 kernels | 0,28 s (sem tela de carregamento) |
| Decodificar + enviar a prévia 1920×2560 | 0,12 s |
| Primeira prévia | 0,21 s (GPU 96 ms + leitura de volta 54 ms) |
| Slider na camada do topo / na de baixo | ~83 ms / ~125 ms |
| Exportar o original 4284×5712 | 1,44 s, pico de **2,7 GB** (0,9 GB antes; limite ~3,4 GB) |

Decisões:

- **Prévia direto no Metal (`CAMetalLayer`)**, não leitura de volta: a leitura é ~2/3 do tempo do slider. Fazer na
  etapa 2, junto com a tela do editor.
- **Original:** o usuário não usa 48 MP (não é prioridade). Mesmo assim, reduzir o pico de memória na etapa 1
  (soltar o cache da prévia durante a exportação, evitar cópias da imagem) e manter a proteção da seção 4.9: acima
  de um limite seguro, avisar e oferecer 2048.
- No simulador, o Metal é traduzido pelo Mac: os kernels levam ~37 s na primeira vez e os tempos não valem como
  medida. Medidas, só no iPhone.
- O GPU do simulador tem limites menores que os padrões do wgpu: o motor pede os limites que o aparelho informa.

### Etapa 1 — motor (`core/`)

Adaptar o motor (seção 6): `Cargo.toml`, `build.rs`, remover a dependência de módulos do desktop, stubs de
máscara/assunto, texturas empacotadas, fontes, a API FFI (5.2), o script do XCFramework, testes headless e
`cargo clippy` limpo.

Já feito na etapa 0: `Cargo.toml`/`build.rs` novos, `settings.rs`/`worker.rs` mínimos, `subject.rs` sem IA,
`textures.rs` lendo as 40 texturas do bundle (id ausente → `dust/dust-1`), `lrpreset.rs` trazido do desktop só para
pilhas com o efeito LUT & Presets continuarem abrindo, `l10n.rs` e `export.rs` removidos, fontes embutidas
(`include_bytes!`), binários `effector-test` e `shadercheck`, FFI mínima com UniFFI 0.33 (`ffi.rs`) e
`scripts/build-core.sh`.

Concluída depois (dez/2026):
- **API completa** em `ffi.rs`: catálogo (`engine_catalog_json`: categorias, efeitos com parâmetros e looks, modos
  de mesclagem, proporções do canvas), `visible_params`, `new_layer_json`, `apply_look_json`, `textures_json`,
  presets de fábrica e próprios (salvar, renomear, apagar) e `PhotoSession` com prévia, miniatura e exportação.
- **Uma só thread do motor** ("effector-gpu"): toda chamada que usa a GPU roda nela, em ordem. O pool de texturas
  é por thread; com as threads soltas do Swift ele se multiplicava e a memória subia.
- **Prévia no `CAMetalLayer`** (`present.rs`): a prévia fica na GPU e o motor a desenha direto na camada da tela,
  sem ler de volta para a CPU. Zoom e arrasto só redesenham.
- **Memória:** a exportação lê o resultado em faixas direto para 8 bits (antes: um buffer f32 inteiro, ~392 MB a
  24 MP), libera o pool depois (`trim_pool`) e o app libera a prévia antes de exportar no tamanho original.
- `cargo clippy --all-targets` sem avisos; testes da API em `ffi.rs` (todos os efeitos, looks e presets).

### Etapa 2 — esqueleto do app

Galeria, seletor de fotos com `assetIdentifier`, persistência (histórico, miniaturas), editor com prévia, zoom,
antes/depois, desfazer/refazer, salvamento automático e a sheet de exportação (Save to Photos / Share).

Feito (dez/2026), em `ios/Effector/`:
- `Model/History.swift` — `history.json` e `thumbs/<id>.jpg` em Application Support; abrir a mesma foto de novo
  reaproveita as edições; foto apagada do Fotos sai do histórico (só com acesso total).
- `Model/PhotoLibrary.swift` — lê a foto pelo identificador (iCloud incluído) e salva exportações.
- **Acesso ao Fotos:** o seletor entrega a foto mesmo sem permissão; o pedido de acesso aparece já no editor
  (logo depois que o seletor fecha o iOS não mostra alertas). Com acesso limitado, reabrir uma foto não
  compartilhada mostra o motivo e o botão Open Settings. O lembrete automático do iOS fica desligado
  (`ios/Info.plist`).
- `Model/EditorModel.swift` — documento (JSON do motor), desfazer/refazer (100 passos), salvamento automático
  (1 s), fila de render "o último pedido vence".
- `Engine/PreviewView.swift` — `CAMetalLayer`, pinça, arrasto, toque duplo e segurar para ver o original.
- `Views/` — Galeria, editor (abas Presets/Effects/Layers/Crop/Canvas; por enquanto só Presets funciona) e
  Exportar (1080, 2048, Original; Save to Photos, Share).

### Etapa 3 — ferramentas de edição

Presets (fábrica + próprios), Effects, Layers, controles de todos os tipos de parâmetro, Crop e Canvas.

### Etapa 4 — acabamento e release 0.1.0

Ícone, tela de inicialização, textos, estados vazios e de erro, haptics, revisão de layout (iPhones menores e
Dynamic Type), `README.md` com os recursos, `CHANGELOG.md` e o release **0.1.0** no GitHub (só com OK; anexar um
build não faz sentido sem conta paga, então o release é das notas e do código).

## 9. Riscos e cuidados

1. **Memória na exportação 48 MP:** uma textura rgba16f de 8064×6048 ocupa ~390 MB, e uma pilha usa várias ao
   mesmo tempo. Meça na etapa 0. Se passar do seguro, o `Original` avisa e sugere 2048. Uma alternativa futura é
   renderizar em blocos. Pesquise também a entitlement `com.apple.developer.kernel.increased-memory-limit` e se ela
   funciona com a conta grátis.
2. **Limite de textura:** o A17 Pro suporta 16384 px por lado; o motor já respeita `max_dim`. Confira se o
   `f32_filterable` cai no fallback rgba16f no iOS.
3. **Compilação de shaders na primeira abertura:** pode demorar. Compile sob demanda ou mostre um indicador.
4. **Panics no FFI** derrubam o app: `catch_unwind` + log.
5. **Cores P3 → sRGB:** sem a conversão, as cores mudam entre a prévia, o desktop e o Instagram.
6. **Permissão do Fotos limitada:** o histórico não consegue reabrir fotos fora da seleção. Mensagem clara.
7. **App expira em 7 dias** com a conta grátis: lembre o usuário quando for relevante, sem insistir.
8. **Divergência do desktop:** se o usuário pedir para trazer um efeito ou uma correção do desktop, porte a mudança
   à mão. Os arquivos têm os mesmos nomes, o que ajuda a comparar.

## 10. Ideias para depois da v1 (não fazer sem pedido)

- Máscaras, começando pelas de assunto/fundo com o **Vision do iOS** (`VNGenerateForegroundInstanceMaskRequest`):
  nativo, rápido, sem modelo próprio.
- Biblioteca completa de texturas baixada sob demanda (do release `textures-v1` do desktop) e imagem própria na
  Sobreposição de Imagem.
- Trocar presets com o desktop (`.effectorpreset` pelo iCloud Drive / app Arquivos).
- RAW/ProRAW, LUTs `.cube`.
- Rotação livre e espelhar no recorte.
- Extensão de edição do app Fotos (editar sem sair do Fotos) e extensão de compartilhamento.
