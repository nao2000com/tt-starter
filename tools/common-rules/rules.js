// Checks shared rules and puts them into a project.
//   check <folder>                                   for the authors: the folder with the rules
//   inspect <cache> <commit> [<project>]             for the launcher: checks one commit
//   issue <cache> <commit>                           prints the text that tells the administrators
//   import <cache> <commit> <url> <project> <folder> puts a checked commit into a work folder
//   place-tools <folder>                             writes the software of the imported rules again
//   remove <folder>                                  takes the rules out of a work folder
//   status <project>                                 tells what main uses
// <cache> has the bare repository repo.git and one result for each checked commit.
// <project> is a repository whose origin/main is compared; <folder> is a work folder of it.
const { execFileSync, spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { check, limits, looksSecret } = require('./check');
const { review, LoginNeeded } = require('./review');
const { resolveTools, toolFiles } = require('./tools');

const copy = 'shared/common-rules';
const policy = 'prompts/manifest/code_content/policies/common-rules.md';
const generated = '.claude/rules/common-rules.md';
const toolsFolder = '.devcontainer/common-tools';

const sha256 = (data) => crypto.createHash('sha256').update(data).digest('hex');
// A result counts only for the checker that produced it.
const checker = sha256(['check.js', 'review.js', 'rules.js', 'tools.js'].map((name) => sha256(fs.readFileSync(path.join(__dirname, name)))).join());
const git = (repository, ...args) => execFileSync('git', ['-C', repository, ...args], { maxBuffer: 1 << 28, stdio: ['ignore', 'pipe', 'ignore'] });

// Reads git objects without a checkout, so that links and file modes are seen as they are.
function readCommit(repository, commit, folder) {
  const list = git(repository, 'ls-tree', '-r', '-z', '-l', '--full-tree', commit, '--', `${folder}/`).toString('utf8').split('\0').filter(Boolean);
  return list.slice(0, limits.files + 1).map((line) => {
    const [, mode, type, id, size, name] = /^(\d+) (\w+) (\w+) +(\S+)\t([\s\S]*)$/.exec(line);
    const length = Number(size) || 0;
    // Too large files are reported by their size, so there is no need to read them.
    const data = type === 'blob' && length <= limits.total ? git(repository, 'cat-file', 'blob', id) : Buffer.alloc(0);
    return { name: name.slice(folder.length + 1), mode, size: length, data };
  });
}

function readFolder(root) {
  return fs.readdirSync(root, { recursive: true, withFileTypes: true }).filter((entry) => !entry.isDirectory()).map((entry) => {
    const file = path.join(entry.parentPath, entry.name);
    const link = entry.isSymbolicLink();
    return {
      name: path.relative(root, file).replaceAll(path.sep, '/'),
      mode: link ? '120000' : fs.statSync(file).mode & 0o111 ? '100755' : '100644',
      data: link ? Buffer.alloc(0) : fs.readFileSync(file),
    };
  });
}

const contentHash = (entries) => sha256(entries.map(({ name, data }) => `${name}\0${sha256(data)}`).sort().join('\n'));

// The mechanical check comes first; the AI sees only what passed it.
async function examine(entries) {
  const { title, findings, tools, files } = check(entries);
  const result = { title, files, hash: contentHash(entries), checkedAt: new Date().toISOString() };
  if (findings.length) {
    return { ...result, ai: '', summary: '', findings, verdict: findings.some((finding) => finding.level === 'danger') ? 'danger' : 'format' };
  }
  if (tools) {
    const { problems, ...resolved } = await resolveTools(tools);
    if (problems.length) {
      return { ...result, ai: '', summary: '', verdict: 'format', findings: problems.map((reason) => ({ level: 'format', file: 'tools.json', line: 0, reason })) };
    }
    Object.assign(result, resolved);
  }
  const { verdict, findings: found, summary, ai } = await review(entries.map(({ name, data }) => ({ name, text: data.toString('utf8') })));
  // An answer must not carry a secret value into an issue.
  const clean = (text) => (looksSecret(text) ? '（値を省略しました）' : text);
  return { ...result, ai, summary: clean(summary), verdict, findings: found.map((finding) => ({ ...finding, reason: clean(finding.reason) })) };
}

const words = { ok: '問題なし', format: '形式の誤り', concern: '気になる', danger: '危険' };
const oneLine = (text) => String(text).replace(/[\s\p{Cc}\p{Cf}\u2028\u2029]+/gu, ' ').trim();
const place = (finding) => [finding.file, finding.line > 0 && `${finding.line} 行目`].filter(Boolean).join(' ') || '全体';

const recordFile = (cache, commit) => path.join(cache, `${commit}.json`);
function readRecord(cache, commit) {
  try {
    const record = JSON.parse(fs.readFileSync(recordFile(cache, commit), 'utf8'));
    return record.checker === checker ? record : undefined;
  } catch { return undefined; }
}

function currentRules(project) {
  const entries = readCommit(project, 'origin/main', copy);
  const mark = entries.find((entry) => entry.name === '.source.json');
  if (!mark) return undefined;
  let source = {};
  try { source = JSON.parse(mark.data.toString('utf8')); } catch { /* changed by hand */ }
  const files = entries.filter((entry) => entry !== mark);
  return { source, files, hash: contentHash(files) };
}

function writeEntries(root, entries) {
  for (const { name, data } of entries) {
    const file = path.join(root, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, data);
  }
}

function difference(before, after) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rules-'));
  for (const [name, entries] of [['a', before], ['b', after]]) { fs.mkdirSync(path.join(root, name)); writeEntries(path.join(root, name), entries); }
  const { stdout } = spawnSync('git', ['-c', 'core.quotePath=false', 'diff', '--no-index', '--no-color', '--no-ext-diff', '--no-prefix', 'a', 'b'], { cwd: root, encoding: 'utf8', maxBuffer: 1 << 26 });
  fs.rmSync(root, { recursive: true, force: true });
  return stdout.split('\n').filter((line) => !/^(?:diff --git|index |new file mode|deleted file mode)/.test(line)).join('\n');
}

