// The page inside the menu. It only collects the choices; extension.js builds the text.
const vscode = acquireVsCodeApi();
const form = document.getElementById('form');
// The texts and checks are kept for each task, also while the menu is hidden.
const state = { task: 'next', inputs: {}, checks: {}, files: {}, ...vscode.getState() };
let groups = []; let documents = []; let conditions; let ai = 'claude'; let merged = { state: 'active' };
const applies = ({ when }) => !when || Boolean(conditions[when]);

function element(name, properties = {}, ...children) {
  const created = Object.assign(document.createElement(name), properties);
  created.append(...children);
  return created;
}
function save() { vscode.setState(state); }

function select(id, options, value, change) {
  const list = element('select', { id }, ...options);
  list.value = value;
  list.addEventListener('change', () => change(list.value));
  return list;
}

// Nothing can be chosen any more once the branch is merged.
function renderMerged() {
  const left = merged.state === 'leftover';
  form.replaceChildren(
    element('h2', {}, 'このブランチでの作業は終わりです'),
    element('p', { className: 'missing' }, `${merged.branch} は、main にマージ済みです。この画面では、作業を続けられません。ここで変更しても、main には入りません。`),
    element('p', {}, '次の作業は、新しいブランチで始めてください。'),
    element('ol', {}, ...(left ? [element('li', {}, '下のボタンで、残りの変更を引き継ぎます。')] : []),
      element('li', {}, 'この VS Code を閉じます。'),
      element('li', {}, 'ランチャーで、右の「追加...」から新しいブランチを作ります。'),
      element('li', {}, '新しいブランチを VS Code で開きます。')),
    ...(left ? [element('p', { className: 'help' }, 'マージのあとに加えた変更が残っています。引き継ぐと、このブランチに記録し、新しいブランチの AI に渡す文章をコピーします。')] : []),
    element('div', { className: 'buttons' }, element('button', { type: 'button', id: left ? 'carry' : 'close', className: 'wide' },
      left ? '残りの変更を引き継ぐ' : 'VS Code を閉じる')),
    ...(merged.note ? [element('p', { className: 'missing' }, merged.note),
      element('div', { className: 'buttons' }, element('button', { type: 'button', id: 'result' }, '自動処理の結果を開く'))] : []));
}

function render() {
  if (merged.state !== 'active') { renderMerged(); return; }
  const shown = groups.filter(applies);
  const tasks = shown.flatMap((group) => group.tasks);
  const task = tasks.find((candidate) => candidate.id === state.task) ?? tasks[0];
  state.task = task.id;
  const parts = [];

  parts.push(element('label', { htmlFor: 'ai' }, '使う AI'), select('ai', [
    element('option', { value: 'claude' }, 'Claude Code'),
    element('option', { value: 'copilot' }, 'GitHub Copilot'),
  ], ai, (value) => { ai = value; vscode.postMessage({ type: 'ai', ai }); render(); document.getElementById('ai').focus(); }));

  parts.push(element('label', { htmlFor: 'task' }, 'やること'), select('task', shown.map((group) =>
    element('optgroup', { label: group.group }, ...group.tasks.map((each) => element('option', { value: each.id }, each.label)))),
  task.id, (value) => { state.task = value; save(); render(); document.getElementById('task').focus(); }));
  parts.push(element('p', { className: 'help' }, task.help));

  let ready = true;
  if (task.file) {
    const found = documents.filter((each) => task.file.kinds.includes(each.kind));
    if (found.length) {
      // Follows the newest one until the user chooses another.
      const chosen = found.find((each) => each.path === state.files[task.id]) ?? found[0];
      parts.push(element('label', { htmlFor: 'file' }, task.file.label), select('file', found.map((each) =>
        element('option', { value: each.path, title: each.path },
          `${each.path.split('/').pop()}${task.file.kinds.length > 1 ? `（${each.kind === 'ideas' ? '仕様書' : '計画'}）` : ''}`)),
      chosen.path, (value) => { state.files[task.id] = value; save(); }));
    } else {
      ready = false;
      parts.push(element('p', { className: 'missing' }, task.file.missing ?? '仕様書も実装計画も、まだありません。'));
    }
  }

  const buttons = [
    element('button', { type: 'submit' }, ai === 'claude' ? '今の会話に入れる' : 'AI の入力欄に入れる'),
    // Copilot always uses the chat that is open.
    ...(ai === 'claude' ? [element('button', { type: 'button', id: 'new', className: 'secondary' }, '新しい会話に入れる')] : []),
    element('button', { type: 'button', id: 'copy', className: 'secondary' }, 'コピー'),
  ];
  const updateButtons = () => {
    const enabled = ready && (!task.input?.required || (state.inputs[task.id] ?? '').trim() !== '');
    for (const button of buttons) button.disabled = !enabled;
  };
  if (task.input) {
    const input = element('textarea', { id: 'input', rows: 6, placeholder: task.input.placeholder, value: state.inputs[task.id] ?? '' });
    input.addEventListener('input', () => { state.inputs[task.id] = input.value; save(); updateButtons(); });
    parts.push(element('label', { htmlFor: 'input' }, task.input.label), input);
  }
  if (task.checks) {
    state.checks[task.id] ??= task.checks.flatMap((check, index) => (check.on ? [index] : []));
    for (const [index, check] of task.checks.entries()) {
      if (!applies(check)) continue;
      const box = element('input', { type: 'checkbox', checked: state.checks[task.id].includes(index) });
      box.addEventListener('change', () => {
        state.checks[task.id] = state.checks[task.id].filter((each) => each !== index).concat(box.checked ? [index] : []);
        save();
      });
      parts.push(element('label', { className: 'check' }, box, element('span', {}, check.label)));
    }
  }
  parts.push(element('div', { className: 'buttons' }, ...buttons),
    ...(ai === 'claude' ? [element('p', { className: 'help' }, '話した内容を使うときは「今の会話」、仕様書や計画から始めるときは「新しい会話」を選びます。')] : []),
    element('p', { className: 'help' }, 'まだ送信はしません。AI の入力欄で文章を確かめてから送信してください。'));
  form.replaceChildren(...parts);
  updateButtons();
}

function send(type, current) {
  const task = groups.flatMap((group) => group.tasks).find((each) => each.id === state.task);
  const checks = (state.checks[state.task] ?? []).filter((index) => applies(task.checks[index]));
  vscode.postMessage({ type, current, choice: {
    task: state.task, ai, file: document.getElementById('file')?.value, input: state.inputs[state.task], checks,
  } });
}
form.addEventListener('submit', (event) => { event.preventDefault(); send('open', true); });
form.addEventListener('click', (event) => { 
  if (event.target.id === 'new') send('open', false);
  if (event.target.id === 'copy') send('copy');
  if (['close', 'carry', 'result'].includes(event.target.id)) vscode.postMessage({ type: event.target.id });
});

window.addEventListener('message', ({ data }) => {
  if (data.type === 'menu') ({ groups, ai } = data);
  if (data.type === 'merged') merged = data;
  if (data.type === 'documents') ({ documents, conditions } = data);
  // Both are needed: a choice that seems not to apply would be forgotten.
  if (!groups.length || !conditions) return;
  // Redrawing must not take the cursor away from someone who is typing.
  const active = document.activeElement?.id; const start = document.activeElement?.selectionStart;
  render();
  const again = active && document.getElementById(active);
  if (again) { again.focus(); if (active === 'input') again.setSelectionRange(start, start); }
});
vscode.postMessage({ type: 'ready' });
