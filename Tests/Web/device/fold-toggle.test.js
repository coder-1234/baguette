import { test } from 'node:test';
import assert from 'node:assert/strict';
import { FoldToggle } from '../../../Sources/Baguette/Resources/Web/device/fold-toggle.js';

test('should unfold a folded device flat', () => {
  assert.deepEqual(FoldToggle.next(0), { angle: 180, label: 'Unfold' });
});

test('should fold an open device shut', () => {
  assert.deepEqual(FoldToggle.next(180), { angle: 0, label: 'Fold' });
});

test('should fold a half-open device shut', () => {
  assert.deepEqual(FoldToggle.next(100), { angle: 0, label: 'Fold' });
});

test('should take a device with no reading as open, so the first click folds it', () => {
  assert.deepEqual(FoldToggle.next(null), { angle: 0, label: 'Fold' });
});

test('should send the move as the hinge route takes it', () => {
  assert.equal(FoldToggle.url('Simmer Fold', 180), '/devices/Simmer%20Fold/hinge?angle=180');
});
