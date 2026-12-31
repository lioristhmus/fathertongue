import { z } from 'zod';

export const Activity = z.enum(['idle', 'watching', 'working', 'translated', 'hidden', 'error']);
export type Activity = z.infer<typeof Activity>;

export function activityOf(state: {
  running?: boolean; watching?: boolean; stopping?: boolean; done?: number; hidden?: boolean;
  selectionText?: string; error?: string;
}): Activity {
  if (state.stopping || state.running) return 'working';
  if (state.error) return 'error';
  if ((state.done ?? 0) > 0 && !state.selectionText) return state.hidden ? 'hidden' : 'translated';
  if (state.watching) return 'watching';
  return 'idle';
}

export const activityLabel: Record<Activity, string> = {
  idle: '翻訳オフ', watching: 'スクロール待機', working: '翻訳中',
  translated: '翻訳済み', hidden: '原文を表示中', error: '翻訳エラー'
};
