// Brings the development environment of an existing project up to date with tt-starter.
//   state <template repository> <project>                  what an update of origin/main would do
//   merge <template repository> <folder> [replace]         changes the files in a work folder
// Own changes of a project are kept. "replace" takes the files of tt-starter where both sides
// changed the same place. Exit code 3: such files exist, and nothing was changed.
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
// The launcher mounts the checker of the common rules here.
const { toolFiles } = require('/checker/tools.js');

const mark = '.devcontainer/.tt-starter';
// The launcher writes these from the common rules, so only their first version comes from here.
const written = ['.devcontainer/common-tools/packages.txt', '.devcontainer/common-tools/devcontainer-feature.json'];
const rulesProject = 'rules/tt-rules.json';

const git = (repository, ...args) => execFileSync('git', ['-C', repository, ...args], { maxBuffer: 1 << 28, stdio: ['ignore', 'pipe', 'ignore'] });

// Where a file of tt-starter is in a project, or nothing when it does not belong there.
function placeOf(name, ownsRules) {
  if (name === 'LICENSE') return '.devcontainer/LICENSE';
  if (name.startsWith('.devcontainer/') || ['.gitignore', '.gitattributes', '.github/copilot-instructions.md'].includes(name)) return name;
  if (!ownsRules) return undefined;
  if (name.startsWith('tools/common-rules/')) return name;
  // The rules themselves belong to the organization.
  if (name.startsWith('templates/common-rules/') && !name.startsWith('templates/common-rules/rules/')) return name.slice('templates/common-rules/'.length);
  return undefined;
}

// Returns a map from the place in the project to { mode, id }.
function readTree(repository, commit, ownsRules) {
  const files = new Map();
  for (const line of git(repository, 'ls-tree', '-r', '-z', '--full-tree', commit).toString('utf8').split('\0').filter(Boolean)) {
    const [, mode, type, id, name] = /^(\d+) (\w+) (\w+)\t([\s\S]*)$/.exec(line);
    const place = type === 'blob' && mode.startsWith('100') && placeOf(name, ownsRules);
    if (!place) continue;
    files.set(place, { mode, id });
    // Copied when the project was made.
    if (name === '.devcontainer/claude-settings.json') files.set('.claude/settings.json', { mode, id });
  }
  return files;
}
function readProject(repository, commit) {
  return new Map(git(repository, 'ls-tree', '-r', '-z', '--full-tree', commit).toString('utf8').split('\0').filter(Boolean).map((line) => {
    const [, mode, id, name] = /^(\d+) \w+ (\w+)\t([\s\S]*)$/.exec(line);
    return [name, { mode, id }];
  }));
}

const same = (a, b) => a?.id === b?.id;

// The version of tt-starter that the project was made from. Older projects did not note it, so
// the version with the fewest differences is taken.
function findBase(template, project, commit, ours, ownsRules) {
  if (ours.has(mark)) {
    const noted = git(project, 'show', `${commit}:${mark}`).toString('utf8').trim();
    if (/^[0-9a-f]{40,64}$/.test(noted) && spawnSync('git', ['-C', template, 'cat-file', '-e', `${noted}^{commit}`]).status === 0) return noted;
  }
  let best; let least = Infinity;
  for (const each of git(template, 'log', '--format=%H', 'main').toString('utf8').trim().split('\n')) {
    const files = readTree(template, each, ownsRules);
    const differences = [...files].filter(([name, file]) => !same(file, ours.get(name))).length;
    if (differences < least) { best = each; least = differences; }
  }
  return best;
}

function mergeText(ours, base, theirs) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'merge-'));
  try {
    const names = ['ours', 'base', 'theirs'].map((name) => path.join(root, name));
    [ours, base, theirs].forEach((data, index) => fs.writeFileSync(names[index], data));
    const { status, stdout } = spawnSync('git', ['merge-file', '-p', ...names], { maxBuffer: 1 << 28 });
    return status === 0 ? stdout : undefined;
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
}

