import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { BaguetteTarget, appURL, wsURL } from '../../../Sources/Baguette/Resources/Web/device/target.js';
import { StreamSession } from '../../../Sources/Baguette/Resources/Web/stream/stream-session.js';
import { WhepSession } from '../../../Sources/Baguette/Resources/Web/stream/whep-session.js';
import { Baguette } from '../../../Sources/Baguette/Resources/Web/baguette/baguette.js';

const WEB = resolve(dirname(fileURLToPath(import.meta.url)), '../../../Sources/Baguette/Resources/Web');

function at(href, t) {
  const saved = globalThis.window;
  const url = new URL(href);
  globalThis.window = { location: { href, protocol: url.protocol, host: url.host, pathname: url.pathname } };
  t.after(() => { globalThis.window = saved; });
}

test('should keep every route beneath the proxy mount on a device page', (t) => {
  at('https://proxy.test/proxy/lease-1/devices/UDID-1?handheld=1', t);
  assert.equal(BaguetteTarget.mount, '/proxy/lease-1/');
  assert.equal(BaguetteTarget.pathname, '/devices/UDID-1');
  assert.equal(BaguetteTarget.origin, 'https://proxy.test/proxy/lease-1');
  assert.equal(appURL('/devices.json'), '/proxy/lease-1/devices.json');
  assert.equal(appURL('/proxy/lease-1/runs/r.json'), '/proxy/lease-1/runs/r.json');
  assert.equal(appURL('https://elsewhere.test/x'), 'https://elsewhere.test/x');
  assert.equal(BaguetteTarget.path('a/b', '/logs'), '/proxy/lease-1/devices/a%2Fb/logs');
  assert.equal(wsURL('/devices/U/camera'), 'wss://proxy.test/proxy/lease-1/devices/U/camera');
});

test('should find the mount on the list, the farm and a mount that ends in a route name', (t) => {
  at('http://h/proxy/x/devices', t);
  assert.equal(BaguetteTarget.mount, '/proxy/x/');
  at('http://h/proxy/x/farm', t);
  assert.equal(BaguetteTarget.mount, '/proxy/x/');
  at('http://h/team/devices/devices/U', t);
  assert.equal(BaguetteTarget.mount, '/team/devices/');
  at('http://h/devices/U', t);
  assert.equal(BaguetteTarget.mount, '/');
  assert.equal(appURL('/devices.json'), '/devices.json');
});

test('should open the stream and the WebRTC viewer beneath the mount', (t) => {
  at('http://h:8421/proxy/x/devices/U', t);
  assert.equal(StreamSession.buildWSUrl('U', 'avcc', 'v2'), 'ws://h:8421/proxy/x/devices/U/stream?format=avcc&version=v2');
  assert.equal(WhepSession.whepPath('U', 'phone'), '/proxy/x/devices/U/whep?display=phone');
  assert.equal(WhepSession.controlUrl(appURL('/devices/U/whep/v1')), 'ws://h:8421/proxy/x/devices/U/whep/v1/control');
});

test('should resolve a definition\'s images beneath the server base it came from', () => {
  const def = Baguette.normalizeDefinition({
    screen: { bezelImage: { rest: '/devices/U/bezel.png', bare: '/devices/U/bezel.png?bare=1' }, maskImage: '/devices/U/screen-mask.png' },
    buttons: [{ images: { rest: '/devices/U/chrome-button/a.png', pressed: '/devices/U/chrome-button/b.png' } }],
  }, 'https://proxy.test/proxy/x');
  assert.equal(def.screen.bezelImage.rest, 'https://proxy.test/proxy/x/devices/U/bezel.png');
  assert.equal(def.screen.maskImage, 'https://proxy.test/proxy/x/devices/U/screen-mask.png');
  assert.equal(def.buttons[0].images.pressed, 'https://proxy.test/proxy/x/devices/U/chrome-button/b.png');
});

function files(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return name === 'vendor' ? [] : files(path);
    return /\.(js|html|css)$/.test(name) ? [path] : [];
  });
}

test('should name no server route by an absolute path the mount would miss', () => {
  // `browser.fetch` is a page's own wrapper, which mounts what it is handed.
  const unmounted = /(?:(?<![\w.])|window\.|location\.)(?:fetch|WebSocket|EventSource|open|assign|replace)\(\s*['"`]\/(?!\/)|\b(?:src|href)=["']\/(?!\/)|(?<![\w.])url\(\s*['"]?\/(?!\/)|location\.host\s*\+/;
  for (const file of files(WEB)) {
    readFileSync(file, 'utf8').split('\n').forEach((line, i) => {
      if (/^\s*(?:\/\/|\*|<!--)/.test(line)) return;
      assert.ok(!unmounted.test(line), `${relative(WEB, file)}:${i + 1}: ${line.trim()}`);
    });
  }
});
