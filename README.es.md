# fathertongue

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh.md) · [한국어](README.ko.md) · **Español** · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português](README.pt.md)

[Sitio web](https://lioristhmus.github.io/fathertongue/es.html) · [Capturas de pantalla](SCREENSHOTS.md) · [Extensión de Chrome](#browser) · [Privacidad](PRIVACY.md) · [Desarrollo](BUILDING.md)

**Descubre más en tu idioma.**

Traduce un pasaje de un artículo, escucha un vídeo en tu idioma aunque no tenga subtítulos o dicta una idea en tus notas. fathertongue es una app gratuita y de código abierto para Mac. Por defecto, el reconocimiento de voz y la traducción se realizan en tu Mac. Con los modelos de lenguaje locales (LLM) no pagas por carácter ni por minuto.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Mac con chip de Apple · macOS 26 o posterior · Gratis**

En **Ajustes → General → Idioma de la interfaz** puedes elegir entre 32 idiomas. **Usar la configuración del sistema** sigue el orden de tus idiomas preferidos en el Mac. macOS elige el idioma de las solicitudes de permisos y del menú Servicios.

## Instalar la app para Mac

1. Descarga [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip).
2. Haz doble clic en el ZIP en el Finder y arrastra `fathertongue.app` a la carpeta Aplicaciones.
3. Abre fathertongue desde Aplicaciones y elige tu lengua materna en **Configuración inicial**.

### Si macOS te pide que verifiques al desarrollador

Esta versión lleva una firma ad hoc. Comprueba que el ZIP procede de la sección Releases de este repositorio y verifica su integridad con el archivo [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) de la misma versión.

1. Tras intentar abrir la app, ve al menú Apple → **Ajustes del Sistema → Privacidad y seguridad**.
2. En Seguridad, busca fathertongue, pulsa **Abrir igualmente** y confirma tu identidad en el Mac. El botón aparece durante una hora aproximadamente tras el intento de apertura. [Instrucciones de Apple](https://support.apple.com/es-es/guide/mac-help/mh40616/mac)

Si macOS avisa de que la app está dañada o contiene software malicioso, interrumpe la apertura y [consulta la explicación de Apple](https://support.apple.com/es-es/102445).

## Traducción de texto

En [Configuración inicial](docs/assets/en/setup.png), elige el español como lengua materna y el inglés como idioma de origen. Si aparece **Descargar…**, pulsa el botón para obtener los datos de idioma. Elige **Abrir traducción de texto**. Pulsa **Mostrar ejemplo** o pega esta frase en el panel izquierdo. La traducción al español aparecerá en el panel derecho.

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/es/text.png"><img src="docs/assets/es/text.png" alt="La app para Mac muestra el texto en inglés a la izquierda y la traducción al español a la derecha." width="860"></a></p>

También puedes seleccionar texto en otra app, hacer clic con el botón derecho y elegir **Servicios → Traducir con fathertongue**. En fathertongue, pulsa ⌘T para abrir la traducción de texto. Con **Comparar modelos** verás dos traducciones y el tiempo que ha tardado cada modelo.

Si usas [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest), descarga y descomprime el [complemento de fathertongue](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip). Haz doble clic en `fathertongue.openclipext` y elige **Instalar**. Selecciona un pasaje y pulsa el icono del libro en el menú emergente para leer la traducción en fathertongue.

### Comparar PLaMo con ChatGPT (opcional)

1. En **Ajustes → Servicios externos**, elige **Continuar con ChatGPT**. Autoriza el uso de tu plan en el navegador y comprueba la conexión en la app del Mac.
2. Para probar con una traducción del inglés al japonés, introduce un texto en inglés en **Traducción de texto**, elige el japonés como destino y activa **Comparar modelos**. Selecciona PLaMo arriba y un modelo de ChatGPT abajo. Puedes instalar PLaMo desde el **Catálogo de modelos**.
3. Compara los resultados y los tiempos. Si ya hay texto al elegir ChatGPT, la app lo envía a OpenAI. Tras editarlo, pulsa **Traducir con ChatGPT** para enviar la nueva versión. El modelo predeterminado sigue siendo local.

La extensión vinculada usa la misma conexión. En **Ajustes → Traducción en la nube**, comprueba qué servicio recibirá el texto, marca la casilla de consentimiento y guarda los ajustes. Elige el modelo en la página e inicia la traducción. La traducción automática de páginas se realiza en tu Mac.

## Traducción de audio

Escucha un vídeo o un pódcast en tu idioma, incluso si la grabación carece de subtítulos.

1. En la barra lateral, abre **Traducción de audio**. Elige la app que reproduce el sonido y los idiomas de origen y destino. Si usas un navegador, silencia las demás pestañas.
2. Pulsa **Iniciar traducción de audio**. Cuando macOS te lo pida, permite grabar el audio del sistema. Reproduce el vídeo y el Mac transcribirá las voces y leerá la traducción en voz alta.
3. Alterna entre **Ambos**, **Original** y **Traducción**. Baja el volumen de **Audio original** si quieres oír la voz de quien habla de fondo.

<p align="center"><a href="docs/assets/es/audio.png"><img src="docs/assets/es/audio.png" alt="El audio en inglés de Safari aparece transcrito junto a la traducción al español. Cada voz tiene su propio control de volumen." width="860"></a></p>

## Dictado

1. Pulsa el icono de fathertongue en la barra de menús y elige **Configuración inicial…**. Si ves **Activar el dictado**, activa la opción.
2. Pulsa **Configurar permisos…** junto a **Micrófono** para captar tu voz y junto a **Accesibilidad** para insertar texto en otras apps. Activa fathertongue en cada apartado de Ajustes del Sistema.
3. Elige **Dictado** en la barra lateral y pulsa **Probar dictado**. Di unas palabras y pulsa **Insertar texto** para verlas en el campo de prueba.
4. En otra app, coloca el cursor donde quieras escribir. **Mantén pulsada la tecla ⌘ derecha mientras hablas y suéltala** para insertar el texto. También puedes pulsarla una vez para empezar y otra para terminar. Pulsa Esc para cancelar.

<p align="center"><a href="docs/assets/es/dictation.png"><img src="docs/assets/es/dictation.png" alt="Campo de prueba del dictado y ajustes del atajo de teclado, el idioma de entrada y la revisión del texto" width="860"></a></p>

Para escribir en otro idioma, activa **Traducir e insertar** en la [ventana de dictado](docs/assets/es/hud.png) mientras hablas y elige el idioma. Guarda los nombres en el diccionario y las respuestas que sueles repetir en [Fragmentos de texto](docs/assets/en/snippets.png). Puedes importar y exportar ambas listas.

<a id="browser"></a>

## Traducir una página en Chrome

1. Deja abierta la app del Mac. Descarga [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip) y descomprime el ZIP. Guarda la carpeta `extension` en un lugar fijo, por ejemplo, en Documentos.
2. En Chrome 120 o posterior, abre `chrome://extensions`. Activa **Modo de desarrollador**, pulsa **Cargar descomprimida** y selecciona la carpeta `extension` que contiene `manifest.json`.
3. Fija la extensión a la barra de herramientas y abre **Ajustes → Conectar al Mac**. Si coinciden los dos códigos, pulsa **Permitir** en el Mac. La app inicia el servidor local automáticamente.
4. Vuelve a cargar la página y elige **Traducir esta página** en el [menú de la extensión](docs/assets/en/extension.png). Puedes leer el original junto a la traducción o sustituirlo por ella.

## Doblar un vídeo a partir de los subtítulos y volver a un pasaje

- **Doblar el vídeo.** Reproduce un vídeo en YouTube o X, activa los subtítulos y elige **Iniciar doblaje** en la extensión. El Mac traduce y lee los subtítulos a medida que aparecen. Para un vídeo local, elige **Abrir vídeo y subtítulos…** y selecciona el vídeo y su archivo SRT o WebVTT.
- **Guardar la traducción.** Antes de empezar, activa **Guardar el historial, los subtítulos y las traducciones de esta sesión en este Mac**. En el [Historial de reproducción](docs/assets/en/notes.png), marca una frase con una estrella para volver a ese instante. Cuando vuelvas a ver el vídeo, activa de nuevo la opción de guardar. Se reutilizará la traducción si coinciden el vídeo, el fragmento, el texto original, los idiomas y los ajustes de traducción.

[Subtítulos y notas de traducción](VIDEO_POLICY.md) · [Instalación y actualización de la extensión](fathertongue/extension/INSTALL.txt)

## Idiomas y datos

La app para Mac ofrece 32 idiomas de interfaz y la extensión, seis. Por defecto, siguen el idioma del sistema y del navegador, respectivamente. Elige como lengua materna el idioma en el que quieras leer las traducciones.

Empieza con el reconocimiento de voz y la traducción de macOS. Desde el **Catálogo de modelos** puedes instalar otros modelos y consultar las condiciones de uso de PLaMo, TranslateGemma y Supertonic 3. **Built with PLaMo.** [Condiciones de los modelos](MODEL_LICENSES.md)

El historial de dictado y el uso del texto de la pantalla como contexto están desactivados inicialmente. En cada sesión decides si quieres guardar las traducciones del vídeo. Las estadísticas de uso se recopilan en el Mac de forma predeterminada y puedes pausarlas o borrarlas. Si autorizas la traducción en la nube en la extensión, el servicio elegido recibe el texto que traduces. [Almacenamiento y eliminación de datos](PRIVACY.md) · [Seguridad y comunicación de problemas](SECURITY.md)

## Actualizar

Sal de fathertongue y sustituye la app de la carpeta Aplicaciones por la nueva versión. Abre **Configuración inicial**, comprueba los permisos de Micrófono y Accesibilidad y, si hace falta, pulsa **Configurar permisos…** para volver a concederlos. Para actualizar la extensión, sustituye la carpeta en la misma ubicación y vuelve a cargarla en `chrome://extensions`.

## Desarrollo y licencias

[Compilar desde el código fuente](BUILDING.md) · [Licencia MIT](LICENSE) · [Software incluido](THIRD_PARTY_NOTICES.md)
