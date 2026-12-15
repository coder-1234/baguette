// AbilityWatch — a device page opened while its emulator still starts reads
// abilities with no `touch` (no input to reach yet) and would stay
// view-only. This re-reads the listing until touch appears, so the page
// can mount again with it; a device that never gains touch (a physical
// one, view-only for good) is given up on after `tries`.
const AbilityWatch = {
  /**
   * @param {string[]} abilities what the page mounted with
   * @param {{ read: () => Promise<{abilities?: string[]}|null>, wait: () => Promise<void>, tries: number }} io
   * @returns {Promise<boolean>} whether touch appeared
   */
  async untilGained(abilities, { read, wait, tries }) {
    if (abilities.includes('touch')) return false;
    for (let i = 0; i < tries; i++) {
      await wait();
      let listing = null;
      try { listing = await read(); } catch { /* read again */ }
      if (listing && (listing.abilities || []).includes('touch')) return true;
    }
    return false;
  },
};

export { AbilityWatch };
