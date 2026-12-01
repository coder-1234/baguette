import test from 'node:test';
import assert from 'node:assert/strict';
import { PluginPanels } from '../../../../Sources/Baguette/Resources/Web/page/internal/plugins/plugins-rail.js';

function load(t, udid) {
  const ui = new PluginPanels({ udid, mount: {}, modalMount: {} });
  ui.render = () => {};
  const urls = [];
  t.mock.method(global, 'fetch', async (url) => {
    urls.push(url);
    return { ok: true, status: 200, json: async () => ({ plugins: [] }) };
  });
  return { ui, urls };
}

test('should ask plugins.json for the current device so the server can filter by platform', async t => {
  const { ui, urls } = load(t, 'emulator 5554');
  await ui.load();
  assert.deepEqual(urls, ['/plugins.json?udid=emulator%205554']);
});

test('should ask for every plugin when no device is known', async t => {
  const { ui, urls } = load(t, '');
  await ui.load();
  assert.deepEqual(urls, ['/plugins.json']);
});
