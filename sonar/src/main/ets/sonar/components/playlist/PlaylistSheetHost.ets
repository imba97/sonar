import { PLAYLIST_SHEET_SEQ_KEY } from './PlaylistSheetOpener';
import { PlaylistSheetController } from './PlaylistSheetController';

@Component
export struct PlaylistSheetHost {
  @StorageLink(PLAYLIST_SHEET_SEQ_KEY) @Watch('onSheetRequest') private sheetSeq: number = 0;
  private lastHandledSeq: number = 0;
  private owner: number = -1;
  private readonly sheetController: PlaylistSheetController = PlaylistSheetController.getInstance();

  aboutToAppear(): void {
    this.owner = this.sheetController.attach(this.getUIContext());
  }

  aboutToDisappear(): void {
    this.sheetController.detach(this.owner);
  }

  private onSheetRequest(): void {
    if (this.sheetSeq <= 0 || this.sheetSeq === this.lastHandledSeq) {
      return;
    }
    this.lastHandledSeq = this.sheetSeq;
    this.sheetController.openAtDetent();
  }

  build() {
    Column()
      .width(0)
      .height(0)
  }
}
