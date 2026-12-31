import { localizedError, t } from './i18n.ts';
import { AppError } from '../../shared/protocol.ts';
export async function message<T = any>(value: { type: string; [key: string]: unknown }): Promise<T> {
  if (['UI_CAPTIONS', 'UI_ACTION', 'UI_VIEW', 'UI_DEFAULTS', 'UI_SITE_MODEL', 'UI_AUTO_STATE', 'UI_AUTO_GLOBAL', 'UI_AUTO_SITE'].includes(value.type)) value = { ...value, windowId: (await chrome.windows.getCurrent()).id };
  const reply = await chrome.runtime.sendMessage(value);
  if (!reply?.ok) throw new AppError(reply?.error ?? 'CONNECTION_FAILED', 400, false, reply?.retryAt);
  return reply.data;
}
export const element = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;
export function showError(error: unknown) { element('notice').textContent = localizedError(error instanceof Error ? error.message : 'CONNECTION_FAILED'); }
export function money(value: string | undefined) { return `$${Number(value ?? 0).toFixed(5)}`; }
export function modelOptions(models: { slug: string; display_name: string; available?: boolean }[], preferred: string, local = false) {
  const select = element<HTMLSelectElement>('model');
  const selected = !local && models.some(m => m.slug === select.value) ? select.value : models.some(m => m.slug === preferred) ? preferred : models[0]?.slug ?? '';
  const signature = JSON.stringify(models);
  if (select.dataset.models !== signature) {
    select.replaceChildren(...models.map(model => {
      const option = document.createElement('option');
      option.value = model.slug;
      option.disabled = model.available === false;
      option.textContent = model.display_name + (option.disabled ? t('（未設定）') : '');
      return option;
    }));
    if (!models.length) { const option = document.createElement('option'); option.value = ''; option.textContent = t('ChatGPTに接続後、取得します'); select.append(option); }
    select.dataset.models = signature;
  }
  select.value = selected; select.disabled = !models.some(model => model.available !== false);
  return selected;
}