async function inspect(cache, commit, project) {
  const entries = readCommit(path.join(cache, 'repo.git'), commit, 'rules');
  // Not a repository with common rules, so there is nobody to tell.
  if (!entries.length) throw new Error('このリポジトリに、共通ルール（rules フォルダー）はありません。');
  let record = readRecord(cache, commit);
  if (!record) {
    record = { ...await examine(entries), checker, commit };
    fs.writeFileSync(recordFile(cache, commit), JSON.stringify(record, null, 2));
  }
  const print = (key, value) => console.log(`${key}=${oneLine(value)}`);
  print('commit', commit); print('verdict', record.verdict); print('word', words[record.verdict]);
  print('name', record.title); print('ai', record.ai); print('summary', record.summary);
  for (const finding of record.findings) print('finding', `${place(finding)}: ${finding.reason}`);
  if (record.verdict !== 'ok') return;
  for (const file of record.files) print('file', file);
  for (const tool of record.shown ?? []) print('tool', tool);
  const current = project && currentRules(project);
  if (current) {
    print('changed', current.hash === record.hash ? 'no' : 'yes');
    print('modified', current.source.hash === current.hash ? 'no' : 'yes');
  }
  const text = current ? difference(current.files, entries)
    : entries.map(({ name, data }) => `===== ${name} =====\n${data.toString('utf8').trimEnd()}\n`).join('\n');
  for (const line of text.split(/\r?\n/)) console.log(`text=${line}`);
}

