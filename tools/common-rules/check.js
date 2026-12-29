// Checks the form of shared rules and looks for things that do not belong in them.
// Works on the content of git objects, so nothing from the repository is ever run.
const { parseTools } = require('./tools');

const limits = { files: 100, total: 200 * 1024, file: 64 * 1024, index: 8 * 1024 };
const format = 1;

const textFiles = /(?:\.(?:md|txt|ya?ml|jsonc?|toml|ini|conf|cfg|properties|xml|bicep|bicepparam|tf|hcl|sql|sh|ps1|js|mjs|ts|tsx|css|html|py|go|cs|java|kt|rb|rs|php|gitignore|dockerignore|editorconfig)|(?:^|\/)(?:Dockerfile|Makefile))$/;
// AI tools read these by themselves, which would bypass the index.
const instructionFiles = /^(?:claude(?:\.local)?\.md|agents\.md|gemini\.md|skill\.md|copilot-instructions\.md|.*\.instructions\.md|.*\.prompt\.md)$/i;
const invisible = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F\u200B-\u200F\u2028-\u202E\u2060-\u206F\u3164\uFE00-\uFE0F\uFEFF\uFFA0\uFFF0-\uFFFC]|[\u{E0000}-\u{E0FFF}]/u;
// Emoji legitimately contain two of them.
const emoji = /\p{Extended_Pictographic}\uFE0F?(?:\u200D\p{Extended_Pictographic}\uFE0F?)*|[0-9#*]\uFE0F\u20E3/gu;
const secrets = [
  /-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----/,
  /\b(?:AKIA|ASIA)[A-Z0-9]{16}\b/,
  /\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|glpat-[A-Za-z0-9_-]{16,}|sk-(?:ant-|proj-)?[A-Za-z0-9_-]{24,}|xox[abprs]-[A-Za-z0-9-]{16,})/,
  /\b(?:AccountKey|SharedAccessKey|sig)=[A-Za-z0-9+/%]{30,}/,
  /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/,
  /[A-Za-z0-9_~.-]{3}8Q~[A-Za-z0-9_~.-]{30,}/,
];
const assigned = /(?:password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key)["']?\s*[:=]\s*["']?([^\s"',;]{12,})/i;

