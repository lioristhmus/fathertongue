export const errors: Record<string, string> = {
  NO_VIDEO: '画面に動画を表示してから、もう一度お試しください。',
  NO_OWNER: '動画を特定できません。保存をオフにするか、動画を個別に開いてください。',
  VIDEO: 'この動画を再生できません。対応形式と長さを確認してください。',
  SUBTITLES: '字幕を読み込めません。UTF-8のSRTかWebVTTを選んでください。',
  DUB_APP_UNAVAILABLE: 'fathertongue.appを開いてください。',
  DUB_BUSY: 'Macアプリで実行中の翻訳を停止してください。',
  DUB_ENDED: 'Macアプリの吹き替えが停止しました。',
  DUB_LANGUAGE_PAIR: 'この字幕と吹き替えの言語の組み合わせには、macOSの翻訳が対応していません。',
  DUB_AUDIO: 'Macアプリの翻訳音声を準備できませんでした。',
  DUB_SUPERTONIC_SETUP: 'MacのモデルカタログでSupertonic 3の利用条件とダウンロード状況を確認してください。',
  DUB_SOURCE_LANGUAGE: 'Macの「字幕の吹き替え」で字幕の言語を指定してください。',
  DUB_MODEL: 'Macの「字幕の吹き替え」で翻訳モデルと音声を確認してください。',
  NOT_FOUND: 'Macアプリと拡張を両方とも更新してください。'
};
errors.DUB_ENGINE_LANGUAGE = errors.DUB_MODEL!;
