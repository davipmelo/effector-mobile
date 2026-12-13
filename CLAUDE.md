# Effector Mobile — instruções para o Claude

> **Leia `docs/GUIA.md` inteiro antes de começar qualquer trabalho.** Ele tem o escopo completo da v1, as decisões
> já tomadas com o usuário, a arquitetura e o roteiro por etapas. Este arquivo tem só as regras de trabalho e o resumo.

## O que é

App de iPhone, **só para uso pessoal do usuário**, para revelar fotos rápido (presets, camadas, efeitos, recorte e
canvas) e exportar nos formatos do Instagram e de outras redes. É um **projeto separado** do Effector de computador
(repositório `davipmelo/effector`, Rust + egui, Windows/macOS): os dois evoluem e lançam versões de forma
independente. Nada do que muda num vai para o outro sozinho.

- Interface **em inglês**. Conversa com o usuário **em português do Brasil**.
- Aparelho do usuário: **iPhone 15 Pro Max**, iOS 26 atualizado. Mac: **MacBook Pro M1 Pro**.
- Versão inicial: **0.1.0**.

## Stack (resumo; detalhes no GUIA)

- `core/` — motor em **Rust** copiado do Effector desktop 1.0.0 (commit `f70abb5`): modelo de camadas, efeitos,
  shaders GLSL compilados pelo naga, renderer com cache, canvas, presets de fábrica. Roda no **Metal** via `wgpu`.
- `ios/` — app **SwiftUI** (a criar na etapa 0) que chama o motor por FFI (**UniFFI** recomendado).
- `assets/` — fontes usadas pelos efeitos, ícone (o mesmo do desktop) e as **40 texturas** da Sobreposição de Imagem.

## Regras de trabalho com o usuário (obrigatórias)

O usuário pede coisas sobre assuntos que não domina. **Discorde e diga "não"** quando algo for má ideia, explicando
o porquê. Feedback honesto vale mais que concordância.

1. **Analise antes de mudar.** Para cada pedido de mudança, antes de mexer em qualquer arquivo: diga item por item o
   que entendeu, ressalvas, dúvidas e se há caminho melhor; diga se o caminho pedido é o melhor. **Espere o OK
   explícito.** Sem OK, não altere código. Vale também para pedidos feitos durante os testes. Análise curta para
   pedidos simples.
2. **Perguntas numeradas** (1, 2, 3…) sempre que fizer mais de uma.
3. **Pesquise quando valer a pena** (biblioteca, decisão técnica ou de arquitetura, algo arriscado: dados,
   desempenho, perda de trabalho). Cite as fontes na análise. Pedidos triviais não precisam de pesquisa.
4. **Depois do OK: aplique e abra o teste.** Compile e rode o app no **simulador** ou no **iPhone** do usuário
   (como fazer: seção "Testar" abaixo; mantenha-a atualizada). Em mudanças de interface, revise o layout pelo código:
   textos longos quebram ou cortam com reticências, a tela se ajusta a iPhones menores e ao Dynamic Type, nada fica
   embaixo da Dynamic Island/indicador de início. Só tire print se o código não resolver a dúvida, e avise antes.
   Ao entregar, diga o que vale conferir no teste.
5. **GitHub só com OK.** Nunca faça commit, push, tag ou release sem OK explícito. Versão: use o número que o usuário
   disser; se não disse, pergunte (pode sugerir). Ao lançar, atualize a versão em todos os arquivos onde ela aparece.
   Todo release tem notas desde o release anterior em quatro partes — **Adicionado, Alterado, Corrigido, Removido** —
   escritas para quem usa o app, em português, no `CHANGELOG.md` e no release do GitHub; mostre o texto ao pedir OK.
   Depois do push, confira o CI (se houver) e avise.
6. **README sempre em dia:** ao adicionar ou remover um recurso, atualize o `README.md`.

## Testar (atualize quando a forma mudar)

Mac: Xcode 27.2, Rust com os alvos `aarch64-apple-ios` e `aarch64-apple-ios-sim`, simulador iOS 27.2
("iPhone 15 Pro Max"). iPhone do usuário: UDID `00008130-0004592C2E43001C`, Modo de Desenvolvedor ligado.

- **Motor no Mac** (Metal, sem o app), em `core/`:
  - `cargo run --release --bin shadercheck` — compila e valida os 103 kernels.
  - `cargo run --release --bin effector-test -- --lint` — confere efeitos, looks e presets.
  - `cargo run --release --bin effector-test -- --render-test <foto.jpg> <pasta> presets` — renderiza os 100 presets
    (folha de contato em `<pasta>/_sheet.jpg`). Também aceita efeitos: `bloom`, `film:grain=40+vhs`. `--fuzz <foto> [n]`
    testa valores extremos.
- **Motor para o app:** `scripts/build-core.sh` (release; ~6 min do zero). Gera `ios/Frameworks/EffectorCore.xcframework`
  e `ios/Effector/Generated/effector_core.swift` (os dois ficam fora do git). Rode sempre que mudar o Rust.
- **App no simulador:**
  `xcodebuild -project ios/Effector.xcodeproj -scheme Effector -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max' -derivedDataPath ios/build build`
  e depois `xcrun simctl install booted ios/build/Build/Products/Debug-iphonesimulator/Effector.app` +
  `xcrun simctl launch booted com.davipmelo.effector-mobile`.
- **App no iPhone:** o mesmo `xcodebuild` com `-configuration Release -destination 'id=00008130-0004592C2E43001C' -allowProvisioningUpdates`,
  depois `xcrun devicectl device install app --device 00008130-0004592C2E43001C ios/build/Build/Products/Release-iphoneos/Effector.app`
  e `xcrun devicectl device process launch --device 00008130-0004592C2E43001C com.davipmelo.effector-mobile`.
  Conta grátis ("Personal Team"): o app instalado expira em 7 dias.

## Estado atual

- [x] Escopo da v1 definido com o usuário (dez/2026) — `docs/GUIA.md`.
- [x] Repositório criado com o motor copiado (`core/`), fontes, ícone e texturas.
- [x] Etapa 0 — Mac preparado e prova de conceito medida no iPhone (resultados e decisões no GUIA, etapa 0).
- [x] Etapa 1 — motor: API completa, prévia no `CAMetalLayer`, memória, clippy limpo.
- [x] Etapa 2 — esqueleto do app: Galeria, editor (só a aba Presets funciona), Exportar.
- [x] Etapa 3 — ferramentas de edição (Presets e My Presets, Effects, Layers, Crop, Canvas).
- [ ] Etapa 4 — acabamento e release 0.1.0.
