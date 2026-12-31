# Model licenses / モデル別の利用条件

**fathertongue 0.30.4 · 2026-12-28 · 24 repository revisions**

The [MIT license](LICENSE) covers original project code. Use the Mac model catalog to download additional models directly from their providers. This inventory links each reviewed version to the provider’s terms, including the original model and conversion where applicable. Check the applicable terms for your intended use, redistribution or hosting.

**日本語**　追加モデルはMacの「モデルカタログ」から取得します。表のリンクで対象の版と変換元を確認できます。以下の3系統は、以前に取得したモデルも含め、カタログで利用条件を確認してから有効にします。

- **PLaMo 3 Translate**　Built with PLaMo。公開ソース製品には[第4条の通常の提供条件](ModelTerms/PLaMo-ja.txt)が適用されます。業務・製品開発などでのモデル利用は、無料配布でも商業目的に入る場合があります。商業目的でコミュニティライセンスを使うには、PFNへの事前登録と、ユーザーまたは関係会社の直近事業年度の収入・売上が10億円を超えないことが条件です。条件外の商用利用は別契約が必要です。翻訳文を書籍・論文等の全部または実質的な部分として公表する場合は、PLaMoを使った旨を明示してください。学習・データ提供にも条件があります。
- **TranslateGemma**　[Googleの規約](https://gemma.ai/resources/terms/)と[禁止事項](https://gemma.ai/resources/prohibited-use/)を確認し、原版の配布ページで必要な同意手続きを済ませてください。その後、Macのカタログでも利用条件を確認します。
- **Supertonic 3**　[Open RAIL-Mと付録A](ModelTerms/Supertonic-3.txt)が適用されます。AI合成音声であることを明示し、本人の同意を得ていないなりすまし等の禁止事項を守ってください。推論用ソフトとモデルでライセンスが異なります。

## How the catalog works / カタログの扱い

- **17 entries** use MIT, Apache-2.0 or BSD-3-Clause. Follow the snapshot link for the exact version. When redistributing model files, check both the original and conversion and preserve the applicable licenses, notices, attribution and change statements.
- **Seven entries** across the three families below use a local confirmation for each repository, revision and terms version, including previously downloaded or shared copies and automatic routing. The record in `~/Library/Application Support/fathertongue/Model Agreements/` contains those three identifiers. Complete any signup, commercial registration or publisher acceptance separately with the provider.
- When you register a suggestion, the app resolves the current repository revision and checks technical compatibility. For a URL or revision marked **unreviewed**, review the original model, conversion and access requirements with the publisher before downloading.
- When terms change, update the agreement version and review the table. Run `python3 fathertongue-app/scripts/check-model-licenses.py` from the source root to check the catalog, terms, installers and browser connection against these versions. Compare the results with current publisher terms.

## Additional terms

**PLaMo** · Built with PLaMo. The [Japanese](ModelTerms/PLaMo-ja.txt) and [English](ModelTerms/PLaMo-en.txt) texts dated 17 November 2026 match the three PFN conversions and their base models. See [PFN](https://plamo.preferredai.jp/info/plamo-community-license-en), in particular Articles 1–5. Business, internal and product-development uses can be commercial even when the software is free. Commercial use under this agreement requires prior registration and compliance with the JPY 1 billion revenue limit for the user and affiliates. Otherwise obtain a separate commercial license. Use the regular distribution conditions in Article 4 for public source projects. A provider of the model must give recipients the agreement, require compliance, show the attribution and observe the naming and other applicable conditions. Disclose PLaMo when publishing a translation as all or a substantial part of a long-form work. Training and dataset reuse carry separate obligations.

**TranslateGemma** · The [Gemma Terms of Use](https://gemma.ai/resources/terms/) of 1 April 2026 explicitly list TranslateGemma. The [Prohibited Use Policy](https://gemma.ai/resources/prohibited-use/) applies. Follow Google's access process for the corresponding original on Hugging Face before using a conversion. Then confirm the terms in the Mac catalog. The [notice](ModelTerms/Notice.txt) is provided for reference. Section 3.1 also requires a copy of the agreement, enforceable use restrictions and applicable modification notices if you distribute Gemma or its derivatives. Check the hosted-service provisions before hosting.

**Supertonic 3** · The [BigScience Open RAIL-M license](ModelTerms/Supertonic-3.txt) of 18 August 2022 covers both reviewed weight sets, including the archive. The [Python runtime](https://pypi.org/project/supertonic/1.3.1/) has a separate MIT license. Identify the voice as AI-generated, including when sharing output. Read Attachment A for prohibited uses, including impersonation without consent and medical advice. Sections 4–5 require restrictions to be passed on in enforceable terms for model distribution, together with a license copy, notices and applicable change statements.

## Reviewed downloads

Each snapshot link contains the full commit. A row may cover several files or selection contexts. Model card labels belong to the indicated snapshot only.

### Speech recognition / 音声認識

| Model and use | Reviewed snapshot | Declared terms | Source and other evidence |
|---|---|---|---|
| BELLE Whisper Turbo · Chinese | [BELLE-2/Belle-whisper-large-v3-turbo-zh-ggml · 0a7f5739](https://huggingface.co/BELLE-2/Belle-whisper-large-v3-turbo-zh-ggml/tree/0a7f57392b773254eb60da8e49c7c683af369625) | Apache-2.0 | [BELLE-2/Belle-whisper-large-v3-turbo-zh](https://huggingface.co/BELLE-2/Belle-whisper-large-v3-turbo-zh/tree/7bfc7e7f88e002b7cce90567a532a10a5e8e55a1) |
| BuzzASR Q5 · Korean | [wavu/buzzasr-korean-ggml · fa357cc2](https://huggingface.co/wavu/buzzasr-korean-ggml/tree/fa357cc2a65ffbc78170bcfefec0d09438d2e957) | MIT | [BuzzASR/korean](https://huggingface.co/BuzzASR/korean/tree/ee4634aaaf3d5d0cf26c5e59e676b83bb0aa2d4d) |
| Haas-ja-v1.5 · FP16 · Japanese | [third-intelligence/Haas-ja-v1.5-CoreML · d94a9ea2](https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/tree/d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061) | Apache-2.0 | [third-intelligence/Haas-ja-v1.5](https://huggingface.co/third-intelligence/Haas-ja-v1.5/tree/47249ad0723ee1c8863f5c992325f7e83c69c6d0) |
| KB-Whisper Small Q5 · Swedish | [KBLab/kb-whisper-small · 3564d61a](https://huggingface.co/KBLab/kb-whisper-small/tree/3564d61a42fc210ceaa55a22a96dd64478959c78) | Apache-2.0 | [openai/whisper-small](https://huggingface.co/openai/whisper-small/tree/973afd24965f72e36ca33b3055d56a652f456b4d) |
| PhoWhisper Small Q5 · Vietnamese | [nhgpv11/PhoWhisper-ggml · fad94929](https://huggingface.co/nhgpv11/PhoWhisper-ggml/tree/fad94929a735f5ffc4cea919fe658cb5b2893942) | BSD-3-Clause | [vinai/PhoWhisper-small](https://huggingface.co/vinai/PhoWhisper-small/tree/a86b604c346caf7148c37512eafe783a16420adb) · [license](https://huggingface.co/nhgpv11/PhoWhisper-ggml/blob/fad94929a735f5ffc4cea919fe658cb5b2893942/LICENSE) |
| Whisper Base · French | [wabisabisocial/whisper-base-french-ggml · ed0b3768](https://huggingface.co/wabisabisocial/whisper-base-french-ggml/tree/ed0b376843e5c11a7bf70a8d71499776759cbc64) | Apache-2.0 | [qanastek/whisper-base-french-cased](https://huggingface.co/qanastek/whisper-base-french-cased/tree/a36e7d0ae15c2ac0246ce06b6741427710d25578) |
| Whisper Small Q5 · Italian | [LocalAI-io/whisper-small-it-multi-ggml · b8beb1e1](https://huggingface.co/LocalAI-io/whisper-small-it-multi-ggml/tree/b8beb1e10f9d9acbbd81c06da0e19b93cf248888) | MIT | [LocalAI-io/whisper-small-it-multi](https://huggingface.co/LocalAI-io/whisper-small-it-multi/tree/27b7791cedad737dd90d34f99bdac49124742314) |
| Whisper Turbo Q5 · German | [cstr/whisper-large-v3-turbo-german-ggml · d9431a78](https://huggingface.co/cstr/whisper-large-v3-turbo-german-ggml/tree/d9431a78952938533dc46e75395a9b0b7237fa69) | Apache-2.0 | [primeline/whisper-large-v3-turbo-german](https://huggingface.co/primeline/whisper-large-v3-turbo-german/tree/9e7012dad9247f07553aac8a99c4d50ad7c3d36d) · [primeline/whisper-large-v3-german](https://huggingface.co/primeline/whisper-large-v3-german/tree/361f11341446497fa2acf351bf63780060922a16) |
| Whisper Turbo · Spanish | [Sendery/whisper-large-v3-turbo-es-ggml · 5c2ba1a8](https://huggingface.co/Sendery/whisper-large-v3-turbo-es-ggml/tree/5c2ba1a89259ddcd94c9d029938e08a7b04e84b3) | MIT | [adriszmar/whisper-large-v3-turbo-es](https://huggingface.co/adriszmar/whisper-large-v3-turbo-es/tree/b32b7042f31dbf695857e3a81037a43b97f1eee1) |
| Whisper · 15 files¹ | [ggerganov/whisper.cpp · 5359861c](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1) | MIT | [OpenAI](https://github.com/openai/whisper#license) |

¹ Standard Whisper files include Tiny, Base, Small, Small English, Medium, Large v3, Large v3 Turbo and Turbo Q5. English Base Q5 and six extra choices (Tiny Q5, Base Q5, Small Q5, Medium Q5, Turbo Q8 and Large v3 Q5) share that repository. The GGML card and [original OpenAI distribution](https://github.com/openai/whisper#license) identify MIT. Some Transformers cards, including [Base](https://huggingface.co/openai/whisper-base/tree/e37978b90ca9030d5170a5c07aadb050351a65bb), indicate Apache-2.0. Follow the license for the specific format and revision you use, including any existing copy shared with another app.

The German conversion names two upstreams with the same declared license. For Chinese we checked the BELLE project cited by the conversion, as the card's base-model identifier is inconsistent. French and Italian rows also show the underlying fine-tunes. For a new distribution of any of these weights, resolve any provenance questions with the publishers. [HaasCoreML Swift code](THIRD_PARTY_NOTICES.md) is bundled separately with its Apache license.

### Translation / 翻訳

| Model and use | Reviewed snapshot | Declared terms | Source and other evidence |
|---|---|---|---|
| PLaMo 3 Translate 0.8B | [pfnet/plamo-3-translate-0.8b-MLX-4bit · 1e424307](https://huggingface.co/pfnet/plamo-3-translate-0.8b-MLX-4bit/tree/1e4243070fec9e40810240f894b60a86c792fc10) | PLaMo Community License | [pfnet/plamo-3-translate-0.8b](https://huggingface.co/pfnet/plamo-3-translate-0.8b/tree/81cf269eda669a128657aae7337fe6518eda772a) · [JA](https://huggingface.co/pfnet/plamo-3-translate-0.8b-MLX-4bit/blob/1e4243070fec9e40810240f894b60a86c792fc10/LICENSE/ja) |
| PLaMo 3 Translate 2B | [pfnet/plamo-3-translate-2b-MLX-4bit · b37bcfc2](https://huggingface.co/pfnet/plamo-3-translate-2b-MLX-4bit/tree/b37bcfc26711a619f4e58abafc77262a8425483c) | PLaMo Community License | [pfnet/plamo-3-translate-2b](https://huggingface.co/pfnet/plamo-3-translate-2b/tree/e0a6fc1aa46e5ce72de7ec670a418b189deacd38) · [JA](https://huggingface.co/pfnet/plamo-3-translate-2b-MLX-4bit/blob/b37bcfc26711a619f4e58abafc77262a8425483c/LICENSE/ja) |
| PLaMo 3 Translate 8B | [pfnet/plamo-3-translate-8b-MLX-4bit · 79cbecfb](https://huggingface.co/pfnet/plamo-3-translate-8b-MLX-4bit/tree/79cbecfbceadb4b330b7e54a73f9a068cfa4e7ba) | PLaMo Community License | [pfnet/plamo-3-translate-8b](https://huggingface.co/pfnet/plamo-3-translate-8b/tree/b9cbd27457f21d0097a073e451df41964f6500d3) · [JA](https://huggingface.co/pfnet/plamo-3-translate-8b-MLX-4bit/blob/79cbecfbceadb4b330b7e54a73f9a068cfa4e7ba/LICENSE/ja) |
| TranslateGemma 12B | [mlx-community/translategemma-12b-it-4bit · f3dcfd54](https://huggingface.co/mlx-community/translategemma-12b-it-4bit/tree/f3dcfd54df14672fbcf0731086fb47a797a943ae) | Gemma Terms of Use | [google/translategemma-12b-it](https://huggingface.co/google/translategemma-12b-it/tree/d1b225e1caa17f1ddc7e62065d8637d0923f34e2) |
| TranslateGemma 4B | [mlx-community/translategemma-4b-it-4bit · 5788ec08](https://huggingface.co/mlx-community/translategemma-4b-it-4bit/tree/5788ec08c047f3f2e17808101b8d9566ac930d58) | Gemma Terms of Use | [google/translategemma-4b-it](https://huggingface.co/google/translategemma-4b-it/tree/10042cb0e6e7fdce748996a71dc3dc432a4e0c89) |

### Text editing, translation and routing / 文章整形・翻訳・分類

| Model and use | Reviewed snapshot | Declared terms | Source and other evidence |
|---|---|---|---|
| Laya Multilingual · routing only | [aac6fef/laya-multilingual-mlx · f2b4faf5](https://huggingface.co/aac6fef/laya-multilingual-mlx/tree/f2b4faf51023039425946074e2cf1361d2db11d5) | Apache-2.0 | [convaiinnovations/laya-multilingual](https://huggingface.co/convaiinnovations/laya-multilingual/tree/d271d5625fc09acfb6e28398584275fdbec9134f) · [license](https://huggingface.co/aac6fef/laya-multilingual-mlx/blob/f2b4faf51023039425946074e2cf1361d2db11d5/LICENSE) · [NOTICE](https://huggingface.co/aac6fef/laya-multilingual-mlx/blob/f2b4faf51023039425946074e2cf1361d2db11d5/NOTICE) |
| Qwen3 4B Instruct · editing, translation | [mlx-community/Qwen3-4B-Instruct-2507-4bit · 50d42775](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit/tree/50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b) | Apache-2.0 | [Qwen/Qwen3-4B-Instruct-2507](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507/tree/cdbee75f17c01a7cc42f958dc650907174af0554) |
| Qwen3.5 0.8B Base · translation, routing | [mlx-community/Qwen3.5-0.8B-4bit · da28692b](https://huggingface.co/mlx-community/Qwen3.5-0.8B-4bit/tree/da28692b5f139cb0ec58a356b437486b7dac7462) | Apache-2.0 | [Qwen/Qwen3.5-0.8B-Base](https://huggingface.co/Qwen/Qwen3.5-0.8B-Base/tree/dc7cdfe2ee4154fa7e30f5b51ca41bfa40174e68) |
| Qwen3.5 0.8B · editing | [mlx-community/Qwen3.5-0.8B-MLX-4bit · 5d894f8c](https://huggingface.co/mlx-community/Qwen3.5-0.8B-MLX-4bit/tree/5d894f8cc4ef3e6c88537bf3746ed262f549da6a) | Apache-2.0 | [Qwen/Qwen3.5-0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B/tree/2fc06364715b967f1860aea9cf38778875588b17) |
| Qwen3.5 2B · editing, translation, routing | [mlx-community/Qwen3.5-2B-MLX-4bit · 93760be4](https://huggingface.co/mlx-community/Qwen3.5-2B-MLX-4bit/tree/93760be4f1f69842a46bc13dbdc0f19e291392a3) | Apache-2.0 | [Qwen/Qwen3.5-2B](https://huggingface.co/Qwen/Qwen3.5-2B/tree/15852e8c16360a2fea060d615a32b45270f8a8fc) |
| Qwen3.5 4B · editing, translation | [mlx-community/Qwen3.5-4B-MLX-4bit · 32f3e8ec](https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit/tree/32f3e8ecf65426fc3306969496342d504bfa13f3) | Apache-2.0 | [Qwen/Qwen3.5-4B](https://huggingface.co/Qwen/Qwen3.5-4B/tree/851bf6e806efd8d0a36b00ddf55e13ccb7b8cd0a) |
| Qwen3.5 9B · editing | [mlx-community/Qwen3.5-9B-MLX-4bit · 938d8919](https://huggingface.co/mlx-community/Qwen3.5-9B-MLX-4bit/tree/938d8919941c6e7efd3c7150eff7fe9d12afa631) | Apache-2.0 | [Qwen/Qwen3.5-9B](https://huggingface.co/Qwen/Qwen3.5-9B/tree/c202236235762e1c871ad0ccb60c8ee5ba337b9a) |

### Speech synthesis / 読み上げ

| Model and use | Reviewed snapshot | Declared terms | Source and other evidence |
|---|---|---|---|
| Supertonic 3 · archive | [supertone-oss-archive/supertonic-3 · aafc6e32](https://huggingface.co/supertone-oss-archive/supertonic-3/tree/aafc6e32416a594460b32413efc49d7fe4ce6d46) | Open RAIL-M | [Supertone](https://huggingface.co/Supertone/supertonic-3/blob/3cadd1ee6394adea1bd021217a0e650ede09a323/LICENSE) |
| Supertonic 3 · standard | [Supertone/supertonic-3 · 3cadd1ee](https://huggingface.co/Supertone/supertonic-3/tree/3cadd1ee6394adea1bd021217a0e650ede09a323) | Open RAIL-M | [Attachment A](https://huggingface.co/Supertone/supertonic-3/blob/3cadd1ee6394adea1bd021217a0e650ede09a323/LICENSE) |

## System assets and connected services

| Feature | Source and limits |
|---|---|
| Apple Speech, Translation and system voices | macOS manages the assets. See the [Apple software licenses](https://www.apple.com/legal/sla/) and [macOS Tahoe 26, §2F](https://www.apple.com/legal/sla/docs/macOSTahoe.pdf) for system voice use and personal, noncommercial creation. Confirm rights for publication or commercial use before sharing a recording. |
| Apple Intelligence | Optional Foundation Models processing depends on system availability and [Apple's acceptable use requirements](https://developer.apple.com/support/terms/acceptable-use-requirements-for-the-foundation-models-framework/). |
| OpenAI and ChatGPT | Optional remote services only. The bridge has API identifiers `gpt-6-luna` and `gpt-6.1-sol` and a dynamic account-specific plan catalog. Availability, fees, quotas, permission to send the input and the user's [terms](https://openai.com/policies/terms-of-use/) or [services agreement](https://openai.com/policies/services-agreement/) apply. See [Sign in with ChatGPT for open-source apps](https://developers.openai.com/siwc/token-sharing-open-source). Use the account and credits provided by your plan. |

Runtime packages installed on demand are separate from model rights. Examples include [mlx-lm](https://pypi.org/project/mlx-lm/0.32.2/) (MIT), [numba](https://pypi.org/project/numba/0.68.1/) (BSD), [onnxruntime](https://pypi.org/project/onnxruntime/1.27.0/) (MIT) and [laya-mlx](https://pypi.org/project/laya-mlx/0.12.0/) (Apache-2.0). Consult [third-party notices](THIRD_PARTY_NOTICES.md) for software distributed with the source, browser extension or locally built app. Reassess each component before adding a mirror, model bundle, public inference endpoint or paid hosted service.
