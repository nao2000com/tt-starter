// Shows a menu of the development steps of Tokotachi and puts the request into the input
// field of the AI. It never sends anything: the user reads the text and sends it.
const crypto = require('node:crypto');
const fs = require('node:fs/promises');
const path = require('node:path');
const { promisify } = require('node:util');
const execFile = promisify(require('node:child_process').execFile);
const vscode = require('vscode');
const { groups, compose } = require('./compose');

// Lists the specifications and plans of this branch, newest first, because the latest
// one is usually the one to work on.
async function findDocuments() {
  const root = vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
  if (!root) return [];
  const phases = 'prompts/phases';
  const names = await fs.readdir(path.join(root, phases), { recursive: true }).catch(() => []);
  const found = await Promise.all(names.map(async (name) => {
    const kind = /(?:^|\/)(ideas|plans)\/.*\.md$/.exec(name)?.[1];
    // A file can disappear in the meantime.
    const stat = kind && await fs.stat(path.join(root, phases, name)).catch(() => undefined);
    return stat && { path: `${phases}/${name}`, kind, time: stat.mtimeMs };
  }));
  return found.filter(Boolean).sort((one, other) => other.time - one.time)
    .map((each) => ({ path: each.path, kind: each.kind }));
}

// Some parts of the menu are only for projects that hold common rules, or that use them.
async function findConditions() {
  const root = vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
  const exists = (name) => Boolean(root) && fs.access(path.join(root, name)).then(() => true, () => false);
  return { ownsRules: await exists('rules/tt-rules.json'), usesRules: await exists('shared/common-rules/index.md') };
}

const hasClaudeTab = () => vscode.window.tabGroups.all.some((group) =>
  group.tabs.some((tab) => String(tab.input?.viewType).includes('claudeVSCodePanel')));

// Claude Code takes a text only for a new session. For the one in use, this moves to its
// input field and pastes. Nothing tells whether that worked, so the text stays copied.
async function pasteIntoClaude(text) {
  await vscode.env.clipboard.writeText(text);
  // The argument keeps Claude Code from adding what is selected in the editor.
  await vscode.commands.executeCommand('claude-vscode.focus', 'fromElsewhere');
  await new Promise((resolve) => setTimeout(resolve, 600));
  await vscode.commands.executeCommand('editor.action.clipboardPasteAction');
  vscode.window.setStatusBarMessage('今の会話に入れました。入っていなければ、入力欄で Ctrl+V を押してください。', 10000);
}

async function openAi(ai, text, current) {
  try {
    if (ai === 'copilot') {
      await vscode.commands.executeCommand('workbench.action.chat.open', { mode: 'agent', query: text, isPartialQuery: true });
    } else if (current && hasClaudeTab()) {
      await pasteIntoClaude(text);
    } else {
      // The arguments are the session (none: a new one) and the text for its input field.
      await vscode.commands.executeCommand('claude-vscode.editor.open', undefined, text);
    }
  } catch (error) {
    console.error(error);
    await vscode.env.clipboard.writeText(text);
    vscode.window.showWarningMessage('AI を開けませんでした。文章はコピーしたので、AI の入力欄に貼り付けてください。');
  }
}

const steps = '1. この VS Code を閉じます。\n2. ランチャーで、右の「追加...」から新しいブランチを作ります。\n3. 新しいブランチを VS Code で開いて、作業を始めます。';
const closeLabel = 'VS Code を閉じる'; const resultLabel = '自動処理の結果を開く'; const carryLabel = '残りの変更を引き継ぐ';
const close = () => vscode.commands.executeCommand('workbench.action.closeWindow');

// Watches whether the branch is merged, because later changes would not reach main.
class MergeWatch {
  constructor() { this.state = 'active'; this.changed = new vscode.EventEmitter(); this.warned = 0; }

  async check() {
    const root = vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
    if (!root || this.checking) return;
    this.checking = true;
    try {
      const { stdout } = await execFile('bash', ['.devcontainer/check-merged.sh'], { cwd: root, timeout: 40000 });
      const { state = 'active', branch, base, pipeline = '', pipelineName, pipelineUrl } = Object.fromEntries(stdout.trim().split('\n').map((line) => line.split(/=(.*)/s)));
      const before = { state: this.state, pipeline: this.pipeline };
      Object.assign(this, { root, state, branch, base, pipeline, pipelineName, pipelineUrl });
      if (state !== before.state || pipeline !== before.pipeline) this.changed.fire();
      if (['ok', 'running'].includes(pipeline)) this.failure = undefined;
      if (state === 'active') return;
      // The workflows usually fail some minutes after the merge, so this is worth a second notice.
      if (this.newFailure()) this.warned = 0;
      if (this.newFailure() || before.state === 'active') this.warn();
    } catch (error) { console.error(error); } finally { this.checking = false; }
  }

  // What the workflows that the merge started are doing, or nothing when there is nothing to say.
  note() {
    if (this.pipeline === 'failed') {
      return `【注意】マージ後の自動処理（${this.pipelineName}）が、失敗か中止になっています。結果を開いて原因を確かめ、やり直すか、新しいブランチで直してください。`;
    }
    return this.pipeline === 'running' ? `マージ後の自動処理（${this.pipelineName}）が、まだ終わっていません。終わったら、結果を確かめてください。` : '';
  }

  // Whether a failure was not shown yet.
  newFailure() { return this.pipeline === 'failed' && this.failure !== this.pipelineUrl; }

