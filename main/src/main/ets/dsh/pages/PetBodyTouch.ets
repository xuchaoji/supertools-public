import { FloatPetPresenter } from '../presenter/FloatPetPresenter';

/** This window covers only the body. The bubble belongs to a non-touchable window. */
@Entry
@Component
struct PetBodyTouch {
  private finger: number = -1;

  build() {
    Column()
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .hitTestBehavior(HitTestMode.Block)
      .onTouch((event: TouchEvent) => {
        const pet = FloatPetPresenter.instance();
        if (pet === null) return;
        if (event.type === TouchType.Cancel || event.touches.length > 1) {
          this.finger = -1;
          pet.cancelTouch();
          return;
        }
        const point: TouchObject | undefined = event.changedTouches.length > 0 ? event.changedTouches[0] : event.touches[0];
        if (event.type === TouchType.Up && this.finger !== -1) {
          this.finger = -1;
          // Prefer the last move: some devices report a cleared point on Up.
          pet.endDragDisplay();
          return;
        }
        if (point === undefined) return;
        if (event.type === TouchType.Down) {
          this.finger = point.id;
          pet.beginDragDisplay(point.displayX, point.displayY);
        } else if (event.type === TouchType.Move && point.id === this.finger) {
          pet.dragToDisplay(point.displayX, point.displayY);
        }
      })
  }
}
