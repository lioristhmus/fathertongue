# fathertongue

[English](README.md) · [日本語](README.ja.md) · **简体中文** · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português](README.pt.md)

[官网](https://lioristhmus.github.io/fathertongue/zh.html) · [界面截图](SCREENSHOTS.md) · [Chrome 扩展程序](#browser) · [隐私](PRIVACY.md) · [开发指南](BUILDING.md)

**用母语读懂你关心的事。**

翻译文章里的一段话，用母语听没有字幕的视频，或把想到的事说出来，直接写进笔记。fathertongue 是一款免费的开源 Mac App。默认情况下，语音识别和翻译都在 Mac 上完成。使用本地大语言模型（LLM）时，无需按字数或播放时长付费。

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · 搭载 Apple 芯片的 Mac · macOS 26 或更高版本 · 免费**

在“设置 → 通用 → App 显示语言”中可以选择 32 种界面语言。选择“跟随系统设置”后，App 会按 Mac 的首选语言顺序选择显示语言。权限提示和“服务”菜单的语言由 macOS 决定。

## 安装 Mac 版

1. 下载 [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip)。
2. 在“访达”中连按 ZIP 文件解压，将 `fathertongue.app` 拖到“应用程序”文件夹。
3. 在“应用程序”中打开 fathertongue，在“初始设置”中选择母语。

### 如果 macOS 提示无法验证开发者

此版本使用临时签名。先确认 ZIP 来自本仓库的 GitHub Releases，并用同一版本的 [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) 核对文件。

1. 尝试打开 App 后，从苹果菜单进入“系统设置 → 隐私与安全性”。
2. 在“安全性”下找到 fathertongue，点按“仍要打开”，然后在 Mac 上完成身份验证。这个按钮会在首次尝试打开后保留约一小时。[查看 Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)

如果 macOS 提示 App 已损坏或包含恶意软件，请先停止打开，参阅 [Apple 对这些警告的说明](https://support.apple.com/zh-cn/102445)。

## 文本翻译

在[初始设置](docs/assets/en/setup.png)中将母语设为中文、源语言设为英语。如果出现“下载…”，请先下载语言数据。点按“打开文本翻译”，再点按右侧的“显示示例”，或将下面这句话粘贴到左侧。右侧会显示中文译文。

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/zh/text.png"><img src="docs/assets/zh/text.png" alt="Mac 版的文本翻译界面，左侧是英文原文，右侧是中文译文。" width="860"></a></p>

在其他 App 中选中文字，右键点按并选择“服务 → 使用 fathertongue 翻译”。在 fathertongue 中按 ⌘T 可打开文本翻译。点按“比较模型”可同时查看两份译文和各自的耗时。

如果你使用 [OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest)，请下载并解压 [fathertongue 插件](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip)。连按 `fathertongue.openclipext`，选择“安装”。选中文字后，点按弹出工具栏中的书本图标，就能在 fathertongue 中查看译文。

### 比较 PLaMo 和 ChatGPT 的译文（可选）

1. 打开“设置 → 外部服务”，点按“使用 ChatGPT 继续”。在浏览器中授权使用你的订阅额度，然后回到 Mac App 确认连接状态。
2. 以英译日为例，在“文本翻译”中输入英文，选择日语作为目标语言，开启“比较模型”。上方选择 PLaMo，下方选择一个 ChatGPT 模型。可以在“模型目录”中下载 PLaMo。
3. 比较两份译文和耗时。选择 ChatGPT 时，已有的原文会发送给 OpenAI。修改原文后，点按“用 ChatGPT 翻译”才会发送修改后的内容。默认翻译模型仍在本地运行。

已配对的扩展程序可共用此连接。在扩展程序的“设置 → 云端翻译”中确认接收文本的服务，勾选同意并保存。回到网页，选择模型并开始翻译。网页自动翻译在 Mac 上运行。

## 音频翻译

即使视频没有字幕，也能用母语收听其中的对话。播客也可以用同样的方法翻译。

1. 在侧边栏选择“音频翻译”，选择播放音频的 App、源语言和目标语言。使用浏览器时，请暂停其他标签页中的声音。
2. 点按“开始音频翻译”，按提示允许录制系统音频，然后播放视频。Mac 会将语音转写成文字，翻译后朗读译文。
3. 可以在“双语对照”“原文”和“译文”之间切换。调低“原声”音量，就能在听译文的同时听到说话人的声音。

<p align="center"><a href="docs/assets/zh/audio.png"><img src="docs/assets/zh/audio.png" alt="Safari 中播放的英文音频转写成文字，旁边显示中文译文。原声和译文朗读的音量可以单独调节。" width="860"></a></p>

## 听写

1. 点按菜单栏中的 fathertongue 图标，选择“初始设置…”。如果看到“启用听写”，请将其打开。
2. 分别点按“麦克风”和“无障碍”旁的“设置权限…”，在“系统设置”中为 fathertongue 开启相应权限。麦克风用于收音，无障碍权限用于在其他 App 中插入文本。
3. 在侧边栏选择“听写”，点按“试用听写”，说几句话，再点按“插入文本”。说出的内容会出现在练习框中。
4. 在其他 App 中，将光标放到要输入的位置。**按住右侧 ⌘ 键说话，松开即可输入。** 也可以轻按一次开始，再按一次结束。按 Esc 取消。

<p align="center"><a href="docs/assets/zh/dictation.png"><img src="docs/assets/zh/dictation.png" alt="听写练习框以及快捷键、输入语言和文本整理设置" width="860"></a></p>

要用另一种语言写作，请在说话时打开[听写浮窗](docs/assets/zh/hud.png)中的“翻译并插入”，选择目标语言。可以把人名存入词典，把常用的整段文字存入[常用语](docs/assets/en/snippets.png)。两者都可以从文件导入或导出到文件。

<a id="browser"></a>

## 在 Chrome 中翻译网页

1. 保持 Mac App 运行。下载并解压 [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip)，将 `extension` 文件夹放在“文稿”等固定位置。
2. 在 Chrome 120 或更高版本中打开 `chrome://extensions`，开启“开发者模式”。点按“加载已解压的扩展程序”，选择包含 `manifest.json` 的 `extension` 文件夹。
3. 将扩展程序固定到工具栏，打开“设置 → 连接 Mac”。两端的确认码一致时，在 Mac 上点按“允许”。Mac App 会自动启动本地服务器。
4. 重新加载网页，在[扩展程序弹窗](docs/assets/en/extension.png)中选择“翻译此页面”。你可以对照阅读原文和译文，也可以用译文替换页面上的原文。

## 为字幕配音，回看感兴趣的片段

- **为字幕配音**　在 YouTube 或 X 播放视频，打开字幕，在扩展程序中选择“开始配音”。每当字幕出现，Mac 就会翻译并朗读。对于本地视频，选择“打开视频和字幕文件…”，再选取视频和配套的 SRT 或 WebVTT 文件。
- **保存译文**　开始配音前，勾选“在本机上保存本次观看记录、字幕和译文”。在[观看记录](docs/assets/en/notes.png)中给一句话加星标，就可以回到对应的播放位置。下次观看时再次开启保存，视频、片段、原文、语言和翻译设置均匹配时，会复用已有译文。

[字幕与翻译笔记](VIDEO_POLICY.md) · [扩展程序的安装与更新](fathertongue/extension/INSTALL.txt)

## 语言与数据

Mac App 提供 32 种界面语言，扩展程序提供 6 种，默认分别跟随系统和浏览器。将“母语”设为你希望阅读译文时使用的语言。

可以先试用 macOS 自带的语音识别和翻译功能。在“模型目录”中可以下载其他模型，查看 PLaMo、TranslateGemma 和 Supertonic 3 的使用条款。**Built with PLaMo.** [模型使用条款](MODEL_LICENSES.md)

默认不保存听写历史，也不读取屏幕上的文字来辅助整理听写内容。每次观看时可以单独选择是否保存译文。本地使用统计默认开启，可以随时在 Mac 上暂停或清除。若在扩展程序中同意使用云端翻译，待译文本会发送到所选服务。[数据的保存与删除](PRIVACY.md) · [安全与问题报告](SECURITY.md)

## 更新

退出 fathertongue，用新版替换“应用程序”中的旧版。重新打开“初始设置”，检查麦克风和无障碍权限。若出现“设置权限…”，请重新授权。更新扩展程序时，在原位置替换文件夹，然后在 `chrome://extensions` 中重新加载。

## 开发与许可

[从源代码构建](BUILDING.md) · [MIT 许可证](LICENSE) · [随附软件的许可](THIRD_PARTY_NOTICES.md)
