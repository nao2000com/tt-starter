// The list of software in shared rules (tools.json). It has only names and versions:
//   { "ubuntu": ["tcpdump"], "features": { "terraform": "1.14.0" } }
// "ubuntu" are packages of Ubuntu, "features" are the official features of Dev Containers.
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const limit = 40;
const registry = 'ghcr.io/devcontainers/features';
// What the development environment itself brings. A second copy would replace or break it.
const base = {
  ubuntu: /^(?:docker|containerd|moby|podman|nodejs$|npm$|golang|gh$|git$|glab$)/,
  features: /^(?:common-utils|docker-.*|git|github-cli|go|node|copilot-cli|sshd)$/,
};
// Parts that a feature would add in the latest version without being asked.
const extras = {
  terraform: { tflint: 'none', terragrunt: 'none' },
  'kubectl-helm-minikube': { helm: 'none', minikube: 'none' },
};
// Pages that exist only when the version exists. Other features cannot be checked.
const pages = {
  terraform: (version) => `https://releases.hashicorp.com/terraform/${version}/`,
  'azure-cli': (version) => `https://pypi.org/pypi/azure-cli/${version}/json`,
  'aws-cli': (version) => `https://awscli.amazonaws.com/awscli-exe-linux-x86_64-${version}.zip`,
  powershell: (version) => `https://github.com/PowerShell/PowerShell/releases/tag/v${version}`,
  'kubectl-helm-minikube': (version) => `https://dl.k8s.io/release/v${version}/bin/linux/amd64/kubectl`,
  python: (version) => `https://www.python.org/ftp/python/${version}/`,
};

// Checks the form. Returns { problems, tools }.
function parseTools(text) {
  const problems = [];
  let data;
  try { data = JSON.parse(text); } catch { return { problems: ['JSON として読めません。'] }; }
  const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
  if (!isObject(data)) return { problems: ['全体を { } で囲んでください。'] };
  for (const key of Object.keys(data)) if (!['ubuntu', 'features'].includes(key)) problems.push(`使えない項目です: ${key}（使えるのは ubuntu と features だけです）`);
  const { ubuntu = [], features = {} } = data;
  if (!Array.isArray(ubuntu)) problems.push('ubuntu は、名前を [ ] に並べてください。');
  if (!isObject(features)) problems.push('features は、{ "名前": "版" } の形で書いてください。');
  if (problems.length) return { problems };
  for (const name of ubuntu) {
    // apt reads a "-" at the end as "remove", and "=" or "/" as a version.
    if (typeof name !== 'string' || !/^[a-z0-9][a-z0-9+.-]*[a-z0-9+]$/.test(name)) problems.push(`ubuntu に使えない名前です: ${JSON.stringify(name)}（版は書けません）`);
    else if (base.ubuntu.test(name)) problems.push(`${name} は、開発環境が最初から持っているため、書けません。`);
  }
  if (new Set(ubuntu).size !== ubuntu.length) problems.push('ubuntu に、同じ名前が 2 回あります。');
  for (const [name, version] of Object.entries(features)) {
    if (!/^[a-z0-9][a-z0-9-]*$/.test(name)) problems.push(`features に使えない名前です: ${JSON.stringify(name)}（URL は書けません）`);
    else if (base.features.test(name)) problems.push(`${name} は、開発環境が最初から持っているため、書けません。`);
    else if (typeof version !== 'string' || !/^\d+(?:\.[0-9A-Za-z]+)*(?:[-_+][0-9A-Za-z.]+)?$/.test(version)) problems.push(`${name} の版は、"1.14.0" のように数字で書いてください（latest は使えません）。`);
  }
  if (ubuntu.length + Object.keys(features).length > limit) problems.push(`ソフトが多すぎます（上限は ${limit} 個）。`);
  return { problems, tools: { ubuntu, features } };
}

async function get(url, options = {}) {
  let answer;
  try {
    answer = await fetch(url, { signal: AbortSignal.timeout(30000), ...options });
    if (answer.status >= 500 || answer.status === 429) throw new Error(`HTTP ${answer.status}`);
    return answer;
  } catch (error) {
    throw new Error(`ソフトがあるか確かめられませんでした: ${new URL(url).host}（${error.cause?.code ?? error.message}）。ネットワークを確認して、もう一度試してください。`);
  }
}

