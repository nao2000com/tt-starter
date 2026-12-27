// Builds the text for the AI from what was chosen in the menu.
const groups = require('./menu.json');
const tasks = groups.flatMap((group) => group.tasks);

function compose({ task: id, ai, file, input = '', checks = [] }) {
  const task = tasks.find((candidate) => candidate.id === id);
  if (!task) throw new Error(`unknown task: ${id}`);
  let text = task.text;
  // Copilot does not always list the skills, so it gets the path of the instructions.
  if (task.skill && ai === 'copilot') text = `\`.claude/skills/${task.skill}/SKILL.md\` の手順で進めてください。\n${text}`;
  else if (task.skill) text = `/${task.skill} ${text}`;

  if (task.file && file) text += `\n\n対象: \`${file}\``;
  if (task.input && input.trim()) text += `\n\n${task.input.prefix ? `${task.input.prefix}\n` : ''}${input.trim()}`;
  const chosen = (task.checks ?? []).filter((_, index) => checks.includes(index));
  if (chosen.length) text += `\n\n${chosen.map((check) => `- ${check.text}`).join('\n')}`;
  return text;
}

module.exports = { groups, tasks, compose };
