import { ViewRequest } from './ViewRequestGate';

const MAX_PAGES_PER_SCAN: number = 4;

export type LoadMoreAction = 'none' | 'retry' | 'continue';

export interface ResultPage<T> {
  items: T[];
  hasMore: boolean;
  pauseRequired: boolean;
}

export class ResultPager {
  private offset: number;
  private readonly seenIds: Set<string>;
  private readonly pageSize: number;

  constructor(pageSize: number, offset: number = 0, seenIds: string[] = []) {
    this.pageSize = pageSize;
    this.offset = offset;
    this.seenIds = new Set<string>(seenIds);
  }

  get nextOffset(): number { return this.offset; }

  async next<T, R>(request: ViewRequest, fetch: (offset: number, size: number) => Promise<T[]>,
    identify: (item: T) => string, resolve: (batch: T[]) => Promise<R[]>): Promise<ResultPage<R>> {
    for (let scanned: number = 0; scanned < MAX_PAGES_PER_SCAN; scanned++) {
      request.requireActive();
      const batch: T[] = await fetch(this.offset, this.pageSize);
      request.requireActive();
      const batchIds: Set<string> = new Set<string>();
      const unseen: T[] = batch.filter((item: T): boolean => {
        const id: string = identify(item);
        if (this.seenIds.has(id) || batchIds.has(id)) {
          return false;
        }
        batchIds.add(id);
        return true;
      });
      const items: R[] = unseen.length > 0 ? await resolve(unseen) : [];
      request.requireActive();
      this.offset += batch.length;
      for (const id of batchIds) {
        this.seenIds.add(id);
      }
      const hasMore: boolean = batch.length >= this.pageSize;
      if (items.length > 0 || !hasMore) {
        return { items, hasMore, pauseRequired: false };
      }
    }
    return { items: [], hasMore: true, pauseRequired: true };
  }
}