  openResult() {
    if (/^https?:\/\//.test(this.pipelineUrl)) return vscode.env.openExternal(vscode.Uri.parse(this.pipelineUrl));
  }

  async warn() {
    if (this.state === 'active' || this.open || Date.now() - this.warned < 120000) return;
    this.open = true;
    if (this.pipeline === 'failed') this.failure = this.pipelineUrl;
    const left = this.state === 'leftover';
    const answer = await vscode.window.showWarningMessage('このブランチでは、もう作業を続けられません。', { modal: true, detail:
      `${this.branch} は、main にマージ済みです。ここで変更しても、main には入りません。\n\n${steps}${
        left ? `\n\nマージのあとに加えた変更が残っています。先に「${carryLabel}」を押してください。` : ''}${
        this.note() && `\n\n${this.note()}`}` }, left ? carryLabel : closeLabel, ...(this.note() ? [resultLabel] : []));
    this.open = false; this.warned = Date.now();
    if (answer === closeLabel) await close();
    if (answer === carryLabel) await this.carry();
    if (answer === resultLabel) await this.openResult();
    // It failed while the notice was open.
    if (!answer && this.newFailure()) { this.warned = 0; await this.warn(); }
  }

  // Records the rest in this branch. The AI of the new branch then takes it over from there.
  async carry() {
    try {
      await vscode.workspace.saveAll(false);
      const git = (...parameters) => execFile('git', parameters, { cwd: this.root });
      if ((await git('status', '--porcelain')).stdout.trim()) {
        await git('add', '-A');
        await git('commit', '-m', `マージ後の変更（${this.branch}）`);
      }
      const { stdout } = await git('rev-parse', 'HEAD');
      await vscode.env.clipboard.writeText(`ブランチ \`${this.branch}\` に、main へのマージのあとに加えた変更が残っています。\n` +
        `\`git log ${this.base.slice(0, 12)}..${stdout.trim().slice(0, 12)}\` のコミットだけを、今のブランチに取り込んでください（同じリポジトリなので、cherry-pick できます）。\n` +
        '取り込んだら、変更の内容を説明してください。push はまだしないでください。');
      const answer = await vscode.window.showInformationMessage('残りの変更を記録し、引き継ぎの文章をコピーしました。', { modal: true,
        detail: `${steps}\n4. 新しいブランチの AI の入力欄で Ctrl+V を押し、送信します。` }, closeLabel);
      if (answer === closeLabel) await close();
    } catch (error) {
      console.error(error);
      vscode.window.showErrorMessage(`残りの変更を記録できませんでした。変更は消えていません。${error.stderr || error.message}`, { modal: true });
    }
  }
}

class Menu {
  constructor(context, watch) { this.context = context; this.watch = watch; }

  resolveWebviewView(view) {
    const { webview } = view;
    const root = this.context.extensionUri;
    webview.options = { enableScripts: true, localResourceRoots: [root] };
    const uri = (name) => webview.asWebviewUri(vscode.Uri.joinPath(root, name));
    const nonce = crypto.randomBytes(16).toString('hex');
    webview.html = `<!DOCTYPE html>
<html lang="ja">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src ${webview.cspSource}; script-src 'nonce-${nonce}'">
<link rel="stylesheet" href="${uri('view.css')}">
</head>
<body><form id="form"></form><script nonce="${nonce}" src="${uri('view.js')}"></script></body>
</html>`;

    let sent;
    const sendMerged = () => webview.postMessage({ type: 'merged', state: this.watch.state, branch: this.watch.branch, note: this.watch.note() });
    const sendDocuments = async () => {
      const message = { type: 'documents', documents: await findDocuments(), conditions: await findConditions() };
      if (JSON.stringify(message) === sent) return;
      sent = JSON.stringify(message);
      webview.postMessage(message);
    };
    // VS Code did not report new files in a Dev Container reliably, so look again regularly.
    const timer = setInterval(() => { if (view.visible) sendDocuments(); }, 3000);
    const subscriptions = [
      { dispose: () => clearInterval(timer) },
      this.watch.changed.event(sendMerged),
      webview.onDidReceiveMessage(async (message) => {
        if (message.type === 'ready') {
          webview.postMessage({ type: 'menu', groups, ai: this.context.globalState.get('ai', 'claude') });
          // The page starts empty, also when it is shown again.
          sent = undefined;
          sendMerged();
          await sendDocuments();
        } else if (message.type === 'ai') {
          await this.context.globalState.update('ai', message.ai);
        } else if (message.type === 'open') {
          await openAi(message.choice.ai, compose(message.choice), message.current);
        } else if (message.type === 'close') {
          await close();
        } else if (message.type === 'result') {
          await this.watch.openResult();
        } else if (message.type === 'carry') {
          await this.watch.carry();
        } else if (message.type === 'copy') {
          await vscode.env.clipboard.writeText(compose(message.choice));
          vscode.window.setStatusBarMessage('AI への文章をコピーしました。', 4000);
        }
      }),
    ];
    view.onDidDispose(() => subscriptions.forEach((subscription) => subscription.dispose()));
  }
}

async function activate(context) {
  const watch = new MergeWatch();
  const timer = setInterval(() => { if (vscode.window.state.focused) watch.check(); }, 60000);
  context.subscriptions.push(vscode.window.registerWebviewViewProvider('tokotachiMenu', new Menu(context, watch)),
    { dispose: () => clearInterval(timer) },
    vscode.window.onDidChangeWindowState(({ focused }) => { if (focused) watch.check(); }),
    // Looks again first, because the saved change is now left over in the merged branch.
    vscode.workspace.onDidSaveTextDocument(async () => {
      if (watch.state === 'active') return;
      await watch.check();
      watch.warn();
    }));
  watch.check();
  // Shown once for each branch. After that VS Code remembers whether it was open.
  if (!context.workspaceState.get('shown')) {
    await vscode.commands.executeCommand('tokotachiMenu.focus');
    await context.workspaceState.update('shown', true);
  }
}

module.exports = { activate };
