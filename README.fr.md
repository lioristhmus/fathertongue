# fathertongue

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Français** · [Deutsch](README.de.md) · [Português](README.pt.md)

[Site web](https://lioristhmus.github.io/fathertongue/fr.html) · [Captures d’écran](SCREENSHOTS.md) · [Extension Chrome](#browser) · [Confidentialité](PRIVACY.md) · [Développement](BUILDING.md)

**Explorez dans votre langue.**

Traduisez un passage d’un article, écoutez une vidéo dans votre langue même sans sous-titres ou dictez une idée dans vos notes. fathertongue est une app Mac gratuite et open source. Par défaut, la reconnaissance vocale et la traduction s’effectuent sur votre Mac. Avec les modèles de langue locaux (LLM), vous ne payez ni au caractère ni à la minute.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Mac avec puce Apple · macOS 26 ou ultérieur · Gratuit**

Dans **Réglages → Général → Langue de l’interface**, vous avez le choix entre 32 langues. L’option **Suivre les réglages du système** respecte l’ordre de vos langues préférées sur le Mac. macOS détermine la langue des demandes d’autorisation et du menu Services.

## Installer l’app sur Mac

1. Téléchargez [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip).
2. Dans le Finder, double-cliquez sur le fichier ZIP, puis faites glisser `fathertongue.app` dans le dossier Applications.
3. Ouvrez fathertongue depuis le dossier Applications et choisissez votre langue maternelle dans **Configuration initiale**.

### Si macOS vous demande de vérifier l’identité du développeur

Cette version utilise une signature ad hoc. Assurez-vous que le fichier ZIP provient de la rubrique Releases de ce dépôt et vérifiez son intégrité à l’aide du fichier [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) de la même version.

1. Après avoir tenté d’ouvrir l’app, allez dans le menu Pomme → **Réglages Système → Confidentialité et sécurité**.
2. Dans la rubrique Sécurité, repérez fathertongue, cliquez sur **Ouvrir quand même**, puis confirmez votre identité sur le Mac. Ce bouton reste disponible environ une heure après la tentative d’ouverture. [Consulter les instructions d’Apple](https://support.apple.com/fr-fr/guide/mac-help/mh40616/mac)

Si macOS signale une app endommagée ou un logiciel malveillant, interrompez l’ouverture et [consultez les explications d’Apple](https://support.apple.com/fr-fr/102445).

## Traduction de texte

Dans [Configuration initiale](docs/assets/en/setup.png), choisissez le français comme langue maternelle et l’anglais comme langue source. Si le bouton **Télécharger…** apparaît, cliquez dessus pour obtenir les données linguistiques. Cliquez sur **Ouvrir la traduction de texte**, puis sur **Afficher un exemple** à droite. Vous pouvez aussi coller la phrase suivante à gauche pour lire sa traduction à droite.

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/fr/text.png"><img src="docs/assets/fr/text.png" alt="L’app Mac affiche le texte anglais à gauche et sa traduction française à droite." width="860"></a></p>

Dans une autre app, sélectionnez un passage, faites un clic droit et choisissez **Services → Traduire avec fathertongue**. Dans fathertongue, le raccourci ⌘T ouvre la traduction de texte. Cliquez sur **Comparer les modèles** pour voir les deux traductions et le temps nécessaire pour chacune.

Si vous utilisez [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest), téléchargez et décompressez le [module fathertongue](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip). Double-cliquez sur `fathertongue.openclipext` et choisissez **Installer**. Sélectionnez un passage, puis cliquez sur l’icône en forme de livre dans le menu contextuel pour lire la traduction dans fathertongue.

### Comparer PLaMo et ChatGPT (facultatif)

1. Dans **Réglages → Services externes**, choisissez **Continuer avec ChatGPT**. Autorisez l’utilisation de votre forfait dans le navigateur, puis vérifiez la connexion dans l’app Mac.
2. Pour essayer une traduction de l’anglais vers le japonais, saisissez un texte en anglais dans **Traduction de texte**, choisissez le japonais comme langue cible et activez **Comparer les modèles**. Sélectionnez PLaMo en haut et un modèle ChatGPT en bas. PLaMo est disponible dans le **Catalogue de modèles**.
3. Comparez les traductions et les temps de traitement. Si vous avez déjà saisi du texte au moment de choisir ChatGPT, ce texte est envoyé à OpenAI. Après une modification, cliquez sur **Traduire avec ChatGPT** pour envoyer la nouvelle version. Le modèle par défaut reste local.

L’extension associée utilise la même connexion. Dans **Réglages → Traduction en ligne**, vérifiez le destinataire du texte, cochez la case de consentement et enregistrez vos réglages. Sur la page, choisissez le modèle et lancez la traduction. La traduction automatique des pages s’effectue sur votre Mac.

## Traduction audio

Écoutez une vidéo ou un podcast dans votre langue, même si l’enregistrement ne comporte pas de sous-titres.

1. Dans la barre latérale, ouvrez **Traduction audio**. Choisissez l’app qui diffuse le son ainsi que les langues source et cible. Si vous utilisez un navigateur, coupez le son des autres onglets.
2. Cliquez sur **Démarrer la traduction audio** et autorisez l’enregistrement du son du système lorsque macOS vous le demande. Lancez la vidéo. Le Mac transcrit les paroles et lit la traduction à voix haute.
3. Choisissez **Les deux**, **Original** ou **Traduction**. Baissez le volume de **Son d’origine** pour garder la voix de la personne en arrière-plan.

<p align="center"><a href="docs/assets/fr/audio.png"><img src="docs/assets/fr/audio.png" alt="L’app affiche la transcription en anglais de l’audio de Safari et sa traduction en français. Le volume de chaque voix se règle séparément." width="860"></a></p>

## Dictée

1. Cliquez sur l’icône de fathertongue dans la barre des menus et choisissez **Configuration initiale…**. Si l’option **Activer la dictée** s’affiche, activez-la.
2. Cliquez sur **Configurer les autorisations…** à côté de **Micro** pour capter votre voix et d’**Accessibilité** pour insérer du texte dans d’autres apps. Dans les Réglages Système, activez fathertongue pour chaque autorisation.
3. Dans la barre latérale, ouvrez **Dictée**. Cliquez sur **Essayer la dictée**, dites quelques mots, puis cliquez sur **Insérer le texte** pour les voir dans le champ d’essai.
4. Dans une autre app, placez le curseur là où vous voulez écrire. **Maintenez la touche ⌘ droite enfoncée pendant que vous parlez, puis relâchez-la** pour insérer le texte. Vous pouvez aussi appuyer une fois pour commencer, puis une seconde fois pour terminer. Appuyez sur Échap pour annuler.

<p align="center"><a href="docs/assets/fr/dictation.png"><img src="docs/assets/fr/dictation.png" alt="Champ d’essai de la dictée et réglages du raccourci, de la langue de saisie et de la correction du texte" width="860"></a></p>

Pour écrire dans une autre langue, activez **Traduire et insérer** dans la [fenêtre de dictée](docs/assets/fr/hud.png) pendant que vous parlez, puis choisissez la langue. Ajoutez les noms propres au dictionnaire et enregistrez vos formules habituelles dans [Blocs de texte](docs/assets/en/snippets.png). Vous pouvez importer et exporter les deux listes.

<a id="browser"></a>

## Traduire une page dans Chrome

1. Laissez l’app Mac ouverte. Téléchargez [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip) et décompressez le fichier. Placez le dossier `extension` à un emplacement permanent, par exemple dans Documents.
2. Dans Chrome 120 ou une version ultérieure, ouvrez `chrome://extensions`. Activez le **Mode développeur**, cliquez sur **Charger l’extension non empaquetée** et sélectionnez le dossier `extension` qui contient `manifest.json`.
3. Épinglez l’extension dans la barre d’outils, puis choisissez **Réglages → Connecter au Mac**. Si les deux codes correspondent, cliquez sur **Autoriser** sur le Mac. L’app démarre automatiquement le serveur local.
4. Actualisez la page. Choisissez **Traduire cette page** dans le [menu de l’extension](docs/assets/en/extension.png). Vous pouvez afficher la traduction à côté du texte d’origine ou à sa place.

## Doubler une vidéo à partir des sous-titres et retrouver un passage

- **Doublage.** Lancez une vidéo sur YouTube ou X, activez les sous-titres et choisissez **Démarrer le doublage** dans l’extension. Le Mac traduit les sous-titres et les lit à mesure qu’ils apparaissent. Pour une vidéo sur votre Mac, choisissez **Ouvrir une vidéo et ses sous-titres…** et sélectionnez la vidéo et son fichier SRT ou WebVTT.
- **Enregistrement.** Avant de commencer, cochez **Enregistrer l’historique, les sous-titres et les traductions de cette séance sur ce Mac**. Dans l’[Historique de visionnage](docs/assets/en/notes.png), ajoutez une étoile à une phrase pour revenir au moment correspondant. Lors du prochain visionnage, réactivez l’enregistrement. L’app réutilise la traduction si la vidéo, le passage, le texte source, les langues et les réglages de traduction correspondent.

[Sous-titres et notes de traduction](VIDEO_POLICY.md) · [Installation et mise à jour de l’extension](fathertongue/extension/INSTALL.txt)

## Langues et données

L’app Mac propose 32 langues d’interface et l’extension en propose six. Par défaut, elles suivent respectivement la langue du système et celle du navigateur. Indiquez comme langue maternelle celle dans laquelle vous souhaitez lire les traductions.

Commencez par la reconnaissance vocale et la traduction intégrées à macOS. Le **Catalogue de modèles** vous permet d’installer d’autres modèles et de consulter les conditions d’utilisation de PLaMo, TranslateGemma et Supertonic 3. **Built with PLaMo.** [Conditions d’utilisation des modèles](MODEL_LICENSES.md)

L’historique de dictée et l’utilisation du texte à l’écran comme contexte sont désactivés par défaut. À chaque visionnage, vous décidez de conserver ou non les traductions. Les statistiques d’utilisation sont activées par défaut et restent sur le Mac. Vous pouvez les suspendre ou les effacer à tout moment. Si vous autorisez la traduction en ligne dans l’extension, le service choisi reçoit le texte à traduire. [Stockage et suppression des données](PRIVACY.md) · [Sécurité et signalement](SECURITY.md)

## Mettre à jour

Quittez fathertongue et remplacez l’app dans Applications par la nouvelle version. Ouvrez **Configuration initiale** et vérifiez les autorisations **Micro** et **Accessibilité**. Si le bouton **Configurer les autorisations…** s’affiche, accordez-les de nouveau. Pour mettre à jour l’extension, remplacez son dossier au même endroit et rechargez-la dans `chrome://extensions`.

## Développement et licences

[Compiler à partir du code source](BUILDING.md) · [Licence MIT](LICENSE) · [Logiciels inclus](THIRD_PARTY_NOTICES.md)
