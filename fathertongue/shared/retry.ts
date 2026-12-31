// Use server-provided retry information only; never guess a plan reset time.
export function retryAfter(value: string | null | undefined, now = Date.now()) {
  if (!value?.trim()) return;
  const raw = value.trim();
  const at = /^\d+(?:\.\d+)?$/.test(raw) ? now + Number(raw) * 1000 : Date.parse(raw);
  return Number.isFinite(at) && at >= now && at <= now + 30 * 86400_000 ? Math.ceil(at) : undefined;
}
