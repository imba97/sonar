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
      const operation: DataOperation = appendOnly ?
        { type: DataOperationType.ADD, index: firstAdded, count: count } : { type: DataOperationType.RELOAD };
      for (const listener of this.listeners) {
        listener.onDatasetChange([operation]);
      }
    }
  }
}