// The findings can quote the rules, so nothing in them may work as a mention, a link or markup.
function plain(text) {
  return oneLine(text).slice(0, 300).replace(/@/g, '＠').replace(/:\/\//g, '：//').replace(/[\\`*_{}[\]()<>#+!|~$&^=-]/g, '\\$&');
}
function issue(cache, commit) {
  const record = readRecord(cache, commit);
  if (!record || record.verdict === 'ok') throw new Error('知らせる結果がありません。');
  const shown = record.findings.slice(0, 30);
  return {
    title: `共通ルールの検査で止まりました（${commit.slice(0, 12)}）`,
    body: ['Tokotachi ランチャーの検査で問題が見つかったため、この版の共通ルールは取り込まれていません。', '',
      `- 版: ${commit}`, `- 結果: ${words[record.verdict]}`, `- 調べ方: ${record.ai ? `AI（${record.ai}）` : '機械の検査'}`, '',
      '見つかったこと:', '', ...shown.map((finding) => `- ${plain(place(finding))}: ${plain(finding.reason)}`),
      ...(record.findings.length > shown.length ? [`- ほか ${record.findings.length - shown.length} 件`] : []), '',
      '身に覚えのない変更なら、だれがいつ入れたかを確認し、アカウントの乗っ取りも疑ってください。',
      '誤った判定と思われる場合は、文章を直して main に取り込むと、新しい版として検査されます。'].join('\n'),
  };
}

function policyText(title, index, names) {
  // The AI starts at the top of the project, so the paths have to work from there.
  const located = index.replace(/(?<![\p{L}\p{N}_/.-])(\.\/)?((?:docs|examples)\/[\p{L}\p{M}\p{N}._/-]*[\p{L}\p{M}\p{N}_])/gu, (whole, _, found) =>
    (names.some((name) => name === found || name.startsWith(`${found}/`)) ? `${copy}/${found}` : whole));
  return `---
apiVersion: agent.meta/v1
kind: policy
id: common-rules
uid: 8f224ee7-0a63-4e7a-a7a5-891cdf8548df
title: "Common rules of the organization"
scope: project
activation:
  mode: always
---
# 組織の共通ルールの使い方

「${title}」を、このプロジェクトに取り込んでいます。写しは \`${copy}/\` にあります。文書の中の \`docs/\` と \`examples/\` も、このフォルダーの中を指します。

- 下の目次が指定する作業の前に、必ずその文書を読む。関係のない文書は読まなくてよい。
- 仕様書と実装計画には「確認した共通ルール」の見出しを設け、読んだ文書と、ルールに合わない点を書く。合わない点は、進める前に利用者へ知らせる。
- ルールに書いていないことが必要なときは、推測で決めずに質問する。
- \`${copy}/\` とこのファイルは直接直さない。変更は、共通ルールのリポジトリで行う。

${located.trim()}
`;
}

// Links in a work folder must not lead the writing somewhere else.
function insideOf(folder, name) {
  const root = fs.realpathSync(folder);
  let current = root;
  for (const part of name.split('/')) {
    current = path.join(current, part);
    if (fs.lstatSync(current, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error(`リンクになっているため、書き込めません: ${name}`);
  }
  return current;
}

function importRules(cache, commit, url, folder) {
  const record = readRecord(cache, commit);
  if (record?.verdict !== 'ok') throw new Error('検査に通っていない版は取り込めません。');
  const repository = path.join(cache, 'repo.git');
  const entries = readCommit(repository, commit, 'rules');
  if (contentHash(entries) !== record.hash || check(entries).findings.length) throw new Error('検査した内容と一致しません。');
  const target = insideOf(folder, copy);
  const rule = insideOf(folder, policy);
  if (!fs.existsSync(path.join(folder, 'prompts/manifest/code_content'))) throw new Error('このプロジェクトには、AI のルールを置く場所がありません。');
  fs.rmSync(target, { recursive: true, force: true });
  writeEntries(target, entries);
  const { hash, ai, checkedAt, tools } = record;
  fs.writeFileSync(path.join(target, '.source.json'), `${JSON.stringify({ url, commit, hash, checkedBy: ai, checkedAt, tools }, null, 2)}\n`);
  placeTools(folder);
  fs.mkdirSync(path.dirname(rule), { recursive: true });
  fs.writeFileSync(rule, policyText(record.title, entries.find((entry) => entry.name === 'index.md').data.toString('utf8'), record.files));
}

// Writes the list of software where the development environment reads it. An older environment
// has no place for it, and gets the list when it is updated.
function placeTools(folder) {
  const target = insideOf(folder, toolsFolder);
  if (!fs.existsSync(target)) return;
  let tools;
  try { ({ tools } = JSON.parse(fs.readFileSync(path.join(folder, copy, '.source.json'), 'utf8'))); } catch { /* no common rules */ }
  for (const [name, text] of Object.entries(toolFiles(tools))) fs.writeFileSync(insideOf(folder, `${toolsFolder}/${name}`), text);
}

function removeRules(folder) {
  for (const name of [copy, policy, generated]) fs.rmSync(insideOf(folder, name), { recursive: true, force: true });
  placeTools(folder);
}

function status(project) {
  const current = currentRules(project);
  if (!current) { console.log('used=no'); return; }
  console.log(`used=yes\nurl=${oneLine(current.source.url ?? '')}\ncommit=${oneLine(current.source.commit ?? '')}\nchecked=${oneLine(current.source.checkedAt ?? '').slice(0, 10)}`);
  console.log(`imported=${oneLine(current.source.hash ?? '')}\nmodified=${current.source.hash === current.hash ? 'no' : 'yes'}`);
}

async function checkForAuthor(root) {
  const result = await examine(readFolder(root));
  console.log(`結果: ${words[result.verdict]}${result.ai ? `（AI: ${result.ai}）` : '（機械の検査。直してから、もう一度検査すると AI も調べます）'}`);
  if (result.summary) console.log(`内容: ${result.summary}`);
  if (result.shown?.length) console.log(`ソフト: ${result.shown.join('、')}`);
  for (const finding of result.findings) console.log(`- ${place(finding)}: ${finding.reason}`);
  if (result.verdict !== 'ok') process.exitCode = 1;
}

const commands = {
  check: checkForAuthor, inspect, status, remove: removeRules, 'place-tools': placeTools,
  issue: (cache, commit) => console.log(JSON.stringify(issue(cache, commit))),
  import: importRules,
  hash: (repository, commit) => console.log(contentHash(readCommit(repository, commit, 'rules'))),
};

module.exports = { plain, policyText, contentHash, readFolder, examine };

if (require.main === module) {
  const [name, ...args] = process.argv.slice(2);
  Promise.resolve().then(() => {
    if (!Object.hasOwn(commands, name)) throw new Error('使い方: node rules.js check <rules のフォルダー>');
    return commands[name](...args);
  }).catch((error) => {
    console.log(error.message);
    process.exitCode = error instanceof LoginNeeded ? 13 : 1;
  });
}
