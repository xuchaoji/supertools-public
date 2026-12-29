export const JSON_INPUT_LIMIT = 65536;
const MAX_DEPTH = 64;
const MAX_NODES = 5000;

// 前序排列；end 是子树之后的第一个下标，折叠时可直接跳过整个分支。
export class JsonLabNode {
  parent: number = -1;
  depth: number = 0;
  segment: string = '';
  value: string = '';
  count: number = 0;
  end: number = 0;
}

/** 一次扫描完成语法校验和排版。保留原始词法，不将数值转为浮点数，也不合并同名键。 */
export class JsonLabParser {
  nodes: JsonLabNode[] = [];
  private source: string = '';
  private pos: number = 0;
  private pretty: boolean = false;
  private parts: string[] = [];

  parse(source: string, pretty: boolean): string {
    this.source = source;
    this.pretty = pretty;
    this.pos = 0;
    this.nodes = [];
    this.parts = [];
    if (source.length > JSON_INPUT_LIMIT) {
      throw new Error(`输入超过 ${JSON_INPUT_LIMIT} 个字符，请缩短后重试`);
    }
    this.space();
    if (this.pos === source.length) {
      throw new Error('请先输入 JSON');
    }
    this.readValue(-1, 0, '');
    this.space();
    if (this.pos !== source.length) {
      this.fail('根值后有多余内容');
    }
    return this.parts.join('');
  }

  private fail(message: string): void {
    const lines = this.source.slice(0, this.pos).split(/\r\n|\r|\n/);
    throw new Error(`第 ${lines.length} 行，第 ${lines[lines.length - 1].length + 1} 列：${message}`);
  }

  private space(): void {
    while (this.pos < this.source.length) {
      const c = this.source.charAt(this.pos);
      if (c !== ' ' && c !== '\t' && c !== '\n' && c !== '\r') {
        break;
      }
      this.pos++;
    }
  }

  private readValue(parent: number, depth: number, segment: string): void {
    if (this.nodes.length >= MAX_NODES) {
      this.fail(`节点数不能超过 ${MAX_NODES}`);
    }
    const node = new JsonLabNode();
    node.parent = parent;
    node.depth = depth;
    node.segment = segment;
    const index = this.nodes.length;
    this.nodes.push(node);
    const c = this.source.charAt(this.pos);
    if (c === '{' || c === '[') {
      if (depth >= MAX_DEPTH) {
        this.fail(`嵌套不能超过 ${MAX_DEPTH} 层`);
      }
      node.value = c === '{' ? '{}' : '[]';
      this.container(index, node, c === '{');
    } else {
      const start = this.pos;
      if (c === '"') {
        this.readString();
      } else if (c === '-' || this.digit()) {
        this.readNumber();
      } else if (c === 't' || c === 'f' || c === 'n') {
        const word = c === 't' ? 'true' : (c === 'f' ? 'false' : 'null');
        for (let i = 0; i < word.length; i++) {
          if (this.source.charAt(this.pos) !== word.charAt(i)) {
            this.fail(`应为 ${word}`);
          }
          this.pos++;
        }
      } else {
        this.fail('此处需要 JSON 值');
      }
      node.value = this.source.slice(start, this.pos);
      this.parts.push(node.value);
    }
    node.end = this.nodes.length;
  }

  private container(index: number, node: JsonLabNode, objectMode: boolean): void {
    const close = objectMode ? '}' : ']';
    this.parts.push(this.source.charAt(this.pos++));
    this.space();
    while (this.source.charAt(this.pos) !== close) {
      if (node.count > 0) {
        if (this.source.charAt(this.pos) !== ',') {
          this.fail(`此处需要逗号或 ${close}`);
        }
        this.pos++;
        this.parts.push(',');
        this.space();
        if (this.source.charAt(this.pos) === close) {
          this.fail('末项后不能有逗号');
        }
      }
      if (this.pretty) {
        this.parts.push('\n' + '  '.repeat(node.depth + 1));
      }
      let segment = `[${node.count}]`;
      if (objectMode) {
        if (this.source.charAt(this.pos) !== '"') {
          this.fail('对象键名需要双引号');
        }
        const start = this.pos;
        this.readString();
        const key = this.source.slice(start, this.pos);
        segment = `[${key}]`;
        this.space();
        if (this.source.charAt(this.pos) !== ':') {
          this.fail('键名后需要冒号');
        }
        this.pos++;
        this.parts.push(key, this.pretty ? ': ' : ':');
        this.space();
      }
      this.readValue(index, node.depth + 1, segment);
      node.count++;
      this.space();
    }
    if (this.pretty && node.count > 0) {
      this.parts.push('\n' + '  '.repeat(node.depth));
    }
    this.parts.push(close);
    this.pos++;
  }

  private readString(): void {
    this.pos++;
    while (this.pos < this.source.length) {
      const c = this.source.charAt(this.pos);
      if (this.source.charCodeAt(this.pos) < 32) {
        this.fail('字符串中的控制字符需要转义');
      }
      this.pos++;
      if (c === '"') {
        return;
      }
      if (c !== '\\') {
        continue;
      }
      const escapeCode = this.source.charAt(this.pos);
      if (escapeCode === 'u') {
        this.pos++;
        for (let i = 0; i < 4; i++) {
          if (!/[0-9a-fA-F]/.test(this.source.charAt(this.pos))) {
            this.fail('Unicode 转义需要四位十六进制数');
          }
          this.pos++;
        }
      } else if (escapeCode !== '' && '"\\/bfnrt'.includes(escapeCode)) {
        this.pos++;
      } else {
        this.fail('无效的字符串转义');
      }
    }
    this.fail('字符串缺少结束双引号');
  }

  private digit(): boolean {
    const code = this.source.charCodeAt(this.pos);
    return code >= 48 && code <= 57;
  }

  private digits(): void {
    if (!this.digit()) {
      this.fail('此处需要数字');
    }
    while (this.digit()) {
      this.pos++;
    }
  }

  private readNumber(): void {
    if (this.source.charAt(this.pos) === '-') {
      this.pos++;
    }
    if (this.source.charAt(this.pos) === '0') {
      this.pos++;
      if (this.digit()) {
        this.fail('整数部分不能有前导零');
      }
    } else {
      this.digits();
    }
    if (this.source.charAt(this.pos) === '.') {
      this.pos++;
      this.digits();
    }
    const exp = this.source.charAt(this.pos);
    if (exp === 'e' || exp === 'E') {
      this.pos++;
      const sign = this.source.charAt(this.pos);
      if (sign === '+' || sign === '-') {
        this.pos++;
      }
      this.digits();
    }
  }
}

// 只在复制时拼接完整路径，避免一个超长键被重复保存到所有后代节点。
export function jsonLabPath(nodes: JsonLabNode[], index: number): string {
  const segments: string[] = [];
  while (index >= 0) {
    segments.push(nodes[index].segment);
    index = nodes[index].parent;
  }
  return '$' + segments.reverse().join('');
}