// Asks the package lists of Ubuntu, without changing the system.
function missingPackages(names) {
  if (!names.length) return [];
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'packages-'));
  try {
    for (const folder of ['lists/partial', 'cache/archives/partial']) fs.mkdirSync(path.join(root, folder), { recursive: true });
    const options = ['-o', `Dir::State::Lists=${root}/lists`, '-o', `Dir::Cache=${root}/cache`, '-o', 'Debug::NoLocking=1',
      '-o', 'Dir::Etc::SourceList=/etc/apt/sources.list.d/ubuntu.sources', '-o', 'Dir::Etc::SourceParts=-', '-o', 'Acquire::Languages=none'];
    const run = (command, ...args) => spawnSync(command, [...options, ...args], { encoding: 'utf8', maxBuffer: 1 << 26, timeout: 180000 });
    // Without this apt only warns when it could not get a list.
    const update = run('apt-get', '-qq', '-o', 'APT::Update::Error-Mode=any', 'update');
    if (update.status !== 0) throw new Error('Ubuntu のソフトの一覧を取得できませんでした。ネットワークを確認して、もう一度試してください。');
    const found = new Set([...run('apt-cache', 'show', '--no-all-versions', '--', ...names).stdout.matchAll(/^Package: (\S+)$/gm)].map((match) => match[1]));
    return names.filter((name) => !found.has(name));
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
}

// Finds the newest version of a feature, which is written into the project so that everyone
// gets the same one.
async function findFeature(name) {
  const token = (await (await get(`https://ghcr.io/token?scope=repository:devcontainers/features/${name}:pull`)).json()).token;
  const headers = { Authorization: `Bearer ${token}`, Accept: 'application/vnd.oci.image.manifest.v1+json' };
  const answer = await get(`https://ghcr.io/v2/devcontainers/features/${name}/manifests/latest`, { headers });
  if (!answer.ok) return undefined;
  const { version, options } = JSON.parse((await answer.json()).annotations?.['dev.containers.metadata'] ?? '{}');
  return /^\d+\.\d+\.\d+$/.test(version) && options?.version ? version : undefined;
}

async function versionState(name, version) {
  if (name === 'dotnet') {
    const channel = version.split('.').slice(0, 2).join('.');
    const answer = await get(`https://builds.dotnet.microsoft.com/dotnet/release-metadata/${channel}/releases.json`);
    return answer.ok && (version === channel || (await answer.text()).includes(`"${version}"`)) ? 'ok' : 'missing';
  }
  if (!Object.hasOwn(pages, name)) return 'unknown';
  const answer = await get(pages[name](version));
  await answer.body?.cancel();
  return answer.ok ? 'ok' : 'missing';
}

// Checks that everything exists. Returns { problems, tools, shown }: what goes into a project,
// and one line for each software for the people who decide.
async function resolveTools({ ubuntu, features }) {
  const problems = missingPackages(ubuntu).map((name) => `Ubuntu のソフトにありません: ${name}`);
  const results = await Promise.all(Object.entries(features).map(async ([name, version]) => {
    const feature = await findFeature(name);
    if (!feature) return { problem: `Dev Containers の公式の追加機能にありません: ${name}` };
    const state = await versionState(name, version);
    if (state === 'missing') return { problem: `${name} の版が見つかりません: ${version}（"1.14.0" のように、最後の数字まで書いてください）` };
    return {
      entry: [`${registry}/${name}:${feature}`, { version, ...extras[name] }],
      shown: `${name} ${version}${state === 'unknown' ? '（この版があるかは、確かめられません）' : ''}`,
    };
  }));
  problems.push(...results.flatMap((result) => result.problem ?? []));
  return {
    problems,
    tools: { ubuntu, features: Object.fromEntries(results.flatMap((result) => (result.entry ? [result.entry] : []))) },
    shown: [...ubuntu.map((name) => `${name}（Ubuntu）`), ...results.flatMap((result) => result.shown ?? [])],
  };
}

// The files that the feature "common-tools" of the development environment reads.
function toolFiles({ ubuntu = [], features = {} } = {}) {
  return {
    'packages.txt': ubuntu.map((name) => `${name}\n`).join(''),
    'devcontainer-feature.json': `${JSON.stringify({ id: 'common-tools', version: '1.0.0', name: 'Software of the common rules', dependsOn: features }, null, 2)}\n`,
  };
}

module.exports = { parseTools, resolveTools, toolFiles };