// Decides for every file. changes: place -> { data, mode } or null to delete it.
function plan(template, project, commit) {
  const ours = readProject(project, commit);
  const ownsRules = ours.has(rulesProject);
  const latest = git(template, 'rev-parse', 'main').toString('utf8').trim();
  const base = findBase(template, project, commit, ours, ownsRules);
  const before = readTree(template, base, ownsRules);
  const after = readTree(template, latest, ownsRules);
  const changes = new Map(); const conflicts = [];
  const take = (file) => ({ data: git(template, 'cat-file', 'blob', file.id), mode: file.mode });
  for (const name of new Set([...before.keys(), ...after.keys()])) {
    const [mine, old, next] = [ours.get(name), before.get(name), after.get(name)];
    if (same(mine, next) || (mine && written.includes(name))) continue;
    if (!mine) changes.set(name, take(next));
    else if (same(mine, old)) changes.set(name, next ? take(next) : null);
    else if (same(old, next) || !next) continue;
    else {
      const [text, former, newer] = [git(project, 'cat-file', 'blob', mine.id), old ? git(template, 'cat-file', 'blob', old.id) : Buffer.alloc(0), take(next)];
      const data = mergeText(text, former, newer.data);
      if (data === undefined) { conflicts.push(name); changes.set(name, newer); }
      else if (!data.equals(text)) changes.set(name, { data, mode: next.mode });
    }
  }
  return { ours, latest, changes, conflicts };
}

function mergedText(project, { ours, changes }, name) {
  if (changes.has(name)) return changes.get(name)?.data.toString('utf8') ?? '';
  return ours.has(name) ? git(project, 'cat-file', 'blob', ours.get(name).id).toString('utf8') : '';
}

function state(template, project) {
  const result = plan(template, project, 'origin/main');
  let tools;
  try { ({ tools } = JSON.parse(git(project, 'show', 'origin/main:shared/common-rules/.source.json').toString('utf8'))); } catch { /* no common rules */ }
  // Differs when the rules and the environment were updated in separate branches.
  const outdated = Object.entries(toolFiles(tools)).some(([name, text]) => {
    const file = result.ours.get(`.devcontainer/common-tools/${name}`);
    return file && git(project, 'cat-file', 'blob', file.id).toString('utf8') !== text;
  });
  console.log(`environment=${result.changes.size || outdated ? 'old' : 'latest'}\nversion=${result.latest}`);
  for (const name of result.conflicts) console.log(`conflict=${name}`);
  // Python was part of the environment once. Now the common rules bring it.
  const python = (text) => /apt-get install[^&]*\bpython3-venv\b/.test(text);
  const dockerfile = '.devcontainer/Dockerfile';
  const now = result.ours.has(dockerfile) ? git(project, 'show', `origin/main:${dockerfile}`).toString('utf8') : '';
  if (python(now) && !python(mergedText(project, result, dockerfile)) && !tools?.ubuntu?.includes('python3')) console.log('leaving=Python');
}

function merge(template, folder, mode) {
  const { latest, changes, conflicts } = plan(template, folder, 'HEAD');
  if (conflicts.length && mode !== 'replace') { for (const name of conflicts) console.log(`conflict=${name}`); process.exitCode = 3; return; }
  const root = fs.realpathSync(folder);
  changes.set(mark, { data: Buffer.from(`${latest}\n`), mode: '100644' });
  // Links must not lead the writing somewhere else.
  for (const name of changes.keys()) {
    let current = root;
    for (const part of name.split('/')) {
      current = path.join(current, part);
      if (fs.lstatSync(current, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error(`リンクになっているため、書き込めません: ${name}`);
    }
  }
  for (const [name, change] of changes) {
    const file = path.join(root, name);
    if (!change) { fs.rmSync(file, { force: true }); continue; }
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, change.data);
    fs.chmodSync(file, change.mode === '100755' ? 0o755 : 0o644);
  }
}

const commands = { state, merge };
const [name, ...args] = process.argv.slice(2);
try {
  if (!Object.hasOwn(commands, name)) throw new Error(`不明な操作です: ${name}`);
  commands[name](...args);
} catch (error) { console.log(error.message.split('\n')[0]); process.exitCode = 1; }
