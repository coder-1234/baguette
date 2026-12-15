import test from 'node:test';
import assert from 'node:assert/strict';
import { AbilityWatch } from '../../../Sources/Baguette/Resources/Web/device/ability-watch.js';

/** A listing read that answers each call with the next abilities. */
function listings(...answers) {
  let i = 0;
  return async () => ({ abilities: answers[Math.min(i++, answers.length - 1)] });
}

const instant = async () => {};

test('should report a device still starting once it gains touch', async () => {
  const gained = await AbilityWatch.untilGained(['power'], {
    read: listings(['power'], ['power', 'touch']), wait: instant, tries: 5,
  });
  assert.equal(gained, true);
});

test('should not watch a device that already has touch', async () => {
  let reads = 0;
  const gained = await AbilityWatch.untilGained(['power', 'touch'], {
    read: async () => { reads++; return { abilities: ['power', 'touch'] }; }, wait: instant, tries: 5,
  });
  assert.equal(gained, false);
  assert.equal(reads, 0);
});

test('should give up on a device that never gains touch', async () => {
  const gained = await AbilityWatch.untilGained(['power'], {
    read: listings(['power']), wait: instant, tries: 3,
  });
  assert.equal(gained, false);
});

test('should keep watching through a read that fails', async () => {
  let i = 0;
  const gained = await AbilityWatch.untilGained([], {
    read: async () => { if (i++ === 0) throw new Error('offline'); return { abilities: ['touch'] }; },
    wait: instant, tries: 3,
  });
  assert.equal(gained, true);
});
