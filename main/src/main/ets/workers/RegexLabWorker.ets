import { MessageEvents, worker } from '@kit.ArkTS';
import { RegexLabRequest, RegexLabResult } from '../utils/RegexLabTypes';

const port = worker.workerPort;
const MAX_PREVIEW = 32768;

// 逐次展开，避免先生成巨大的全局替换字符串再截断。仅支持数字组、整段匹配和美元符号。
function expand(template: string, match: RegExpExecArray, budget: number): string {
  let output = '';
  for (let i = 0; i < template.length; i++) {
    let token = template.charAt(i);
    if (token === '$') {
      const next = template.charAt(i + 1);
      if (next === '&' || next === '$') {
        token = next === '&' ? match[0] : '$';
        i++;
      } else if (next >= '0' && next <= '9') {
        let group = Number(next);
        const second = template.charAt(i + 2);
        if (second >= '0' && second <= '9' && group * 10 + Number(second) < match.length) {
          group = group * 10 + Number(second);
          if (group > 0) {
            i++;
          }
        }
        if (group > 0 && group < match.length) {
          token = match[group] ?? '';
          i++;
        }
      }
    }
    output += token;
    if (output.length > budget) {
      throw new Error('替换结果超过 32768 个字符，请缩短替换内容');
    }
  }
  return output;
}

function describe(value: string | undefined): string {
  if (value === undefined) {
    return '未参与匹配';
  }
  return value.length > 120 ? JSON.stringify(value.slice(0, 120)) + '…' : JSON.stringify(value);
}

function evaluate(request: RegexLabRequest): RegexLabResult {
  const regex = new RegExp(request.pattern, request.flags);
  const matches: string[] = [];
  const details: string[] = [];
  let preview = '';
  let cursor = 0;
  let match = regex.exec(request.text);
  while (match !== null) {
    if (matches.length >= 1000) {
      throw new Error('匹配超过 1000 处，请缩短测试文本或收紧表达式');
    }
    const end = match.index + match[0].length;
    matches.push(match[0]);
    if (matches.length <= 30) {
      const lines: string[] = [`#${matches.length}  [${match.index}, ${end})  ${describe(match[0])}`];
      for (let i = 1; i < match.length && i <= 8; i++) {
        lines.push(`  $${i}  ${describe(match[i])}`);
      }
      if (match.length > 9) {
        lines.push(`  … 共 ${match.length - 1} 个捕获组，仅显示前 8 个`);
      }
      details.push(lines.join('\n'));
    }
    preview += request.text.slice(cursor, match.index);
    preview += expand(request.replacement, match, MAX_PREVIEW - preview.length);
    cursor = end;
    if (!regex.global) {
      break;
    }
    // exec 对零宽匹配不会自动推进；Unicode 模式下跳过完整码点。
    if (match[0].length === 0) {
      const point = request.text.codePointAt(end) ?? 0;
      regex.lastIndex = end + (request.flags.includes('u') && point > 0xffff ? 2 : 1);
    }
    match = regex.exec(request.text);
  }
  preview += request.text.slice(cursor);
  if (preview.length > MAX_PREVIEW) {
    throw new Error('替换结果超过 32768 个字符，请缩短替换内容');
  }
  return { error: '', count: matches.length, details: details.join('\n\n'), matches: matches.join('\n'), preview: preview };
}

port.onmessage = (event: MessageEvents) => {
  try {
    const request: RegexLabRequest = event.data;
    port.postMessage(evaluate(request));
  } catch (e) {
    const failure: RegexLabResult = {
      error: (e as Error).message || '表达式无效，请检查语法', count: 0, details: '', matches: '', preview: ''
    };
    port.postMessage(failure);
  }
};
