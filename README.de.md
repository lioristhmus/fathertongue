# fathertongue

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · **Deutsch** · [Português](README.pt.md)

[Website](https://lioristhmus.github.io/fathertongue/de.html) · [Screenshots](SCREENSHOTS.md) · [Chrome-Erweiterung](#browser) · [Datenschutz](PRIVACY.md) · [Entwicklung](BUILDING.md)

**Entdecke mehr in deiner Sprache.**

Übersetze einen Absatz aus einem Artikel, hör dir ein Video auch ohne Untertitel in deiner Sprache an oder diktiere einen Gedanken direkt in deine Notizen. fathertongue ist eine kostenlose Open-Source-App für den Mac. Spracherkennung und Übersetzung laufen standardmäßig auf deinem Mac. Mit lokalen Sprachmodellen (LLMs) zahlst du weder pro Zeichen noch pro Minute.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Mac mit Apple Chip · ab macOS 26 · Kostenlos**

Unter **Einstellungen → Allgemein → Sprache der App-Oberfläche** kannst du aus 32 Sprachen wählen. Mit **Systemeinstellungen verwenden** übernimmt die App die Reihenfolge deiner bevorzugten Sprachen auf dem Mac. Die Sprache der Berechtigungsdialoge und des Menüs „Dienste“ legt macOS fest.

## Mac-App installieren

1. Lade [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip) herunter.
2. Öffne die ZIP-Datei im Finder per Doppelklick und ziehe `fathertongue.app` in den Ordner „Programme“.
3. Öffne fathertongue im Ordner „Programme“ und wähle unter **Einrichtung** deine Muttersprache.

### Wenn macOS den Entwickler nicht verifizieren kann

Diese Version hat eine Ad-hoc-Signatur. Prüfe, ob die ZIP-Datei aus dem Bereich „Releases“ dieses Repositorys stammt. Vergleiche ihre Prüfsumme mit dem Eintrag in [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) aus derselben Version.

1. Versuche einmal, die App zu öffnen. Gehe dann im Apple-Menü zu **Systemeinstellungen → Datenschutz & Sicherheit**.
2. Suche unter „Sicherheit“ nach fathertongue, klicke auf **Dennoch öffnen** und bestätige deine Identität auf dem Mac. Die Schaltfläche ist nach dem Öffnungsversuch etwa eine Stunde lang verfügbar. [Anleitung von Apple](https://support.apple.com/de-de/guide/mac-help/mh40616/mac)

Wenn macOS vor Schadsoftware oder einer beschädigten App warnt, brich den Vorgang ab und [lies die Hinweise von Apple](https://support.apple.com/de-de/102445).

## Textübersetzung

Wähle bei der [Einrichtung](docs/assets/en/setup.png) Deutsch als Muttersprache und Englisch als Ausgangssprache. Klicke auf **Laden…**, falls die App Sprachdaten benötigt. Wähle **Textübersetzung öffnen**. Klicke rechts auf **Beispiel anzeigen** oder füge links diesen Satz ein. Rechts erscheint die deutsche Übersetzung.

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/de/text.png"><img src="docs/assets/de/text.png" alt="Die Mac-App zeigt den englischen Text links und die deutsche Übersetzung rechts." width="860"></a></p>

In einer anderen App kannst du Text markieren und per Rechtsklick **Dienste → Mit fathertongue übersetzen** wählen. In fathertongue öffnest du die Textübersetzung mit ⌘T. Unter **Modelle vergleichen** siehst du beide Übersetzungen und wie lange jedes Modell dafür gebraucht hat.

Wenn du [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest) verwendest, lade das [fathertongue-Plugin](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip) herunter und entpacke es. Öffne `fathertongue.openclipext` per Doppelklick und wähle **Installieren**. Markiere einen Abschnitt und klicke im eingeblendeten Menü auf das Buchsymbol. Die Übersetzung öffnet sich in fathertongue.

### PLaMo und ChatGPT vergleichen (optional)

1. Öffne **Einstellungen → Externe Dienste** und wähle **Mit ChatGPT fortfahren**. Erlaube im Browser die Nutzung deines Abos und prüfe die Verbindung in der Mac-App.
2. Probiere zum Beispiel eine Übersetzung aus dem Englischen ins Japanische aus. Gib unter **Textübersetzung** einen englischen Text ein, wähle Japanisch als Zielsprache und aktiviere **Modelle vergleichen**. Wähle oben PLaMo und unten ein ChatGPT-Modell. PLaMo kannst du im **Modellkatalog** installieren.
3. Vergleiche die Texte und die Übersetzungsdauer. Wenn du ChatGPT auswählst, wird der bereits eingegebene Text an OpenAI gesendet. Änderungen sendest du mit **Mit ChatGPT übersetzen**. Dein Standardmodell bleibt lokal.

Die gekoppelte Erweiterung nutzt dieselbe Verbindung. Prüfe unter **Settings → Cloud translation**, welcher Dienst den Text erhält. Setze das Häkchen für die Zustimmung und speichere die Einstellungen. Wähle auf der Webseite ein Modell und starte die Übersetzung. Die automatische Seitenübersetzung läuft auf deinem Mac.

## Audioübersetzung

Du kannst dir Videos und Podcasts in deiner Sprache anhören, auch wenn es keine Untertitel gibt.

1. Öffne **Audioübersetzung** in der Seitenleiste. Wähle die App, die den Ton wiedergibt, sowie Ausgangs- und Zielsprache. Wenn du einen Browser verwendest, schalte die anderen Tabs stumm.
2. Klicke auf **Audioübersetzung starten** und erlaube die Aufnahme des Systemtons, wenn macOS dich darum bittet. Spiele das Video ab. Der Mac schreibt das Gesprochene mit und liest die Übersetzung vor.
3. Wechsle zwischen **Beides**, **Original** und **Übersetzung**. Ziehe den Regler **Originalton** nach links, wenn du die Stimme im Hintergrund leise hören möchtest.

<p align="center"><a href="docs/assets/de/audio.png"><img src="docs/assets/de/audio.png" alt="Neben der englischen Mitschrift aus Safari steht die deutsche Übersetzung. Die Lautstärke beider Stimmen lässt sich getrennt regeln." width="860"></a></p>

## Diktat

1. Klicke in der Menüleiste auf das Symbol von fathertongue und wähle **Einrichtung…**. Falls **Diktat aktivieren** angezeigt wird, schalte die Option ein.
2. Klicke bei **Mikrofon** und **Bedienungshilfen** jeweils auf **Berechtigungen einrichten…**. Aktiviere fathertongue in beiden Bereichen der Systemeinstellungen. Über das Mikrofon nimmt die App deine Stimme auf, über die Bedienungshilfen fügt sie Text in andere Apps ein.
3. Wähle **Diktat** in der Seitenleiste und klicke auf **Diktat testen**. Sag ein paar Worte und klicke auf **Text einfügen**. Dein Diktat erscheint im Testfeld.
4. Klicke in einer anderen App an die gewünschte Stelle. **Halte die rechte ⌘-Taste beim Sprechen gedrückt und lass sie zum Einfügen los.** Du kannst die Taste auch einmal zum Starten und ein zweites Mal zum Beenden antippen. Mit Esc brichst du ab.

<p align="center"><a href="docs/assets/de/dictation.png"><img src="docs/assets/de/dictation.png" alt="Testfeld für das Diktat mit Einstellungen für Kurzbefehl, Eingabesprache und Textkorrektur" width="860"></a></p>

Wenn du in einer anderen Sprache schreiben möchtest, aktiviere beim Sprechen im [Diktatfenster](docs/assets/de/hud.png) die Option **Übersetzen und einfügen** und wähle die Sprache. Speichere Eigennamen im Wörterbuch und häufig verwendete Formulierungen als [Textbausteine](docs/assets/en/snippets.png). Beide Listen kannst du importieren und exportieren.

<a id="browser"></a>

## Webseiten in Chrome übersetzen

Bei deutscher Browsersprache erscheint die Erweiterung standardmäßig auf Englisch. Die folgenden Schritte verwenden die englischen Bezeichnungen der Erweiterung.

1. Lass die Mac-App geöffnet. Lade [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip) herunter und entpacke die Datei. Lege den Ordner `extension` an einem festen Ort ab, zum Beispiel im Ordner „Dokumente“.
2. Öffne in Chrome ab Version 120 die Seite `chrome://extensions`. Aktiviere den **Entwicklermodus**, klicke auf **Entpackte Erweiterung laden** und wähle den Ordner `extension` mit der Datei `manifest.json`.
3. Pinne die Erweiterung an die Symbolleiste und wähle **Settings → Connect to Mac**. Stimmen die beiden Codes überein, klicke auf dem Mac auf **Erlauben**. Die Mac-App startet den lokalen Server automatisch.
4. Lade die Webseite neu und wähle im [Menü der Erweiterung](docs/assets/en/extension.png) **Translate this page**. Du kannst Original und Übersetzung nebeneinander lesen oder den Originaltext durch die Übersetzung ersetzen.

## Untertitel vorlesen lassen und Stellen wiederfinden

- **Untertitel übersetzen.** Spiele auf YouTube oder X ein Video ab, schalte die Untertitel ein und wähle in der Erweiterung **Start dubbing**. Der Mac übersetzt die Untertitel, sobald sie erscheinen, und liest die Übersetzung vor. Bei einem lokalen Video wählst du **Open video and subtitles…** und öffnest das Video zusammen mit der zugehörigen SRT- oder WebVTT-Datei.
- **Übersetzungen speichern.** Aktiviere vor dem Start die Option **Save this session’s viewing history, subtitles and translations on this Mac**. Markiere im [Wiedergabeverlauf](docs/assets/en/notes.png) einen Satz mit einem Stern, um zu dieser Stelle zurückzukehren. Aktiviere beim erneuten Ansehen wieder das Speichern. Stimmen Video, Abschnitt, Ausgangstext, Sprachen und Übersetzungseinstellungen überein, verwendet die App die gespeicherte Übersetzung.

[Untertitel und Übersetzungsnotizen](VIDEO_POLICY.md) · [Erweiterung einrichten und aktualisieren](fathertongue/extension/INSTALL.txt)

## Sprachen und Daten

Für die Oberfläche der Mac-App stehen 32 Sprachen zur Verfügung, für die Erweiterung sechs. Die App richtet sich zunächst nach der Systemsprache, die Erweiterung nach der Browsersprache. Wähle als Muttersprache die Sprache, in der du Übersetzungen lesen möchtest.

Probiere zuerst die Spracherkennung und Übersetzung von macOS aus. Im **Modellkatalog** findest du weitere Modelle und die Nutzungsbedingungen für PLaMo, TranslateGemma und Supertonic 3. **Built with PLaMo.** [Nutzungsbedingungen der Modelle](MODEL_LICENSES.md)

Der Diktatverlauf und die Verwendung von Bildschirmtext als Kontext sind anfangs ausgeschaltet. Bei jeder Wiedergabe entscheidest du, ob Übersetzungen gespeichert werden. Die Nutzungsstatistik ist standardmäßig aktiv und bleibt auf deinem Mac. Du kannst sie jederzeit anhalten oder löschen. Wenn du in der Erweiterung der Cloud-Übersetzung zustimmst, erhält der gewählte Dienst den zu übersetzenden Text. [Daten speichern und löschen](PRIVACY.md) · [Sicherheit und Meldung von Problemen](SECURITY.md)

## Aktualisieren

Beende fathertongue und ersetze die App im Ordner „Programme“ durch die neue Version. Prüfe unter **Einrichtung** die Berechtigungen für Mikrofon und Bedienungshilfen. Falls nötig, erteile sie mit **Berechtigungen einrichten…** erneut. Ersetze für ein Update der Erweiterung den Ordner am bisherigen Speicherort und lade die Erweiterung unter `chrome://extensions` neu.

## Entwicklung und Lizenzen

[Aus dem Quellcode erstellen](BUILDING.md) · [MIT-Lizenz](LICENSE) · [Mitgelieferte Software](THIRD_PARTY_NOTICES.md)
