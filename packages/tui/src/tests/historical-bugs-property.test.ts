import { describe, expect, test } from "vitest";
import { getParentSelectionState, toggleChild, toggleParent } from "../selection-state.js";

function makeRng(seed: number) {
  let state = seed >>> 0;
  return {
    nextUint(): number {
      state = (state + 0x9e3779b9) >>> 0;
      let t = state ^ (state >>> 16);
      t = Math.imul(t, 0x21f0aaad);
      t = t ^ (t >>> 15);
      t = Math.imul(t, 0x735a2d97);
      return (t ^ (t >>> 15)) >>> 0;
    },
    int(min: number, max: number): number {
      return min + (this.nextUint() % (max - min + 1));
    },
  };
}

describe("Historical bug-fix property tests (tui: B5.2, B5.3)", () => {
  // Covers commits: 068d5a8, 02bf8e6, 393466c, b7aea0e, 8eb7c08, 7c43e8d
  test("B5.3: selection-state tri-state invariant holds across 500 randomized parent/child toggle sequences", () => {
    const rng = makeRng(0x5301);
    for (let trial = 0; trial < 500; trial += 1) {
      const childCount = rng.int(1, 12);
      const children = Array.from({ length: childCount }, (_, i) => `leaf-${i}`);
      let selection = { allLeafIds: children, selectedLeafIds: [] as string[] };

      for (let step = 0; step < 20; step += 1) {
        if ((rng.nextUint() & 1) === 0) {
          selection = toggleParent(selection);
        } else {
          selection = toggleChild(selection, children[rng.nextUint() % childCount]!);
        }
        const state = getParentSelectionState(selection);
        const count = selection.selectedLeafIds.length;
        const expected = count === 0 ? "empty" : count === children.length ? "full" : "partial";
        expect(state).toBe(expected);
        // Selected IDs must always be a duplicate-free subset of allLeafIds
        expect(new Set(selection.selectedLeafIds).size).toBe(count);
        expect(selection.selectedLeafIds.every((id) => children.includes(id))).toBe(true);
      }
    }
  });
});
