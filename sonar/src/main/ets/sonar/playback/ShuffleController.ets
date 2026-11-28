export class ShuffleController {
  static buildShuffleOrder(queueSize: number, anchorIndex: number): number[] {
    if (queueSize <= 0) {
      return [];
    }
    if (queueSize === 1) {
      return [0];
    }
    const safeAnchor: number = anchorIndex >= 0 && anchorIndex < queueSize ? anchorIndex : 0;
    const rest: number[] = [];
    for (let i: number = 0; i < queueSize; i++) {
      if (i !== safeAnchor) {
        rest.push(i);
      }
    }
    for (let i: number = rest.length - 1; i > 0; i--) {
      const j: number = Math.floor(Math.random() * (i + 1));
      const tmp: number = rest[i];
      rest[i] = rest[j];
      rest[j] = tmp;
    }
    return [safeAnchor, ...rest];
  }

  static buildNextRound(queueSize: number, lastIndex: number): number[] {
    if (queueSize <= 1) {
      return ShuffleController.buildShuffleOrder(queueSize, lastIndex);
    }
    const draw: number = Math.floor(Math.random() * (queueSize - 1));
    const first: number = draw >= lastIndex ? draw + 1 : draw;
    return ShuffleController.buildShuffleOrder(queueSize, first);
  }

  static mixAppendedEntries(order: number[], cursor: number, addedCount: number): number[] {
    const merged: number[] = order.slice(0, cursor + 1);
    const added: number[] = [];
    for (let index: number = 0; index < addedCount; index++) {
      added.push(order.length + index);
    }
    let nextExisting: number = merged.length;
    // Existing songs keep their relative order. Each new song can fill any remaining slot.
    while (added.length > 0) {
      const existingCount: number = order.length - nextExisting;
      const draw: number = Math.floor(Math.random() * (existingCount + added.length));
      if (draw < existingCount) {
        merged.push(order[nextExisting++]);
      } else {
        const addedIndex: number = draw - existingCount;
        merged.push(added[addedIndex]);
        added[addedIndex] = added[added.length - 1];
        added.pop();
      }
    }
    for (; nextExisting < order.length; nextExisting++) {
      merged.push(order[nextExisting]);
    }
    return merged;
  }

  static remapAfterInsert(order: number[], insertAt: number, insertAfterCursor: number): number[] {
    const remapped: number[] = [];
    for (let i: number = 0; i < order.length; i++) {
      let idx: number = order[i];
      if (idx >= insertAt) {
        idx += 1;
      }
      remapped.push(idx);
    }
    const newOrder: number[] = [];
    for (let i: number = 0; i < remapped.length; i++) {
      newOrder.push(remapped[i]);
      if (i === insertAfterCursor) {
        newOrder.push(insertAt);
      }
    }
    if (insertAfterCursor >= remapped.length) {
      newOrder.push(insertAt);
    }
    return newOrder;
  }

  static remapAfterRemove(order: number[], removeAt: number): number[] {
    const result: number[] = [];
    for (let i: number = 0; i < order.length; i++) {
      const idx: number = order[i];
      if (idx === removeAt) {
        continue;
      }
      if (idx > removeAt) {
        result.push(idx - 1);
      } else {
        result.push(idx);
      }
    }
    return result;
  }
}
