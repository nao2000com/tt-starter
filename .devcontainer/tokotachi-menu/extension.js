// Shows a menu of the development steps of Tokotachi and puts the request into the input
// field of the AI. It never sends anything: the user reads the text and sends it.
const crypto = require('node:crypto');
const fs = require('node:fs/promises');
const path = require('node:path');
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

class Menu {
  constructor(context) { this.context = context; }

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
      webview.onDidReceiveMessage(async (message) => {
        if (message.type === 'ready') {
          webview.postMessage({ type: 'menu', groups, ai: this.context.globalState.get('ai', 'claude') });
          // The page starts empty, also when it is shown again.
          sent = undefined;
          await sendDocuments();
        } else if (message.type === 'ai') {
          await this.context.globalState.update('ai', message.ai);
        } else if (message.type === 'open') {
          await openAi(message.choice.ai, compose(message.choice), message.current);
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
  context.subscriptions.push(vscode.window.registerWebviewViewProvider('tokotachiMenu', new Menu(context)));
  // Shown once for each branch. After that VS Code remembers whether it was open.
  if (!context.workspaceState.get('shown')) {
    await vscode.commands.executeCommand('tokotachiMenu.focus');
    await context.workspaceState.update('shown', true);
  }
}

module.exports = { activate };
