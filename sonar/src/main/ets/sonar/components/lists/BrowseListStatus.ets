import { AppButton } from '../buttons/AppButton';
import { EmptyState } from '../feedback/EmptyState';
import { ErrorState } from '../feedback/ErrorState';
import { LoadingState } from '../feedback/LoadingState';

@Component
export struct BrowseListStatus {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @Prop loading: boolean = false;
  @Prop loadingMessage: string = '加载中…';
  @Prop errorMessage: string = '';
  @Prop authExpired: boolean = false;
  @Prop emptyTitle: string = '';
  @Prop emptySubtitle: string = '';
  @Prop emptyTopPadding: number = 0;
  onRetry: () => void = () => {};

  build() {
    if (this.loading) {
      LoadingState({ message: this.loadingMessage })
    } else if (this.errorMessage.length > 0) {
      Column() {
        ErrorState({ message: this.errorMessage, onRetryPress: (): void => this.onRetry() })
        if (this.authExpired) {
          AppButton({
            variant: 'secondary',
            buttonSize: 'content',
            text: '重新登录',
            onPressed: (): void => this.appPathStack.replacePathByName('LoginPage', null)
          })
          .margin({ top: 10 })
        }
      }
      .width('100%')
      .padding({ left: 6, right: 6 })
    } else {
      EmptyState({
        icon: '',
        title: this.emptyTitle,
        subtitle: this.emptySubtitle,
        contentPaddingTop: this.emptyTopPadding
      })
    }
  }
}
