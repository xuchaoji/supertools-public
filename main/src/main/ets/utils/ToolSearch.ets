import { toolAliases, toolTitle } from '../model/ToolRegistry';

export function matchesTool(id: string, description: string, query: string): boolean {
  const words = query.trim().toLowerCase().split(/\s+/);
  const fields = `${toolTitle(id)} ${description} ${toolAliases(id)}`.toLowerCase();
  const compact = fields.replace(/[\s_-]+/g, '');
  return words.every((word: string) => {
    const token = word.replace(/[_-]+/g, '');
    return fields.includes(word) || (token.length > 0 && compact.includes(token));
  });
}
