// B10: the code fence's name and colors (chat-ui native/code.tsx with Prism's oneDark and
// oneLight). Prism has a grammar per language; this is what a phone screen tells apart at caption
// size — comments, strings, numbers, keywords and called names — from one scanner per family.
// A block too long to color in one breath, or in a language without a family here, stays plain.
// Pure: no ArkUI, so a test can replay it.

/** One piece of code with what it is: '' is plain, then comment | string | number | keyword | function. */
export interface CodeToken {
  text: string;
  kind: string;
}

/** Above this many characters the block draws plain: thousands of spans would cost more than they tell. */
const MAX_HIGHLIGHT_CHARS: number = 16000;

const HASH_COMMENT: string[] = ['python', 'py', 'shell', 'sh', 'bash', 'zsh', 'yaml', 'yml', 'toml', 'ruby', 'rb',
  'elixir', 'ex', 'exs', 'dockerfile', 'makefile', 'r', 'perl', 'pl', 'powershell', 'ps1', 'ini', 'properties'];
const C_FAMILY: string[] = ['js', 'javascript', 'jsx', 'ts', 'typescript', 'tsx', 'mjs', 'cjs', 'java', 'kotlin',
  'kt', 'swift', 'c', 'cpp', 'c++', 'h', 'hpp', 'cs', 'csharp', 'go', 'golang', 'rs', 'rust', 'php', 'scala',
  'dart', 'json', 'json5', 'jsonc', 'jsonc', 'groovy', 'gradle', 'vue', 'svelte'];
const SQL_FAMILY: string[] = ['sql', 'mysql', 'postgres', 'postgresql', 'sqlite', 'plpgsql'];

const KEYWORDS: string =
  'import|from|export|default|const|let|var|function|return|if|else|for|while|do|switch|case|break|continue|'
  + 'new|class|extends|implements|interface|enum|public|private|protected|static|final|async|await|try|catch|'
  + 'finally|throw|throws|typeof|instanceof|in|of|void|delete|yield|package|namespace|struct|type|fn|pub|use|'
  + 'mut|impl|trait|match|def|lambda|fun|val|null|undefined|true|false|this|super|self|require|module';

const C_PATTERN = new RegExp(
  `(//[^\\n]*|/\\*[\\s\\S]*?\\*/)|("(?:\\\\.|[^"\\\\\\n])*"|'(?:\\\\.|[^'\\\\\\n])*'|\`(?:\\\\.|[^\`\\\\])*\`)`
  + `|\\b(\\d[\\d_]*(?:\\.\\d+)?(?:e[+-]?\\d+)?[a-z]*)\\b|\\b(${KEYWORDS})\\b|([A-Za-z_$][\\w$]*)(?=\\s*\\()`,
  'gi');
const HASH_PATTERN = new RegExp(
  `((?<![&\\w])#[^\\n]*)|("(?:\\\\.|[^"\\\\\\n])*"|'(?:\\\\.|[^'\\\\\\n])*')`
  + `|\\b(\\d[\\d_]*(?:\\.\\d+)?(?:e[+-]?\\d+)?)\\b|\\b(${KEYWORDS}|not|and|or|elif|except|with|as|pass|raise)\\b`
  + `|([A-Za-z_][\\w]*)(?=\\s*\\()`,
  'gi');
const SQL_PATTERN = new RegExp(
  `(--[^\\n]*|/\\*[\\s\\S]*?\\*/)|('(?:''|[^'\\n])*')|\\b(\\d+(?:\\.\\d+)?)\\b`
  + `|\\b(select|from|where|insert|into|values|update|set|delete|create|table|index|drop|alter|join|left|right|inner|`
  + `outer|on|group|by|order|having|limit|offset|union|all|distinct|as|and|or|not|null|primary|key|references|`
  + `default|unique|case|when|then|else|end|with|returning|exists|between|like|in|is)\\b`,
  'gi');

