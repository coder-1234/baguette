// Baguette SDK — the entry point.
//
//   const sim = await Baguette.use({ host, udid, send });
//   sim.mount(container);
//
// Public surface (everything else under `Baguette._*` is internal):
//   Baguette.version  — semver string
//   Baguette.use      — bootstrap a Simulator
//
// `host` is the baguette server base URL, its proxy mount included
// (default `location.origin`).
// `udid` is the simulator's UDID. `send` is the upstream sink — a
// `(payload)=>void` function the page wires to its WebSocket. The
// SDK never opens its own socket; the consumer owns transport
// lifecycle so it can multiplex frames + control on one WS.
//
// SDK design rules (enforced by code review, not the compiler):
//   • Only `transport.js` knows the wire format.
//   • Each part is its own class in `parts/<name>.js`.
//   • Gesture interpreters live in `gestures/<name>.js` and call
//     domain methods on parts — never wire envelopes.
//   • Adding a new part doesn't change the public API.
import { Transport } from './transport.js';
import { Simulator } from './simulator.js';

// A server route (`/devices/…`) beneath `host`, the server's base URL —
// its proxy mount included. Absolute URLs pass through.
function serverURL(path, host) {
  if (/^(?:[a-z][a-z\d+.-]*:|\/\/)/i.test(path)) return path;
  const base = new URL((host || location.origin).replace(/\/+$/, '') + '/');
  return new URL(path.replace(/^\/+/, ''), base).href;
}

const Baguette = {
  version: '0.1.0',

  /** Definitions name their images at the server root; resolve them beneath `host`. */
  normalizeDefinition(def, host) {
    const images = [def.screen && def.screen.bezelImage,
      ...(def.buttons || []).map((button) => button.images)];
    for (const image of images) {
      if (!image) continue;
      for (const state of ['rest', 'bare', 'pressed']) {
        if (image[state]) image[state] = serverURL(image[state], host);
      }
    }
    if (def.screen && def.screen.maskImage) def.screen.maskImage = serverURL(def.screen.maskImage, host);
    return def;
  },

  /**
   * Fetch the simulator's definition and return a ready Simulator.
   * @param {object} opts
   * @param {string} [opts.host] baguette server base URL, its proxy mount included
   * @param {string} opts.udid
   * @param {(payload:object)=>void} opts.send  wire sink
   * @param {(msg:string, isErr?:boolean)=>void} [opts.log]
   * @returns {Promise<Simulator>}
   */
  async use({ host, udid, send, log, getOrientation, definitionURL }) {
    if (!udid) throw new Error('Baguette.use: udid is required');
    if (typeof send !== 'function') throw new Error('Baguette.use: send must be a function');

    // `definitionURL` lets a surface point the bootstrap somewhere else —
    // a physical device borrowing a chrome with `?chrome=`.
    const url = serverURL(definitionURL || `/devices/${encodeURIComponent(udid)}/definition.json`, host);
    const res  = await fetch(url, { cache: 'no-cache' });
    if (!res.ok) {
      throw new Error(`Baguette.use: definition fetch failed (${res.status})`);
    }
    const def = Baguette.normalizeDefinition(await res.json(), host);

    const transport = new Transport({ send, log });
    return new Simulator(def, transport, { getOrientation, log });
  },
};

export { Baguette };

// `window.Baguette` stays the SDK's public face for a page that loads it
// with a plain module tag and no import; the parts already on it stay.
if (typeof window !== 'undefined') {
  window.Baguette = Object.assign(window.Baguette || {}, Baguette);
}
