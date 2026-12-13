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

Ainda não existe projeto Xcode: ele é criado na etapa 0 do GUIA. Quando existir, registre aqui os comandos exatos, por
exemplo:

- Motor: `cd core && cargo test` e o teste headless de render (ver GUIA, "Testes do motor").
- App no simulador: `xcodebuild -project ios/Effector.xcodeproj -scheme Effector -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' build`
  + `xcrun simctl install/launch` (ajuste ao nome real do simulador instalado).
- App no iPhone: pelo Xcode (Run com o iPhone conectado) ou `xcodebuild … -destination 'id=<UDID>'`. Conta grátis
  ("Personal Team"): o app instalado expira em 7 dias.

## Estado atual

- [x] Escopo da v1 definido com o usuário (dez/2026) — `docs/GUIA.md`.
- [x] Repositório criado com o motor copiado (`core/`, ainda **não** adaptado nem compilando sozinho), fontes, ícone e
      texturas.
- [ ] Etapa 0 — preparar o Mac e prova de conceito (ver GUIA).
