# fathertongue

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · **Português**

[Site oficial](https://lioristhmus.github.io/fathertongue/pt.html) · [Capturas de tela](SCREENSHOTS.md) · [Extensão do Chrome](#browser) · [Privacidade](PRIVACY.md) · [Desenvolvimento](BUILDING.md)

**Descubra mais no seu idioma.**

Traduza um trecho de um artigo, ouça um vídeo no seu idioma mesmo sem legendas ou dite uma ideia nas suas notas. O fathertongue é um app gratuito e de código aberto para Mac. Por padrão, o reconhecimento de fala e a tradução são feitos no seu Mac. Com modelos de linguagem locais (LLMs), você não paga por caractere nem por minuto.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Mac com chip da Apple · macOS 26 ou posterior · Grátis**

Em **Ajustes → Geral → Idioma da interface**, você pode escolher entre 32 idiomas. A opção **Usar os ajustes do sistema** segue a ordem dos idiomas preferidos no Mac. O macOS define o idioma dos pedidos de permissão e do menu Serviços.

## Instalar o app no Mac

1. Baixe o arquivo [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip).
2. No Finder, clique duas vezes no ZIP para descompactá-lo e arraste `fathertongue.app` para a pasta Aplicativos.
3. Abra o fathertongue na pasta Aplicativos e escolha sua língua materna em **Configuração inicial**.

### Se o macOS pedir que você verifique o desenvolvedor

Esta versão usa uma assinatura ad hoc. Confirme que o ZIP veio da seção Releases deste repositório e confira a integridade do arquivo usando o [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) da mesma versão.

1. Depois de tentar abrir o app, vá ao menu Apple → **Ajustes do Sistema → Privacidade e Segurança**.
2. Na seção Segurança, localize o fathertongue, clique em **Abrir Mesmo Assim** e confirme sua identidade no Mac. O botão fica disponível por cerca de uma hora após a tentativa de abertura. [Instruções da Apple](https://support.apple.com/pt-br/guide/mac-help/mh40616/mac)

Se o macOS avisar que o app está danificado ou contém software malicioso, interrompa a abertura e [consulte a explicação da Apple](https://support.apple.com/pt-br/102445).

## Tradução de texto

Na [Configuração inicial](docs/assets/en/setup.png), escolha português como língua materna e inglês como idioma de origem. Se o botão **Baixar…** aparecer, clique nele para obter os dados de idioma. Clique em **Abrir tradução de texto**. Selecione **Mostrar exemplo** à direita ou cole a frase abaixo à esquerda. A tradução em português aparece à direita.

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/pt/text.png"><img src="docs/assets/pt/text.png" alt="O app para Mac mostra o texto em inglês à esquerda e a tradução em português à direita." width="860"></a></p>

Em outro app, selecione um trecho, clique com o botão direito e escolha **Serviços → Traduzir com fathertongue**. No fathertongue, pressione ⌘T para abrir a tradução de texto. Clique em **Comparar modelos** para ver as duas traduções e quanto tempo cada uma levou.

Se você usa o [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest), baixe e descompacte o [plugin do fathertongue](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip). Clique duas vezes em `fathertongue.openclipext` e escolha **Instalar**. Selecione um trecho e clique no ícone de livro do menu que aparece para ler a tradução no fathertongue.

### Comparar o PLaMo com o ChatGPT (opcional)

1. Em **Ajustes → Serviços externos**, clique em **Continuar com o ChatGPT**. Autorize o uso do seu plano no navegador e confira a conexão no app do Mac.
2. Para testar uma tradução do inglês para o japonês, digite um texto em inglês em **Tradução de texto**, escolha japonês como destino e ative **Comparar modelos**. Selecione o PLaMo no painel de cima e um modelo do ChatGPT no de baixo. Você pode instalar o PLaMo pelo **Catálogo de modelos**.
3. Compare as traduções e os tempos de resposta. Ao escolher o ChatGPT, o app envia à OpenAI o texto que já estiver no campo de entrada. Depois de editar o original, clique em **Traduzir com o ChatGPT** para enviar a nova versão. O modelo padrão continua sendo local.

A extensão emparelhada usa a mesma conexão. Na extensão, abra **Settings → Cloud translation**. Confira qual serviço receberá o texto, marque a caixa de consentimento e salve os ajustes. Na página, escolha o modelo e inicie a tradução. A tradução automática de páginas é feita no Mac.

## Tradução de áudio

Ouça um vídeo ou podcast no seu idioma mesmo quando a gravação não tem legendas.

1. Abra **Tradução de áudio** na barra lateral e escolha o app que reproduz o som, o idioma de origem e o de destino. Se usar um navegador, silencie as outras abas.
2. Clique em **Iniciar tradução de áudio** e permita a gravação do áudio do sistema quando o macOS pedir. Reproduza o vídeo. O Mac transcreve a fala e lê a tradução em voz alta.
3. Alterne entre **Ambos**, **Original** e **Tradução**. Para ouvir a voz de quem fala ao fundo, abaixe o volume de **Áudio original**.

<p align="center"><a href="docs/assets/pt/audio.png"><img src="docs/assets/pt/audio.png" alt="A transcrição em inglês do áudio do Safari aparece ao lado da tradução em português. Cada voz tem seu próprio controle de volume." width="860"></a></p>

## Ditado

1. Clique no ícone do fathertongue na barra de menus e escolha **Configuração inicial…**. Se aparecer a opção **Ativar ditado**, ative-a.
2. Clique em **Configurar permissões…** ao lado de **Microfone** para captar sua voz e de **Acessibilidade** para inserir texto em outros apps. Nos Ajustes do Sistema, ative o fathertongue em cada uma dessas seções.
3. Escolha **Ditado** na barra lateral. Clique em **Testar ditado**, diga algumas palavras e clique em **Inserir texto** para vê-las no campo de teste.
4. Em outro app, posicione o cursor onde você quer escrever. **Mantenha a tecla ⌘ da direita pressionada enquanto fala e solte-a** para inserir o texto. Você também pode pressioná-la uma vez para começar e outra para terminar. Pressione Esc para cancelar.

<p align="center"><a href="docs/assets/pt/dictation.png"><img src="docs/assets/pt/dictation.png" alt="Campo de teste do ditado e ajustes do atalho, do idioma de entrada e da revisão do texto" width="860"></a></p>

Para escrever em outro idioma, ative **Traduzir e inserir** na [janela de ditado](docs/assets/pt/hud.png) enquanto fala e escolha o idioma. Salve nomes próprios no dicionário e mensagens que costuma repetir em [Trechos de texto](docs/assets/en/snippets.png). Você pode importar e exportar as duas listas.

<a id="browser"></a>

## Traduzir uma página no Chrome

Quando o idioma do navegador é português, a extensão aparece em inglês por padrão. As instruções a seguir usam os nomes dos botões que você verá na extensão.

1. Deixe o app do Mac aberto. Baixe [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip), descompacte o ZIP e guarde a pasta `extension` em um local fixo, como a pasta Documentos.
2. No Chrome 120 ou posterior, abra `chrome://extensions` e ative o **Modo do desenvolvedor**. Clique em **Carregar sem compactação** e selecione a pasta `extension` que contém `manifest.json`.
3. Fixe a extensão na barra de ferramentas e abra **Settings → Connect to Mac**. Se os dois códigos de confirmação forem iguais, clique em **Permitir** no Mac. O app inicia o servidor local automaticamente.
4. Recarregue a página e escolha **Translate this page** no [menu da extensão](docs/assets/en/extension.png). Você pode ler o original ao lado da tradução ou substituir o texto original pelo traduzido.

## Dublar vídeos a partir das legendas e rever trechos

- **Dublagem.** Reproduza um vídeo no YouTube ou no X, ative as legendas e escolha **Start dubbing** na extensão. O Mac traduz e lê as legendas à medida que aparecem. Para um vídeo salvo no Mac, escolha **Open video and subtitles…** e selecione o vídeo e o arquivo SRT ou WebVTT correspondente.
- **Salvar a tradução.** Antes de começar, marque **Save this session’s viewing history, subtitles and translations on this Mac**. No [Histórico de reprodução](docs/assets/en/notes.png), marque uma frase com uma estrela para voltar àquele ponto do vídeo. Ao assistir de novo, ative a opção de salvar mais uma vez. O app reutiliza as traduções quando o vídeo, o trecho, o texto original, os idiomas e os ajustes de tradução coincidem.

[Legendas e notas de tradução](VIDEO_POLICY.md) · [Instalação e atualização da extensão](fathertongue/extension/INSTALL.txt)

## Idiomas e dados

O app do Mac oferece 32 idiomas de interface e a extensão oferece seis. Por padrão, o app segue o idioma do sistema e a extensão segue o do navegador. Defina como língua materna o idioma em que você quer ler as traduções.

Comece com o reconhecimento de fala e a tradução do macOS. No **Catálogo de modelos**, você pode baixar outros modelos e consultar os termos de uso do PLaMo, do TranslateGemma e do Supertonic 3. **Built with PLaMo.** [Termos de uso dos modelos](MODEL_LICENSES.md)

O histórico de ditado e o uso do texto da tela como contexto vêm desativados. A cada sessão, você decide se quer salvar as traduções do vídeo. As estatísticas de uso vêm habilitadas e ficam no Mac. Você pode pausar a coleta ou apagar os dados a qualquer momento. Se você autorizar a tradução na nuvem pela extensão, o serviço escolhido receberá o texto a ser traduzido. [Armazenamento e exclusão de dados](PRIVACY.md) · [Segurança e comunicação de problemas](SECURITY.md)

## Atualizar

Encerre o fathertongue e substitua o app na pasta Aplicativos pela nova versão. Abra **Configuração inicial** e confira as permissões de Microfone e Acessibilidade. Se aparecer **Configurar permissões…**, conceda as permissões novamente. Para atualizar a extensão, substitua a pasta no mesmo local e recarregue a extensão em `chrome://extensions`.

## Desenvolvimento e licenças

[Compilar a partir do código-fonte](BUILDING.md) · [Licença MIT](LICENSE) · [Software incluído](THIRD_PARTY_NOTICES.md)
