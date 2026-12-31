// These markers identify existing text nodes, never HTML to be interpreted.
export function inlineInput(parts: string[]) {
  return parts.length === 1 ? parts[0]! : parts.map((text, i) => `<ft${i}>${text}</ft${i}>`).join('');
}
export function inlineParts(input: string, output: string): string[] | undefined {
  const tags = [...input.matchAll(/<ft(\d+)>/g)].map(m => m[1]);
  if (!tags.length) return [output];
  const found = [...output.matchAll(/<ft(\d+)>([\s\S]*?)<\/ft\1>/g)];
  if (found.length !== tags.length || new Set(found.map(m => m[1])).size !== tags.length || found.some(m => !tags.includes(m[1]) || /<\/?ft\d+>/.test(m[2]!)) || !found.some(m => m[2]!.trim())) return;
  if (output.replace(/<ft(\d+)>[\s\S]*?<\/ft\1>/g, '').trim()) return;
  return tags.map(id => found.find(m => m[1] === id)![2]!);
}
export const inlineOrder = (output: string) => [...output.matchAll(/<ft(\d+)>/g)].map(m => Number(m[1]));
