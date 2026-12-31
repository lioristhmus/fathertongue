import { z } from 'zod';

export const API_URL = 'http://127.0.0.1:49321';
export const PROMPT_VERSION = '8';
export const ViewMode = z.enum(['replace', 'bilingual']);
export type ViewMode = z.infer<typeof ViewMode>;
export const MODELS = ['gpt-6-luna', 'gpt-6.1-sol'] as const;
export const PLAMO_MODELS = {
  'plamo-3-translate-0.8b-local': 'PLaMo 0.8B',
  'plamo-3-translate-2b-local': 'PLaMo 2B'
} as const;
export type PlamoModel = keyof typeof PLAMO_MODELS;
export const PLAMO_DEFAULT: PlamoModel = 'plamo-3-translate-0.8b-local';
export const isPlamoModel = (value: unknown): value is PlamoModel => typeof value === 'string' && Object.hasOwn(PLAMO_MODELS, value);
export const LAYA_MODEL = 'laya-local';
export const LAYA_NAME = '自動（Laya）';
export const LAYA_PLAN_PREFIX = 'laya-plan:';
export const MACOS_MODEL = 'macos-translation-local';
export const MACOS_MODEL_NAME = 'macOS標準翻訳';
export const isLocalModel = (value: unknown): value is PlamoModel | typeof MACOS_MODEL | typeof LAYA_MODEL => value === LAYA_MODEL || value === MACOS_MODEL || isPlamoModel(value);
export const AUTO_ORIGINS = ['http://*/*', 'https://*/*'];
export const SiteAuto = z.enum(['inherit', 'on', 'off']);
export const TranslationEngine = z.enum(['openai', 'plamo', 'macos', 'laya']);
export const DEFAULT_EXCLUDED = ['mail.google.com', 'chatgpt.com', 'docs.google.com', 'drive.google.com'];
export const LIMITS = { pageChars: 30_000, batchChars: 4_000, segments: 8, inputTokens: 8_000, outputTokens: 4_096, bodyBytes: 65_536 } as const;
export const chars = (s: string) => Array.from(s).length;
export const month = () => new Date().toISOString().slice(0, 7);
export const requestId = () => `${month()}:${crypto.randomUUID()}`;
export const Id = z.string().regex(/^\d{4}-\d{2}:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
// Account-specific ChatGPT model slugs are checked against the live catalog server-side.
export const Model = z.string().min(1).max(128).regex(/^[a-zA-Z0-9][a-zA-Z0-9._:-]*$/);
export const TARGET_LANGUAGES = {
  ja: '日本語', en: 'English', es: 'Español', fr: 'Français', de: 'Deutsch', it: 'Italiano',
  pt: 'Português', ko: '한국어', zh: '中文', hi: 'हिन्दी', id: 'Bahasa Indonesia',
  nl: 'Nederlands', pl: 'Polski', ru: 'Русский', th: 'ไทย', tr: 'Türkçe',
  uk: 'Українська', vi: 'Tiếng Việt'
} as const;
export const Language = z.enum(Object.keys(TARGET_LANGUAGES) as (keyof typeof TARGET_LANGUAGES)[]);
export type Language = z.infer<typeof Language>;
export const LanguageTag = z.string().regex(/^[a-z]{2,3}(?:-[a-z0-9]{2,8}){0,3}$/i);
export const Segment = z.strictObject({ id: z.string().regex(/^s\d+$/).max(16), text: z.string().min(1).max(8_000).refine(t => chars(t) <= LIMITS.batchChars && t.trim().length > 0), sourceLanguage: LanguageTag.optional(), pinnedParts: z.array(z.number().int().min(0).max(400)).max(400).optional() });
export const JobInput = z.strictObject({ requestId: Id, model: Model, targetLanguage: Language, segments: z.array(Segment).min(1).max(LIMITS.segments) }).refine(r => r.segments.reduce((n, s) => n + chars(s.text), 0) <= LIMITS.batchChars && new Set(r.segments.map(s => s.id)).size === r.segments.length);
export type JobInput = z.infer<typeof JobInput>;
export const JobQuery = z.strictObject({ requestId: Id });
export const Translation = z.strictObject({ id: z.string(), text: z.string().max(32_000) });
export const Translations = z.strictObject({ translations: z.array(Translation).max(LIMITS.segments) });
export type Translations = z.infer<typeof Translations>;
export type JobState = 'accepted' | 'counting' | 'running' | 'completed' | 'failed' | 'cancelled' | 'unknown';
export type JobResult = { requestId: string; status: JobState; translations?: Translations['translations']; error?: string; retryAt?: number; usage?: { inputTokens: number; outputTokens: number }; estimatedCostUsd?: string };
export const JobResultSchema = z.strictObject({ requestId: Id, status: z.enum(['accepted', 'counting', 'running', 'completed', 'failed', 'cancelled', 'unknown']), translations: z.array(Translation).max(LIMITS.segments).optional(), error: z.string().optional(), retryAt: z.number().int().nonnegative().optional(), usage: z.strictObject({ inputTokens: z.number().int().nonnegative(), outputTokens: z.number().int().nonnegative() }).optional(), estimatedCostUsd: z.string().optional() });
export type Preferences = { token: string; model: string; plamoModel: PlamoModel; engine: z.infer<typeof TranslationEngine>; targetLanguage: Language; viewMode: ViewMode; excludedHosts: string[]; consent: boolean; autoTranslate: boolean; autoTargetLanguage: Language; autoSites: Record<string, boolean>; siteModels: Record<string, string> };
export const PreferencesSchema = z.strictObject({ token: z.string().regex(/^[\w-]{43}$/), model: Model, targetLanguage: Language, viewMode: ViewMode.default('replace'), excludedHosts: z.array(z.string().max(253).regex(/^(?:\*\.)?[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$/)).max(100), consent: z.boolean() });
export const PreferencesUpdate = PreferencesSchema.omit({ token: true }).extend({ token: PreferencesSchema.shape.token.or(z.literal('')).optional(), engine: TranslationEngine.optional() });
export const defaults: Preferences = { token: '', model: MODELS[0], plamoModel: PLAMO_DEFAULT, engine: 'macos', targetLanguage: 'ja', viewMode: 'replace', excludedHosts: DEFAULT_EXCLUDED, consent: false, autoTranslate: false, autoTargetLanguage: 'ja', autoSites: {}, siteModels: {} };

export function siteOrigins(host: string) { return [`http://${host}/*`, `https://${host}/*`]; }

export function excludedHost(host: string, patterns: string[]) {
  host = host.toLowerCase();
  return patterns.some(p => p.startsWith('*.') ? host === p.slice(2) || host.endsWith(`.${p.slice(2)}`) : host === p);
}
// Only regular, top-level viewing pages can opt into live dubbing.
// Media origins, embedded players, APIs and unrelated subdomains stay out.
export function videoSite(raw: string): 'youtube' | 'x' | undefined {
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:' || url.port || url.username || url.password) return;
    const host = url.hostname.toLowerCase();
    if (/^(?:(?:www|m|music)\.)?youtube\.com$/.test(host)) return 'youtube';
    if (/^(?:(?:www|mobile|m)\.)?(?:x|twitter)\.com$/.test(host)) return 'x';
  } catch { /* not a web page */ }
}
export function restrictedService(raw: string) {
  try {
    const url = new URL(raw);
    if (videoSite(raw)) return /^\/(?:embed|youtubei|api|i\/api|messages|i\/chat)(?:\/|$)/i.test(url.pathname);
    const host = url.hostname.replace(/\.+$/, '').toLowerCase();
    return ['youtube.com', 'youtube-nocookie.com', 'youtu.be', 'youtubeeducation.com',
      'youtube.googleapis.com', 'youtubei.googleapis.com', 'googlevideo.com', 'ytimg.com',
      'x.com', 'twitter.com', 'twimg.com'].some(domain => host === domain || host.endsWith('.' + domain));
  } catch { return false; }
}
export function allowedPage(raw: string, patterns: string[]) {
  try {
    const u = new URL(raw), h = u.hostname.replace(/^\[|\]$/g, '');
    if (!['http:', 'https:'].includes(u.protocol) || u.username || u.password || restrictedService(raw) || excludedHost(h, patterns)) return false;
    if (h === 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.includes(':')) return false;
    const a = h.split('.').map(Number);
    if (/^[\d.]+$/.test(h) && (a[0] === 0 || a[0] === 10 || a[0] === 127 || a[0] === 169 && a[1] === 254 || a[0] === 172 && a[1]! >= 16 && a[1]! <= 31 || a[0] === 192 && a[1] === 168 || a[0]! >= 224)) return false;
    return true;
  } catch { return false; }
}

export class AppError extends Error {
  code: string;
  status: number;
  confirmedRejection: boolean;
  retryAt?: number;
  constructor(code: string, status = 400, confirmedRejection = false, retryAt?: number) { super(code); this.code = code; this.status = status; this.confirmedRejection = confirmedRejection; this.retryAt = retryAt; }
}
const messages: Record<string, string> = {
  LAYA_NOT_READY: 'Macアプリのモデルカタログで「自動（Laya）」を準備してください。',
  PLAMO_NOT_READY: 'MacのモデルカタログでPLaMoの利用条件とダウンロード状況を確認してください。',
  MACOS_NOT_READY: 'macOS標準翻訳を利用できません。macOS 26.0以降で、Apple Intelligenceまたは翻訳言語の設定を確認してください。',
  MACOS_LANGUAGE_NOT_INSTALLED: 'この言語で翻訳するには、Macの「言語と地域」で翻訳言語をダウンロードしてください。',
  MACOS_TRANSLATION_FAILED: 'macOS標準翻訳で処理できませんでした。時間をおいて再試行してください。',
  AUTO_PERMISSION_REQUIRED: '自動翻訳にはChromeのサイトアクセス許可が必要です。',
  AUTO_SITE_CHANGED: 'ページが変わりました。もう一度設定してください。',
  PLAMO_FAILED: 'Mac上での翻訳に失敗しました。時間をおいて再試行してください。',
  PLAMO_TIMEOUT: 'PLaMoの翻訳が時間内に終わりませんでした。短い文章で再試行してください。',
  PLAMO_UNSUPPORTED: 'PLaMo ローカルは英語から日本語への通常の本文に対応しています。',
  CHATGPT_SIGNIN_REQUIRED: 'Macの「外部サービス」でChatGPTに接続してください。', PLAN_PERMISSION_REQUIRED: 'Macの「外部サービス」でChatGPTプランの利用を許可してください。', CHATGPT_SIGNIN_PENDING: 'OpenAIのログイン画面で操作を完了してください。', CHATGPT_SIGNIN_DECLINED: 'ログインがキャンセルされました。必要なときにもう一度操作してください。', CHATGPT_SIGNIN_EXPIRED: 'Macの「外部サービス」からログインをやり直してください。', CHATGPT_SIGNIN_INVALID: 'ログイン結果を検証できませんでした。設定画面からやり直してください。', CHATGPT_AUTH_UNAVAILABLE: 'ChatGPT認証に接続できません。ログイン情報は保持しています。時間をおいて操作してください。', CHATGPT_MODELS_UNAVAILABLE: '利用可能なモデルを取得できません。「接続を確認」から再確認してください。', CHATGPT_REVOCATION_UNCONFIRMED: 'Mac内のログイン情報は削除しましたが、OpenAI側の失効は確認できませんでした。ChatGPT設定からfathertongueを切断してください。', PLAN_LIMIT_REACHED: 'ChatGPTプランまたはこのアプリの利用枠に達しました。Manage usageで確認し、設定画面から再開してください。API従量課金には切り替えません。', PLAN_USAGE_UNAVAILABLE: 'ChatGPTの利用枠を確認できません。時間をおいて明示的に再試行してください。', PLAN_NOT_ELIGIBLE: 'このアカウント・ワークスペース・地域の条件ではChatGPTプランを利用できません。API課金には切り替えません。', PLAN_UNSUPPORTED: 'ChatGPTプランで対応していない要求です。設定と対応モデルを確認してください。', PLAN_REQUEST_FAILED: 'ChatGPTプランでの処理が拒否されました。設定画面の接続状態を確認してください。', PLAN_RESPONSE_UNKNOWN: '翻訳の完了を確認できませんでした。部分的な訳文は表示せず、自動再送もしません。必要な場合だけもう一度翻訳を操作してください。', CHATGPT_ACCOUNT_CHANGED: 'ChatGPTアカウントが変わりました。モデルを選び直してください。', CHATGPT_ACCOUNT_LIMIT: '保存できるChatGPTアカウント数の上限です。',
  PAIR_DENIED: 'Macで接続が許可されませんでした。', PAIR_BUSY: '確認中の接続があります。少し待ってからやり直してください。', PAIRING_LIMIT: '接続数が上限に達しました。',
  CONNECTION_FAILED: 'Macアプリを起動してください。', AUTH_FAILED: '設定からMacに再接続してください。', ORIGIN_DENIED: '設定からMacに再接続してください。', PAGE_EXCLUDED: 'このページは翻訳対象外です。除外設定も確認してください。', CONSENT_REQUIRED: '設定画面でOpenAIへの本文送信を確認してください。', NOT_PAIRED: '設定からMacに接続してください。', SERVER_BUSY: '別の翻訳が実行中です。完了後に再試行してください。', BUDGET_EXCEEDED: '月間のローカル予算に達しました。', USAGE_UNKNOWN: '使用量が未確定のため停止しました。READMEの精算手順を確認してください。', UPSTREAM_TIMEOUT: 'OpenAIの応答を確認できません。使用量を確認するまで再送しません。', UPSTREAM_RATE_LIMITED: 'OpenAIのレート上限です。時間をおいて再試行してください。', UPSTREAM_SPEND_LIMIT: 'OpenAI側の支出上限または残高を確認してください。', MODEL_UNAVAILABLE: '選択したモデルを利用できません。', API_KEY_REQUIRED: 'サーバー側にOpenAI APIキーを設定してください。', UPSTREAM_AUTH_FAILED: 'サーバー側のOpenAI APIキーを確認してください。', OUTPUT_INVALID: '翻訳結果を検証できませんでした。必要なら明示的に再試行してください。', INPUT_TOO_LARGE: '入力上限を超えました。短い範囲を選択してください。', PAGE_LIMIT: 'このページの累積送信上限（30,000文字）に達しました。', RESULT_EXPIRED: '結果の保持期限が切れました。自動再送はしません。', REQUEST_NOT_FOUND: '翻訳の受付を確認できません。自動再送はしません。', ACCEPTANCE_UNKNOWN: '受付結果が不明です。サーバーの状態を確認してください。', SESSION_INVALID: 'ページが変わりました。翻訳をもう一度操作してください。', INVALID_REQUEST: '要求形式を確認できません。拡張を再読み込みしてください。', UPSTREAM_FAILED: 'OpenAIで処理に失敗しました。使用量と状態を確認してください。'
};
export const errorMessage = (code: string) => messages[code] ?? `処理を完了できませんでした（${code}）。`;

export function initialPreferences(browserLanguage: string): Preferences {
  const code = browserLanguage.split(/[-_]/)[0]?.toLowerCase();
  const target = Language.safeParse(code).data ?? 'en';
  return { ...defaults, targetLanguage: target, autoTargetLanguage: target };
}