/** The fence's language as one lowercase word: `Python 3` and `ts {% raw %}` read as `python` and `ts`. */
export function codeLanguage(language: string): string {
  return language.trim().toLowerCase().split(/\s+/)[0] ?? '';
}

/** The name the block shows above its code, or empty for a fence that names none. */
export function codeLanguageLabel(language: string): string {
  const name: string = codeLanguage(language);
  if (name === '') {
    return '';
  }
  if (name === 'c++') {
    return 'C++';
  }
  if (name === 'cs') {
    return 'C#';
  }
  if (name === 'sh' || name === 'bash' || name === 'zsh') {
    return 'Shell';
  }
  if (name === 'yml') {
    return 'YAML';
  }
  if (name === 'py') {
    return 'Python';
  }
  if (name === 'js') {
    return 'JavaScript';
  }
  if (name === 'ts') {
    return 'TypeScript';
  }
  if (name === 'json' || name === 'jsonc' || name === 'json5') {
    return 'JSON';
  }
  if (name === 'txt' || name === 'plaintext') {
    return 'Text';
  }
  return name.toUpperCase().slice(0, 1) + name.slice(1);
}

/** Plain-text drafts wrap, but diagrams need fixed-width columns and horizontal scrolling. */
export function isProseFence(language: string, code: string): boolean {
  if (!['text', 'txt', 'plaintext'].includes(codeLanguage(language))) {
    return false;
  }
  let drawingLines: number = 0;
  for (const line of code.split('\n')) {
    if (/[\u2500-\u257f]|\+[-=]{2,}\+|\|.*\|/.test(line)) {
      drawingLines += 1;
      if (drawingLines === 2) {
        return false;
      }
    }
  }
  return true;
}

function patternFor(language: string): RegExp | null {
  const name: string = codeLanguage(language);
  if (C_FAMILY.includes(name)) {
    return C_PATTERN;
  }
  if (HASH_COMMENT.includes(name)) {
    return HASH_PATTERN;
  }
  if (SQL_FAMILY.includes(name)) {
    return SQL_PATTERN;
  }
  return null;
}

/** The code as colored pieces. Plain for a language without a scanner here, or past the size cap. */
export function highlightCode(code: string, language: string): CodeToken[] {
  const pattern: RegExp | null = patternFor(language);
  const tokens: CodeToken[] = [];
  if (pattern === null || code.length > MAX_HIGHLIGHT_CHARS) {
    tokens.push({ text: code, kind: '' });
    return tokens;
  }
  const kinds: string[] = ['comment', 'string', 'number', 'keyword', 'function'];
  let cursor: number = 0;
  let match: RegExpExecArray | null = pattern.exec(code);
  while (match !== null) {
    const start: number = match.index;
    if (start > cursor) {
      tokens.push({ text: code.slice(cursor, start), kind: '' });
    }
    let kind: string = '';
    let end: number = match.index + match[0].length;
    for (let group = 1; group <= kinds.length; group += 1) {
      if (match[group] !== undefined) {
        kind = kinds[group - 1];
        break;
      }
    }
    tokens.push({ text: code.slice(start, end), kind: kind });
    cursor = end;
    if (match[0].length === 0) {
      break;
    }
    match = pattern.exec(code);
  }
  if (cursor < code.length) {
    tokens.push({ text: code.slice(cursor), kind: '' });
  }
  return tokens;
}

/** Prism's color for a kind, by appearance; undefined is the text's own color. */
export function codeTokenColor(kind: string, dark: boolean): string | undefined {
  if (kind === 'comment') {
    return dark ? '#7f848e' : '#a0a1a7';
  }
  if (kind === 'string') {
    return dark ? '#98c379' : '#50a14f';
  }
  if (kind === 'number') {
    return dark ? '#d19a66' : '#986801';
  }
  if (kind === 'keyword') {
    return dark ? '#c678dd' : '#a626a4';
  }
  if (kind === 'function') {
    return dark ? '#61afef' : '#4078f2';
  }
  return undefined;
}
