# fathertongue

**English** · [日本語](README.ja.md) · [简体中文](README.zh.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português](README.pt.md)

[Website](https://lioristhmus.github.io/fathertongue/) · [Screenshots](SCREENSHOTS.md) · [Chrome extension](#browser) · [Privacy](PRIVACY.md) · [For developers](BUILDING.md)

**Explore in your own language.**

Translate a passage, listen to a video even when it has no captions, or dictate a thought into your notes. fathertongue is a free, open-source Mac app. By default, speech recognition and translation run on your Mac. With local language models (LLMs), there are no per-character or per-minute fees.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Apple silicon · macOS 26 or later · Free**

Choose from 32 display languages in **Settings → General → App Language**. **Match System Settings** follows the order of your preferred languages. macOS chooses the language for permission prompts and the Services menu.

## Install the Mac app

1. In this repository, open **Releases → 0.30.4 → Assets** and download [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip).
2. Double-click the ZIP in Finder. Drag `fathertongue.app` into Applications.
3. Double-click fathertongue in Applications. In Setup, choose your native language.

### If macOS asks you to verify the developer

The Mac app uses an ad hoc signature. If macOS blocks the first launch during developer verification, confirm you have an unmodified copy from this repository’s Releases page. Use [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) from the same release to check the ZIP.

1. After trying to open the app, go to Apple menu → System Settings → Privacy & Security.
2. Under Security, choose **Open** beside fathertongue, then **Open Anyway** and authenticate with your Mac login password. The button is available for about an hour after the launch attempt. [Apple’s instructions](https://support.apple.com/en-us/guide/mac-help/mh40616/mac)

For a damaged app or malware alert, stop and [check the warning with Apple](https://support.apple.com/en-us/102445).

## Text Translation

In [Setup](docs/assets/en/setup.png), choose English as your native language and Japanese as the source. Choose **Download…** if prompted. Click **Open Text Translation**. Choose **Show Example** on the right or paste this sentence on the left. Your translation appears on the right.

> 日の出の少し前に街の音を録音しました。

<p align="center"><a href="docs/assets/en/text.png"><img src="docs/assets/en/text.png" alt="Example of Japanese field notes alongside an English translation" width="860"></a></p>

You can also select text in another app and choose **Translate with fathertongue** from the Services menu. Press ⌘T in fathertongue to open Text Translation. Choose **Compare Models** to see two translations and how long each one took.

If you use [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest), unzip the [fathertongue plugin](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip), double-click `fathertongue.openclipext` and choose **Install**. Select a passage and click the book icon in the pop-up to see its translation in fathertongue.

### Compare PLaMo with ChatGPT

1. In fathertongue, open **Settings → External Services** and choose **Continue with ChatGPT**. Authorize plan usage in the browser and check that the Mac shows a connection.
2. In **Text Translation**, enter English text, choose Japanese as the target, and turn on **Compare Models**. Pick PLaMo in the upper pane and a ChatGPT model in the lower pane. You can install PLaMo in the model catalog.
3. Compare the translations and elapsed times. After changing the text, choose **Translate with ChatGPT** to send that version. Your default model stays local.

Your paired extension uses the same connection. Under **Cloud translation** in the extension settings, review where the text goes, check the consent box, and save. Choose a model and start translation on the page. Automatic translation uses local models.

## Audio Translation

Listen to a video or podcast in your language, even when the recording has no captions.

1. Open **Audio Translation** in the sidebar. Choose the app that plays the recording and set the source and target languages. Pause sound in other tabs if you use a browser.
2. Click **Start Audio Translation**. Allow system audio recording when prompted. Play your video. Your Mac transcribes the speech and reads the translation aloud.
3. Switch between **Both**, **Original** and **Translation**. Lower the original volume to keep the speaker’s voice in the background.

<p align="center"><a href="docs/assets/en/audio.png"><img src="docs/assets/en/audio.png" alt="Live Japanese speech and English translation with separate volume sliders" width="860"></a></p>

## Dictation

1. Open **Setup…** from the fathertongue menu bar icon. Turn on **Enable Dictation** if shown.
2. Click **Set Permissions…** beside **Microphone** to capture your voice and **Accessibility** to insert text in other apps. In System Settings, turn on fathertongue for each permission.
3. Choose **Dictation** in the sidebar. Click **Try Dictation**, say a few words, then click **Insert Text** to see them in the practice field.
4. In another app, click where you want to write. **Hold Right Command, speak and release** to insert your words. For hands-free input, tap once to start and again to finish. Press Esc to cancel.

<p align="center"><a href="docs/assets/en/dictation.png"><img src="docs/assets/en/dictation.png" alt="Dictation practice field, shortcut, input language and text cleanup" width="860"></a></p>

To write in another language, choose **Translate and Insert** in the [dictation window](docs/assets/en/hud.png) while speaking and pick the language. Save names in your dictionary and reusable messages as [snippets](docs/assets/en/snippets.png). Import or export either collection as a file.

<a id="browser"></a>

## Translate a page in Chrome

1. Leave the Mac app running. From the same release, download [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip). Extract it and keep the `extension` folder somewhere permanent, such as Documents.
2. In Chrome 120 or later, open `chrome://extensions`. Enable **Developer mode**, choose **Load unpacked** and select the `extension` folder containing `manifest.json`.
3. Pin the extension. Open **Settings → Connect to Mac**. When the two codes match, click **Allow** on your Mac. The app starts the local server for you.
4. Reload the page. Choose **Translate this page** in the [popup](docs/assets/en/extension.png). Read both languages side by side or replace the original on the page.

## Dub captions and revisit a passage

- **Dub captions.** On YouTube or X, play a video, turn on captions and choose **Start dubbing** in the extension. The Mac translates and reads captions as they appear. For a local video, choose **Open video and subtitles…** and select a video and its SRT or WebVTT file.
- **Save a translation.** Before starting, turn on saving for the session. In [Watch history](docs/assets/en/notes.png), star a line to return to its timestamp. Turn on saving again when you rewatch to reuse translations for matching video segments, source text, languages and translation settings.

[Captions and translation notes](VIDEO_POLICY.md) · [Extension setup and updates](fathertongue/extension/INSTALL.txt)

## Languages and data

The Mac app offers 32 interface languages and the extension offers six. Each follows your system or browser language by default. Set your native language to the one you want to read.

Start with the speech and translation tools in macOS. To try more models, open **Model Catalog**. Review the terms there for PLaMo, TranslateGemma and Supertonic 3. **Built with PLaMo.** [Model terms](MODEL_LICENSES.md)

Dictation history and screen context start off. Choose whether to save translations each time you watch. Local usage statistics start on. You can pause or clear them on your Mac. If you choose cloud translation in the extension and approve sharing, the provider receives the text you translate. [Privacy and deletion](PRIVACY.md) · [Security and reporting](SECURITY.md)

## Update

Quit fathertongue and replace the app in Applications with the new version. Open Setup and check Microphone and Accessibility. Use **Set Permissions…** to renew access when prompted. To update the extension, replace the folder in its original location, then reload it at `chrome://extensions`.

## Development and licensing

[Build from source](BUILDING.md) · [MIT license](LICENSE) · [Bundled software](THIRD_PARTY_NOTICES.md)
