# Effector Mobile

Uma solução pessoal para revelar fotos no iPhone com os looks do [Effector](https://github.com/davipmelo/effector):
presets, camadas de efeitos analógicos e digitais, recorte e canvas para exportar nos formatos do Instagram e de
outras redes.

> Em desenvolvimento. O escopo da primeira versão está em [`docs/GUIA.md`](docs/GUIA.md).

## O que já funciona

- Galeria com o histórico das fotos editadas. Importar a mesma foto de novo cria outra edição; segure uma foto para duplicá-la ou tirá-la do histórico.
- Editor com prévia direto na GPU, zoom com pinça, toque duplo para aproximar e segurar para ver o original.
- Presets com prévia da sua foto: toque para experimentar, ✓ para aplicar (eles se empilham) ou ✕ para cancelar; desfazer/refazer e salvamento automático.
- Exportar em 1080, 2048 ou no tamanho original, salvando no Fotos ou compartilhando.

## O que a primeira versão vai ter

- **Galeria** com o histórico das fotos importadas e editadas.
- **Presets:** os 100 do Effector e os seus próprios.
- **Efeitos em camadas**, com opacidade, modos de mesclagem e Looks prontos.
- **Recorte** e **Canvas** com proporções de redes sociais (Story 9:16, Feed 4:5, Quadrado e outras).
- **Exportar** em 1080, 2048 ou no tamanho original, salvando no Fotos ou compartilhando direto.
- Desfazer/refazer e antes/depois.

App para iPhone (iOS 26), interface em inglês. Feito em SwiftUI, com o motor de efeitos em Rust (Metal) vindo do
Effector de computador.
