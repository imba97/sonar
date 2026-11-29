import { LoadMoreAction } from '../../viewmodel/ResultPager';
import { ListDataSource } from './ListDataSource';

export class LoadedListFilter<T> {
  readonly rows: ListDataSource<T> = new ListDataSource<T>();
  private source: T[] | null = null;
  private keyword: string = '';

  update(items: T[], keyword: string, searchableText: (item: T) => string): T[] {
    const query: string = keyword.trim().toLowerCase();
    if (this.source !== items || this.keyword !== query) {
      this.source = items;
      this.keyword = query;
      const matches: T[] = query.length === 0 ? [] :
        items.filter((item: T): boolean => searchableText(item).toLowerCase().includes(query));
      this.rows.update(matches);
    }
    return this.rows.items;
  }
}

export function filteredListLoadAction(keyword: string, hasMore: boolean, loading: boolean,
  loadMoreAction: LoadMoreAction): LoadMoreAction {
  if (keyword.length === 0 || !hasMore || loading) {
    return 'none';
  }
  return loadMoreAction === 'retry' ? 'retry' : 'continue';
}
