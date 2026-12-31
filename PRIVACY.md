# Privacy controls

[日本語](PRIVACY.ja.md) · [First run](README.md) · [Video and caption handling](VIDEO_POLICY.md)

These defaults apply to a new 0.30.4 profile. Updates can preserve earlier settings and saved data. Turn off a feature to stop new entries. Use its delete controls to clear older ones.

## Mac app

| Feature | Data and defaults | Controls |
| --- | --- | --- |
| Text translation | The default macOS engine translates the text you type, paste or select. Allow microphone access when you want to dictate. | Clear the input in the translation window. Copied text can remain on the clipboard. |
| Dictation | The microphone captures speech. Accessibility lets the app insert text into another app. Dictation history keeps text and related metadata only. | Review Microphone and Accessibility in macOS System Settings. |
| Keep last dictation | On. The last result stays in memory for copying or reinserting. | Turn off Keep last dictation to discard the temporary result. |
| Dictation history | Off. When enabled, up to 100 recent entries on your Mac include the recognized text, final text, app, date and language. | In Dictation History, delete one entry or choose Delete All. |
| Screen context | Off. If enabled, the app reads the display containing the target app once at the start of dictation. Visible text from other windows can inform rewriting. The reference image and its text are temporary. | Screen recording permission is required. Keep this feature off when sensitive information is visible. Words from the screen may appear in the final text. |
| Dictionary, learning and snippets | Correction detection, automatic application and periodic analysis start off. Vocabulary and learned corrections are separate from history. | Delete entries or use Reset learning. Review exported files before sharing. |
| App audio translation | Uses the selected app’s playback. A browser can include other tabs. For video notes, choose caption dubbing. | Check the source and stop audio translation when done. |
| Usage statistics | On. Local daily aggregates exclude text, audio and URLs. | Disable recording or clear the totals under Usage statistics. This leaves the speech cache and dictionaries intact. |

Destination apps, clipboard managers, sync services and backups have their own retention settings. Removing the app can leave local dictionaries, history and downloaded models in place.

## When you choose ChatGPT

- Connect, switch accounts and sign out in **Settings → External Services** on your Mac. Credentials live in a user-only file on the Mac. Paired extensions receive service status and a model list. Signing out stops use on both the Mac and paired extensions. The account registration is kept for reconnection.
- In Text Translation, choosing a ChatGPT model with text present or pressing the translation button sends the source text, language pair and translation instructions to OpenAI. Edits stay on your Mac until you request another translation.
- When you choose ChatGPT for dictation cleanup, each applicable dictation sends the final text, language and editing instructions after you stop. Speech recognition, screen context, dictionary learning and dubbing run locally.
- Requests use your plan allowance or credits. [Manage ChatGPT usage](https://chatgpt.com/settings/usage).

## Browser extension

- The extension connects to the Mac app’s local server at `127.0.0.1:49321`. Only approve a connection you started and check both codes. **Unpair the extension** clears this browser profile’s connection token and consent to send text. Manage server registrations and cloud credentials separately.
- Automatic page translation and external text sharing start off in new profiles. Grant automatic site access only where needed. Choosing a cloud engine and allowing sharing can send page or selected text to an external provider. Account and usage records are subject to the provider’s terms.
- Caption dubbing sends the current caption and playback state to the Mac. Site dubbing uses at most one visible caption at a time. For local video and subtitle files, the extension parses the supplied subtitle file and reads ahead. The video and its path stay in the browser.
- **Saving video notes starts off every session.** If you opt in, the local database records video identifiers, watched intervals, source text, translations and related metadata. Deleting one video or all records in Watch history also deletes the associated bookmarks. Clear older synthesized audio separately in Usage statistics under Audio cache.
- Browser and site viewing histories are independent. See [what is stored and reused](VIDEO_POLICY.md).

## Connections and models

Language data, software dependencies and [optional models](MODEL_LICENSES.md) may require network downloads from their providers. Shared caches or models installed by another app can be used in some configurations. Removing shared files can affect other apps. The static site uses bundled images and system fonts.
