# Third-party notices

The [MIT license](LICENSE) covers original fathertongue code and documentation. Each bundled dependency uses the terms listed below. Choose optional models in the Mac catalog to download them separately from their providers.

## Included in this source tree

[HaasCoreML](https://github.com/third-intelligence/Haas-ASR/tree/e8764a8b01a3db66b1260eb43b424c3a3536828a/ondevice/coreml/swift/Sources/HaasCoreML) is from Third Intelligence's Haas-ASR project. The unmodified Swift files and privacy manifest in `fathertongue-app/Vendor/HaasCoreML` are distributed under the [Apache License, Version 2.0](fathertongue-app/Vendor/HaasCoreML/LICENSE). The exact source revision is recorded in [UPSTREAM](fathertongue-app/Vendor/HaasCoreML/UPSTREAM). The Haas speech model is a separate download.

## Browser extension

The bundled scripts include Zod 4.6.7 (MIT). The extension folder contains the complete Zod copyright and permission notice in `THIRD_PARTY_NOTICES.txt` and the project's MIT license in `LICENSE.txt`. Keep both files with the extension.

## Mac application

The build copies the project license and this notice to `Contents/Resources`. The following accompanying files are relative to that directory.

| Component | Terms | File |
|---|---|---|
| [HaasCoreML](https://github.com/third-intelligence/Haas-ASR) | Apache-2.0 | `Haas-LICENSE.txt` |
| [whisper.cpp and ggml 1.9.2](https://github.com/ggml-org/whisper.cpp/tree/v1.9.2) | MIT | `whisper-ggml-LICENSE.txt` |
| [uv 0.11.14](https://github.com/astral-sh/uv/tree/0.11.14) | MIT option | `uv-LICENSE.txt` |
| [Node.js 22.24.0](https://nodejs.org/dist/v22.24.0/) | MIT and accompanying third-party terms | `Browser/Node-LICENSE.txt` |
| [Zod 4.6.7](https://github.com/colinhacks/zod) | MIT | `Browser/zod-LICENSE.txt` |
| [jose 6.2.13](https://github.com/panva/jose) | MIT | `Browser/jose-LICENSE.txt` |
| [OpenAI JavaScript SDK 7.43.0](https://github.com/openai/openai-node) | Apache-2.0 | `Browser/openai-LICENSE.txt` |
| SDK components and notices | MIT, ISC and BSD-3-Clause | `Browser/partial-json-parser-LICENSE.txt`, `Browser/zod-to-json-schema-LICENSE.txt`, `Browser/qs-LICENSE.txt` |

The ggml CPU and Metal implementations also credit Jeffrey Quesnelle and Bowen Peng, Copyright (c) 2023, under the MIT license reproduced in `whisper-ggml-LICENSE.txt`.

The build selects versions in `fathertongue/package-lock.json`, `fathertongue/scripts/bundle-mac.sh` and `fathertongue-app/scripts/build-whisper-worker.sh`. Check the dependency graph and refresh these notices when changing them. Development-only tools and dependencies installed separately retain their own licenses.

## Models and services

The [model inventory](MODEL_LICENSES.md) identifies the checked revisions, upstream sources, separate downloads, system assets and optional network services. The original publishers retain rights to the [PLaMo agreement in Japanese](ModelTerms/PLaMo-ja.txt) and [English](ModelTerms/PLaMo-en.txt), the [Supertonic 3 Open RAIL-M license](ModelTerms/Supertonic-3.txt) and the [Gemma notice](ModelTerms/Notice.txt). These texts accompany the code for review and are outside the project's MIT grant. The Mac build copies the inventory and these texts to its resources.

Built with PLaMo. The optional PLaMo models are subject to the PLaMo Community License. TranslateGemma uses the [Gemma Terms of Use](https://gemma.ai/resources/terms/) and [Prohibited Use Policy](https://gemma.ai/resources/prohibited-use/). Supertonic 3 produces AI-generated speech subject to Attachment A of Open RAIL-M.

Use the applicable publisher and content licenses when sharing models or transcripts. Product names identify compatible software.
