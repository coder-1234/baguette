// The one place the page builds a device's resource URLs: every device —
// a simulator, a phone on a cable — answers under `/devices/:udid/…`.
// `/devices/:udid` still serves this page, but its resources come from
// the devices tree.
//
// It is also the page's base-path seam: behind a proxy at `/proxy/<lease>/`
// (or `serve --rootpath`), every request, socket, link and asset stays
// beneath the mount the page was loaded at.
// Read on every call: the page's address is the one source of the mount.
const page = () => {
  const loc = (globalThis.window && globalThis.window.location) || globalThis.location || {};
  const href = loc.href || (loc.protocol || 'http:') + '//' + (loc.host || 'localhost') + (loc.pathname || '/');
  return { href, pathname: loc.pathname || '/' };
};

/** The mount the page was served beneath, always ending in `/`. */
function mountOf(loc) {
  // Match the rightmost page route so even a /devices proxy prefix survives.
  const route = loc.pathname.match(/^(.*)(\/(?:simulators|devices)(?:\/[^/]+)?\/*|\/farm(?:\/farm\.html)?\/*|\/mac\/share\/*|\/(?:baguette-demo|sim)\.html)$/);
  return route ? route[1] + '/' : loc.pathname.replace(/[^/]*$/, '');
}

/** An app route (`/devices.json`) as a URL beneath the mount (`/proxy/x/devices.json`). */
function appURL(path) {
  const mount = mountOf(page());
  if (/^(?:[a-z][a-z\d+.-]*:|\/\/)/i.test(path)) return path;
  // Already mounted (a server Location under `--rootpath`): leave it.
  if (mount !== '/' && path.startsWith(mount)) return path;
  return mount + path.replace(/^\/+/, '');
}

/** An app route as a `ws:`/`wss:` URL beneath the mount. */
function wsURL(path) {
  const resolved = new URL(appURL(path), page().href);
  resolved.protocol = resolved.protocol === 'https:' ? 'wss:' : 'ws:';
  return resolved.href;
}

const BaguetteTarget = {
  /** The resource root every device's routes answer under. */
  base: 'devices',
  /** The mount the page was served beneath, always ending in `/`. */
  get mount() { return mountOf(page()); },
  /** The page's path with the mount taken off: `/devices/<udid>`. */
  get pathname() { return page().pathname.slice(mountOf(page()).length - 1); },
  /** The server's base URL, mount included — the SDK's `host`. */
  get origin() { return new URL(mountOf(page()), page().href).href.replace(/\/$/, ''); },
  url: appURL,
  wsURL,
  /** '<mount>devices/<udid><rest>'. */
  path(udid, rest) {
    return appURL('/devices/' + encodeURIComponent(udid) + (rest || ''));
  },
};

export { BaguetteTarget, appURL, wsURL };
