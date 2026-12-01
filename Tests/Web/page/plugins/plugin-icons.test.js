import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PluginPanels } from '../../../../Sources/Baguette/Resources/Web/page/internal/plugins/plugins-rail.js';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../../..');

test('should show the locally bundled GitLab fox with its official colours in the plugin rail', t => {
  const manifest = JSON.parse(fs.readFileSync(path.join(ROOT, 'plugins/gitlab-artifacts/baguette-plugin.json')));
  assert.equal(manifest.icon, 'gitlab');
  assert.equal(manifest.contributes.panels[0].icon, 'gitlab');
  const button = { setAttribute() {}, addEventListener() {}, appendChild() {}, classList: { add() {}, toggle() {} } };
  const previous = global.document;
  global.document = { createElement: () => button };
  t.after(() => { global.document = previous; });
  const ui = new PluginPanels({ udid: 'sim', mount: {}, modalMount: {} });
  ui.rail = { appendChild() {}, insertBefore() {}, querySelector() { return null; } };
  ui.addGroup({ name: manifest.name, icon: manifest.icon, panels: manifest.contributes.panels });
  for (const colour of ['#e24329', '#fc6d26', '#fca326']) assert.ok(button.innerHTML.includes(colour));
  assert.match(button.innerHTML, /stroke="none"/);
  assert.doesNotMatch(button.innerHTML, /href=|<script|<style/);
});
