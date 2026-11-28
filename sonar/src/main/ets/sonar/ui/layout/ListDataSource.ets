export class ListDataSource<T> implements IDataSource {
  items: T[] = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): T {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener);
  }

  update(items: T[], appendOnly: boolean = false): void {
    if (this.items === items) {
      return;
    }
    const firstAdded: number = this.items.length;
    const count: number = items.length - firstAdded;
    this.items = items;
    if (!appendOnly || count > 0) {
      this.notify(appendOnly ? { type: DataOperationType.ADD, index: firstAdded, count: count } :
        { type: DataOperationType.RELOAD });
    }
  }

  updateWithSplice(items: T[], sameItem: (left: T, right: T) => boolean): void {
    const previous: T[] = this.items;
    const difference: number = items.length - previous.length;
    if (difference === 0) {
      this.update(items);
      return;
    }
    const shorter: T[] = difference > 0 ? previous : items;
    const longer: T[] = difference > 0 ? items : previous;
    const count: number = Math.abs(difference);
    let start: number = 0;
    while (start < shorter.length && sameItem(shorter[start], longer[start])) {
      start++;
    }
    for (let index: number = start; index < shorter.length; index++) {
      if (!sameItem(shorter[index], longer[index + count])) {
        this.update(items);
        return;
      }
    }
    this.items = items;
    this.notify(difference > 0 ? { type: DataOperationType.ADD, index: start, count } :
      { type: DataOperationType.DELETE, index: start, count });
  }

  updateWithInsertions(items: T[]): void {
    const additions: DataOperation[] = [];
    let previousIndex: number = 0;
    let start: number = -1;
    for (let index: number = 0; index < items.length; index++) {
      if (previousIndex < this.items.length && items[index] === this.items[previousIndex]) {
        if (start >= 0) {
          additions.push({ type: DataOperationType.ADD, index: start, count: index - start });
          start = -1;
        }
        previousIndex++;
      } else if (start < 0) {
        start = index;
      }
    }
    if (previousIndex < this.items.length) {
      this.updateWithSplice(items, (left: T, right: T): boolean => left === right);
      return;
    }
    if (start >= 0) {
      additions.push({ type: DataOperationType.ADD, index: start, count: items.length - start });
    }
    this.items = items;
    if (additions.length > 0) {
      this.notifyOperations(additions);
    }
  }

  removeAt(index: number): T[] {
    if (index < 0 || index >= this.items.length) {
      return this.items;
    }
    const items: T[] = this.items.slice();
    items.splice(index, 1);
    this.items = items;
    this.notify({ type: DataOperationType.DELETE, index: index });
    return items;
  }

  prepend(items: T[]): T[] {
    if (items.length > 0) {
      this.items = items.concat(this.items);
      this.notify({ type: DataOperationType.ADD, index: 0, count: items.length });
    }
    return this.items;
  }

  private notify(operation: DataOperation): void {
    this.notifyOperations([operation]);
  }

  private notifyOperations(operations: DataOperation[]): void {
    for (const listener of this.listeners) {
      listener.onDatasetChange(operations);
    }
  }
}
