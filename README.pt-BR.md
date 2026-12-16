<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Tubo</h1>
<p align="center">Baixe vídeos e músicas do YouTube no Mac. Grátis, de código aberto e a um clique na barra de menus.<br><a href="README.md">English</a></p>

<p align="center">
  <img src="docs/window-light.png" width="48%" alt="Janela do Tubo no modo claro">
  <img src="docs/window-dark.png" width="48%" alt="Janela do Tubo no modo escuro">
</p>

- **Um clique na barra de menus.** Pressione ⌥⌘Y e o Tubo encontra o vídeo aberto no Safari, Chrome, Arc, Brave, Edge, Vivaldi ou Opera.
- **Vídeo** em MP4 até 4K, convertido quando necessário para abrir no QuickTime.
- **Áudio** em MP3, M4A ou WAV.
- **Playlists** inteiras ou só um vídeo.
- **Fila de downloads.** Continue adicionando vídeos enquanto um é baixado.
- **Modos claro e escuro**, em português e inglês.
- **Sem rastreamento.** O Tubo não tem contas, anúncios nem analytics. Uma vez por dia ele consulta o GitHub para saber se há versão nova, e isso pode ser desligado em Ajustes.

## Instalação

Requer macOS 14 ou posterior, em Macs com Apple silicon ou Intel.

1. Baixe o `Tubo-x.y.z.pkg` em [Releases](https://github.com/paulopegasif/tubo/releases/latest) e abra.
2. O pacote não é notarizado pela Apple, então o macOS o bloqueia na primeira vez. Vá em **Ajustes do Sistema → Privacidade e Segurança** e clique em **Abrir Mesmo Assim**.
3. Abra o Tubo. Se faltar o yt-dlp, clique em **Instalar**.

MP3, WAV e vídeo em alta resolução também precisam do FFmpeg, e o YouTube exige um runtime JavaScript. Com o [Homebrew](https://brew.sh):

```sh
brew install ffmpeg deno
```

## Se um download falhar

O YouTube muda com frequência. Vá em **Ajustes → Componentes** e clique em **Atualizar yt-dlp**. Se o vídeo exigir login, escolha seu navegador em **Ajustes → Cookies**.

## Apoie

O Tubo é gratuito. Se ele for útil para você, [me pague um café no Ko-fi](https://ko-fi.com/paulopegasif).

## Como contribuir

Veja o [CONTRIBUTING.md](CONTRIBUTING.md) para compilar o Tubo ou ajudar no projeto.

## Aviso legal

Baixe apenas conteúdo seu ou que você tenha permissão para salvar, e respeite os termos do site e as leis locais. O Tubo não é afiliado ao YouTube nem ao Google, nem endossado por eles.

Feito com [yt-dlp](https://github.com/yt-dlp/yt-dlp) e [FFmpeg](https://ffmpeg.org), instalados separadamente. [Licença MIT](LICENSE).
