# Effector Mobile

Uma solução pessoal para revelar fotos no iPhone com os looks do [Effector](https://github.com/davipmelo/effector):
presets, camadas de efeitos analógicos e digitais, recorte e canvas para exportar nos formatos do Instagram e de
outras redes.

> Em desenvolvimento. O escopo da primeira versão está em [`docs/GUIA.md`](docs/GUIA.md).

## O que já funciona

- Galeria com o histórico das fotos editadas: pinça para ver de 2 a 7 fotos por linha; menu (…) para ordenar (última edição, data de importação ou data da foto, mais novas ou mais antigas primeiro), agrupar por dia ou mês, mostrar só editadas ou não editadas e trocar para miniaturas com a proporção original; Select para exportar (salvar no Fotos ou compartilhar), duplicar ou tirar várias fotos de uma vez. Importar a mesma foto de novo cria outra edição; segure uma foto para duplicá-la ou tirá-la da galeria.
- Editor com prévia direto na GPU, zoom com pinça, toque duplo para aproximar, segurar para ver o original e um toque para esconder os menus e ver a foto na tela toda.
- Presets com prévia da sua foto: toque para experimentar, ✓ para aplicar (eles se empilham) ou ✕ para cancelar; desfazer/refazer e salvamento automático.
- My Presets: salve as camadas atuais como um preset seu (sem recorte nem canvas) para usar em outras fotos; segure um preset seu para renomear ou apagar. Ficam no mesmo formato de presets do Effector de computador.
- Efeitos: os 49 efeitos do Effector numa lista contínua separada por categoria (os botões de categoria no topo pulam direto para ela); toque para experimentar na foto, ✓ para adicionar (um aviso confirma e você continua na lista para adicionar outros) ou ✕ para cancelar.
- Camadas: mostrar/esconder; segurar e arrastar para reordenar; deslizar para duplicar ou apagar; Select para apagar ou agrupar várias de uma vez; desagrupar e renomear no menu (…) da camada; opacidade e modo de mesclagem; abrir um preset para ver e ajustar cada efeito dele (inclusive os efeitos antigos VHS, Digicam 2003 e Halo, que só aparecem dentro de presets), com Looks e todos os controles do efeito (sliders, cores, curvas, gradientes, rodas de cor, texturas).
- Recorte: arrastar os cantos e lados ou mover o quadro sobre a foto inteira, com grade dos terços; proporções Original, Free, 4:5, 1:1, 9:16, 1.91:1 e outras 7; Turn gira a proporção (retrato/paisagem); Reset; ✓ confirma e vai para Layers; ✕ desfaz o que mudou no recorte.
- Canvas: coloca a foto numa proporção (4:5, 1:1, 9:16, 3:4, 1.91:1, 16:9, 4:3, 21:9, 2:3, 3:2, 5:7, 8:10, A4) com fundo de cor, degradê ou a própria foto desfocada; borda, posição (arrastando a foto ou pelos sliders), cantos arredondados e sombra. Desligar guarda os ajustes.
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
