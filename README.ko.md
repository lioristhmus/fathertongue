# fathertongue

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh.md) · **한국어** · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português](README.pt.md)

[공식 사이트](https://lioristhmus.github.io/fathertongue/ko.html) · [화면 예시](SCREENSHOTS.md) · [Chrome 확장 프로그램](#browser) · [개인정보 보호](PRIVACY.md) · [개발자 안내](BUILDING.md)

**궁금한 이야기를 내 언어로.**

기사의 한 대목을 번역하고, 자막이 없는 영상도 모국어로 듣고, 떠오른 생각을 말로 메모하세요. fathertongue는 무료 오픈 소스 Mac 앱입니다. 기본 설정에서는 음성 인식과 번역이 모두 Mac에서 이루어집니다. 로컬 언어 모델(LLM)을 쓰면 글자 수나 재생 시간에 따른 요금이 들지 않습니다.

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Apple Silicon 탑재 Mac · macOS 26 이상 · 무료**

**설정 → 일반 → 앱 표시 언어**에서 32개 언어 중 하나를 고를 수 있습니다. **시스템 설정 따르기**를 선택하면 Mac의 선호 언어 순서에 맞춰 표시합니다. 권한 요청 창과 서비스 메뉴의 언어는 macOS에서 정합니다.

## Mac 앱 설치하기

1. [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip) 파일을 다운로드하세요.
2. Finder에서 ZIP 파일을 이중 클릭해 압축을 풀고 `fathertongue.app`을 응용 프로그램 폴더로 드래그하세요.
3. 응용 프로그램 폴더에서 fathertongue를 열고 **초기 설정**에서 모국어를 선택하세요.

### 처음 열 때 개발자를 확인할 수 없다는 메시지가 표시되면

이 베타 버전은 임시 서명된 앱입니다. 이 저장소의 GitHub Releases에서 받은 ZIP 파일인지 확인하고, 같은 버전의 [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) 파일과 체크섬을 대조하세요.

1. 앱을 한 번 열어 본 뒤 Apple 메뉴에서 **시스템 설정 → 개인정보 보호 및 보안**으로 이동하세요.
2. 보안 항목에서 fathertongue 옆의 **그래도 열기**를 선택하고 Mac에서 인증하세요. 이 버튼은 앱을 열려고 한 시점부터 약 한 시간 동안 표시됩니다. [Apple 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)

앱이 손상되었거나 악성 소프트웨어가 포함되어 있다는 경고가 뜨면 앱 실행을 중단하고 [Apple의 경고 설명](https://support.apple.com/ko-kr/102445)을 확인하세요.

## 텍스트 번역

[초기 설정](docs/assets/en/setup.png)에서 모국어를 한국어로, 원본 언어를 영어로 설정하세요. **다운로드…** 버튼이 표시되면 언어 데이터를 받으세요. **텍스트 번역 열기**를 클릭한 다음 오른쪽에서 **예문 보기**를 누르거나 왼쪽에 아래 문장을 붙여 넣으세요. 오른쪽에 한국어 번역이 표시됩니다.

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/ko/text.png"><img src="docs/assets/ko/text.png" alt="Mac 앱의 텍스트 번역 화면 왼쪽에 영어 원문이, 오른쪽에 한국어 번역문이 표시됩니다." width="860"></a></p>

다른 앱에서 텍스트를 선택하고 마우스 오른쪽 버튼을 클릭한 뒤 **서비스 → fathertongue로 번역**을 선택해도 됩니다. fathertongue 안에서는 ⌘T로 텍스트 번역을 엽니다. **모델 비교**를 누르면 두 모델의 번역과 소요 시간을 함께 볼 수 있습니다.

[OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest)을 사용한다면 [fathertongue 플러그인](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip)을 다운로드하고 압축을 푸세요. `fathertongue.openclipext`를 이중 클릭하고 **설치**를 선택하세요. 글을 선택한 다음 팝업에서 책 아이콘을 누르면 fathertongue에 번역이 표시됩니다.

### PLaMo와 ChatGPT로 같은 글 번역해 보기

1. ChatGPT를 사용하려면 **설정 → 외부 서비스 → ChatGPT로 계속하기**를 선택하세요. 브라우저에서 구독 플랜 사용을 허용한 뒤 Mac 앱에서 연결 상태를 확인하세요.
2. 예를 들어 **텍스트 번역**에 영어 원문을 입력하고 번역할 언어로 일본어를 선택하세요. **모델 비교**를 켜고 위쪽에는 PLaMo, 아래쪽에는 ChatGPT 모델을 선택하세요. PLaMo는 **모델 카탈로그**에서 받을 수 있습니다.
3. 두 번역과 소요 시간을 비교하세요. 원문이 있을 때 ChatGPT를 선택하면 해당 글이 OpenAI로 전송됩니다. 글을 고친 뒤에는 **ChatGPT로 번역**을 눌러야 수정본이 전송됩니다. 기본 번역 모델은 계속 Mac에서 실행됩니다.

연결된 확장 프로그램에서도 같은 계정을 쓸 수 있습니다. 확장 프로그램의 **설정 → 클라우드 번역**에서 전송 대상을 확인하고 동의란을 선택한 뒤 저장하세요. 페이지에서 모델을 골라 번역을 시작하세요. 자동 번역은 Mac에서 처리합니다.

## 오디오 번역

자막이 없는 영상이나 팟캐스트도 재생 중인 앱의 소리를 받아 번역할 수 있습니다.

1. 사이드바에서 **오디오 번역**을 열고 소리를 재생할 앱과 원본 언어, 번역할 언어를 선택하세요. 브라우저를 사용한다면 다른 탭의 소리를 잠시 꺼 두세요.
2. **오디오 번역 시작**을 클릭하고 안내에 따라 시스템 오디오 녹음을 허용하세요. 영상을 재생하면 Mac이 말소리를 글로 옮기고 번역문을 읽어 줍니다.
3. **원문과 번역문**, **원문**, **번역** 중 하나를 선택하세요. 화자의 목소리를 작게 남겨 두려면 **원본 오디오**의 음량을 낮추세요.

<p align="center"><a href="docs/assets/ko/audio.png"><img src="docs/assets/ko/audio.png" alt="Safari에서 재생 중인 영어 음성과 한국어 번역이 글로 표시됩니다. 원음과 번역 음성의 크기를 각각 조절할 수 있습니다." width="860"></a></p>

## 받아쓰기

1. 메뉴 막대의 fathertongue 아이콘에서 **초기 설정…** 메뉴를 여세요. **받아쓰기 활성화**가 표시되면 켜세요.
2. **마이크**와 **손쉬운 사용** 옆의 **권한 설정…** 버튼을 각각 누르고 시스템 설정에서 fathertongue를 켜세요. 마이크는 목소리를 듣는 데, 손쉬운 사용은 다른 앱에 글을 입력하는 데 필요합니다.
3. 사이드바에서 **받아쓰기 → 받아쓰기 체험**을 선택해 몇 마디 말한 뒤 **텍스트 입력**을 누르세요. 연습 칸에 말한 내용이 들어갑니다.
4. 다른 앱에서 입력할 위치를 클릭하세요. **오른쪽 ⌘ 키를 누른 채 말하고 손을 떼면** 글이 입력됩니다. 짧게 한 번 눌러 시작하고 다시 눌러 끝낼 수도 있습니다. 취소하려면 Esc를 누르세요.

<p align="center"><a href="docs/assets/ko/dictation.png"><img src="docs/assets/ko/dictation.png" alt="받아쓰기 연습 칸과 단축키, 입력 언어, 문장 다듬기 설정" width="860"></a></p>

다른 언어로 쓰려면 말하는 도중에 [받아쓰기 창](docs/assets/ko/hud.png)에서 **번역하여 입력**을 켜고 언어를 선택하세요. 자주 쓰는 이름은 사전에, 반복해서 쓰는 문구는 [스니펫](docs/assets/en/snippets.png)에 저장하세요. 두 목록 모두 파일로 가져오거나 내보낼 수 있습니다.

<a id="browser"></a>

## Chrome에서 웹페이지 번역하기

1. Mac 앱을 실행해 둔 채 [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip) 파일을 다운로드하고 압축을 푸세요. `extension` 폴더는 문서 폴더처럼 계속 보관할 위치로 옮기세요.
2. Chrome 120 이상에서 `chrome://extensions`를 열고 **개발자 모드**를 켜세요. **압축해제된 확장 프로그램을 로드합니다**를 클릭하고 `manifest.json`이 들어 있는 `extension` 폴더를 선택하세요.
3. 확장 프로그램을 툴바에 고정하고 **설정 → Mac에 연결**을 선택하세요. 양쪽의 확인 코드가 일치하면 Mac에서 **허용**을 클릭하세요. 로컬 서버는 Mac 앱이 자동으로 시작합니다.
4. 웹페이지를 새로고침하고 [확장 프로그램 팝업](docs/assets/en/extension.png)에서 **이 페이지 번역**을 누르세요. 원문과 번역을 나란히 보거나 원문을 번역으로 바꿀 수 있습니다.

## 자막 더빙과 다시 보기

- **자막 더빙하기** — YouTube나 X에서 영상을 재생하고 자막을 켠 뒤 확장 프로그램에서 **더빙 시작**을 선택하세요. 자막이 나올 때마다 Mac이 번역해 읽어 줍니다. 로컬 영상은 **동영상 및 자막 파일 열기…** 메뉴에서 영상과 해당 SRT 또는 WebVTT 파일을 선택하세요.
- **번역 저장하기** — 더빙 전에 **이번 시청 기록, 자막 및 번역을 이 Mac에 저장**을 선택하세요. [시청 기록](docs/assets/en/notes.png)에서 관심 있는 문장에 별표를 달면 해당 시점으로 돌아갈 수 있습니다. 다시 볼 때도 저장을 켜면 영상과 구간, 원문, 언어, 번역 설정이 일치하는 곳에서 기존 번역을 다시 사용합니다.

[자막과 번역 노트](VIDEO_POLICY.md) · [확장 프로그램 설치와 업데이트](fathertongue/extension/INSTALL.txt)

## 언어와 데이터 설정

Mac 앱은 표시 언어 32개, 확장 프로그램은 6개를 지원합니다. 기본적으로 각각 시스템과 브라우저의 언어를 따릅니다. 번역문을 읽고 싶은 언어를 모국어로 설정하세요.

macOS에 내장된 음성 인식과 번역부터 사용해 보세요. **모델 카탈로그**에서 다른 모델을 받고 PLaMo, TranslateGemma, Supertonic 3의 이용 조건을 확인할 수 있습니다. **Built with PLaMo.** [모델별 이용 조건](MODEL_LICENSES.md)

받아쓰기 기록과 화면 내용 참조는 기본적으로 꺼져 있습니다. 영상 번역은 시청할 때마다 저장 여부를 선택합니다. 사용 통계는 기본적으로 Mac에서만 집계하며, 언제든지 중지하거나 삭제할 수 있습니다. 확장 프로그램에서 클라우드 번역에 동의하면 번역할 글이 선택한 서비스로 전송됩니다. [데이터 저장 및 삭제](PRIVACY.md) · [보안 및 문제 신고](SECURITY.md)

## 업데이트

fathertongue를 종료하고 응용 프로그램 폴더의 앱을 새 버전으로 교체하세요. **초기 설정**에서 마이크와 손쉬운 사용 권한을 확인하고 **권한 설정…** 버튼이 표시되면 다시 허용하세요. 확장 프로그램은 같은 위치의 폴더를 교체한 후 `chrome://extensions`에서 새로고침하세요.

## 개발과 라이선스

[소스에서 빌드하기](BUILDING.md) · [MIT 라이선스](LICENSE) · [함께 제공되는 소프트웨어](THIRD_PARTY_NOTICES.md)