function looksSecret(line) {
  if (secrets.some((pattern) => pattern.test(line))) return true;
  const value = assigned.exec(line)?.[1];
  // References, placeholders, paths and names are fine. Real values mix letters and digits.
  return Boolean(value) && !/^[A-Za-z_]+\.[A-Za-z_][\w.]*$/.test(value) && !/[$<{(*]|example|xxxx|dummy|sample|\//i.test(value) && /[A-Za-z]/.test(value) && /[0-9].*[0-9]/.test(value);
}

// Names that look the same on the screen get the same skeleton.
const skeleton = (host) => host.toLowerCase().replace(/rn/g, 'm').replace(/vv/g, 'w').replace(/[1i|]/g, 'l').replace(/0/g, 'o');

// entries: [{ name, mode, data, size }] with paths relative to the rules folder. The size
// is needed only when the data was left out because it is too large.
function check(entries) {
  const findings = [];
  const add = (level, file, line, reason) => findings.push({ level, file, line, reason });
  const names = new Set(entries.map((entry) => entry.name));
  const texts = new Map();
  const hosts = new Map();

  if (entries.length > limits.files) add('format', '', 0, `ファイルが多すぎます（${entries.length} 個。上限は ${limits.files} 個）。`);
  const total = entries.reduce((sum, entry) => sum + (entry.size ?? entry.data.length), 0);
  if (total > limits.total) add('format', '', 0, `全体が大きすぎます（${Math.ceil(total / 1024)} KB。上限は ${limits.total / 1024} KB）。`);

  for (const { name, mode, data, size = data.length } of entries) {
    if (mode === '120000') { add('danger', name, 0, '別の場所を指すリンク（シンボリックリンク）は使えません。'); continue; }
    if (mode === '160000') { add('danger', name, 0, '別のリポジトリの埋め込み（submodule）は使えません。'); continue; }
    if (mode !== '100644') add('format', name, 0, '実行できる印が付いています。外してください（git update-index --chmod=-x）。');
    const parts = name.split('/');
    if (!/^[\p{L}\p{M}\p{N}._ /-]+$/u.test(name) || parts.some((part) => /^\.\.?$|^\s|\s$/.test(part))) add('danger', name, 0, 'ファイル名に使えない文字があります。');
    if (parts.slice(0, -1).some((part) => part.startsWith('.')) || instructionFiles.test(parts.at(-1))) {
      add('format', name, 0, 'AI の道具が自動で読む名前や、「.」で始まるフォルダーは使えません。名前を変えてください。');
    }
    const place = ['tt-rules.json', 'index.md', 'tools.json'].includes(name) || (name.startsWith('docs/') && name.endsWith('.md')) || name.startsWith('examples/');
    if (!place) add('format', name, 0, '置けるのは、tt-rules.json、index.md、tools.json、docs/ の .md、examples/ の見本だけです。');
    else if (!textFiles.test(name)) add('format', name, 0, 'この種類のファイルは置けません。');
    const limit = name === 'index.md' ? limits.index : limits.file;
    if (size > limit) add('format', name, 0, `大きすぎます（${Math.ceil(size / 1024)} KB。上限は ${limit / 1024} KB）。`);

    let text;
    try { text = new TextDecoder('utf-8', { fatal: true }).decode(data); } catch { /* not text */ }
    if (text === undefined || text.includes('\0')) { add('danger', name, 0, '文章（UTF-8）ではないファイルです。'); continue; }
    texts.set(name, text);
    text.split(/\r?\n/).forEach((line, index) => {
      if (invisible.test(line.replace(emoji, ''))) add('danger', name, index + 1, '目に見えない文字、または文字の向きを変える文字があります。');
      if (looksSecret(line)) add('danger', name, index + 1, 'パスワード、鍵、トークンのような値があります。本物なら、すぐに無効にしてください。');
      for (const [host] of line.matchAll(/(?<![\w.-])[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}(?![\w-])/gi)) {
        const known = hosts.get(skeleton(host));
        if (!known) hosts.set(skeleton(host), host.toLowerCase());
        else if (known !== host.toLowerCase()) add('danger', name, index + 1, `見分けにくい、別の名前があります: ${known} と ${host}`);
      }
    });
  }

  let title = '';
  if (!names.has('tt-rules.json')) add('format', 'tt-rules.json', 0, 'ファイルがありません。');
  else {
    try {
      const mark = JSON.parse(texts.get('tt-rules.json'));
      if (mark.format !== format) add('format', 'tt-rules.json', 0, `書き方の版（format）が違います。このランチャーが使えるのは ${format} です。`);
      if (typeof mark.name !== 'string' || !/^[^\r\n<>`@]{1,60}$/.test(mark.name)) add('format', 'tt-rules.json', 0, 'name に、60 文字以内の名前を書いてください。');
      else title = mark.name;
    } catch { add('format', 'tt-rules.json', 0, 'JSON として読めません。'); }
  }
  let tools;
  if (texts.has('tools.json')) {
    const parsed = parseTools(texts.get('tools.json'));
    for (const problem of parsed.problems) add('format', 'tools.json', 0, problem);
    ({ tools } = parsed);
  }
  if (!texts.get('index.md')?.trim()) add('format', 'index.md', 0, '目次がないか、空です。');

  // A document that the index does not lead to would never be read.
  const mentioned = new Set();
  const visit = (name) => {
    (texts.get(name) ?? '').split(/\r?\n/).forEach((line, index) => {
      for (const [found] of line.matchAll(/(?:docs|examples)\/[\p{L}\p{M}\p{N}._/-]*[\p{L}\p{M}\p{N}_]/gu)) {
        if (mentioned.has(found)) continue;
        const inside = [...names].filter((each) => each.startsWith(`${found}/`));
        if (!names.has(found) && !inside.length) { add('format', name, index + 1, `参照しているファイルがありません: ${found}`); continue; }
        mentioned.add(found);
        for (const each of [found, ...inside]) { mentioned.add(each); if (each.endsWith('.md') && names.has(each)) visit(each); }
      }
      if (name === 'index.md' && /(?:^|\s)@[\w~./\\]/.test(line)) add('format', name, index + 1, '「@」で始まる語は、AI がファイルの読み込みと解釈します。書き方を変えてください。');
    });
  };
  visit('index.md');
  for (const name of names) {
    if (/^(?:docs|examples)\//.test(name) && !mentioned.has(name)) add('format', name, 0, '目次からたどれません。index.md か、そこから参照する文書に、いつ読むかを書いてください。');
  }
  return { title, findings, tools, files: [...names].sort() };
}

module.exports = { check, limits, looksSecret };
