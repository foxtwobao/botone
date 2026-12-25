// A minimal IDataSource for List + LazyForEach (design §6.3): the long inbox/archived lists
// virtualize their rows instead of building every one. reload() swaps the items and tells the
// list to re-read; the page drives it from the store's observed rows.
export class ListSource<T> implements IDataSource {
  private items: T[];
  private listeners: DataChangeListener[] = [];

  constructor(items: T[]) {
    this.items = items;
  }

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): T {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  reload(items: T[]): void {
    this.items = items;
    for (const listener of this.listeners) {
      listener.onDataReloaded();
    }
  }

  /** The row at an index is a different row now (its key changed): the list re-reads that one. */
  change(index: number, item: T): void {
    this.items[index] = item;
    for (const listener of this.listeners) {
      listener.onDataChange(index);
    }
  }

  /** Rows that go above the ones on screen, added in place (the page puts the list back on the
   *  row the reader was on). */
  insert(at: number, items: T[]): void {
    this.items = [...this.items.slice(0, at), ...items, ...this.items.slice(at)];
    for (let index = 0; index < items.length; index += 1) {
      for (const listener of this.listeners) {
        listener.onDataAdd(at + index);
      }
    }
  }
}
