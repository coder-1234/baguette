// FoldToggle — the toolbar's Fold button for a device with a hinge: folded
// shut (under 90°) it opens flat, otherwise it folds shut. An emulated
// foldable switches its own screen as it folds, so the stream follows.
const FoldToggle = {
  /** The move a click makes from `angle` (degrees, or null with no reading). */
  next(angle) {
    return angle !== null && angle < 90 ? { angle: 180, label: 'Unfold' } : { angle: 0, label: 'Fold' };
  },
  url(udid, angle) {
    return `/devices/${encodeURIComponent(udid)}/hinge?angle=${angle}`;
  },
};

export { FoldToggle };
