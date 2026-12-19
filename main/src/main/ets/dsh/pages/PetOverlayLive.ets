import { PetCanvas } from './PetCanvas';

@Entry
@Component
struct PetOverlayLive {
  build() {
    Stack() {
      PetCanvas()
    }.width('100%').height('100%').backgroundColor(Color.Transparent)
  }
}
