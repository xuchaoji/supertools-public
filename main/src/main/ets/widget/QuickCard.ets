interface QuickTile {
  tool: string
  label: string
  icon: string
  tint: string
  ink: string
}

let quickStorage = new LocalStorage()

@Entry(quickStorage)
@Component
struct QuickCard {
  @LocalStorageProp('id') quickFormId: string = ''
  @LocalStorageProp('size') quickSize: string = '4'
  @LocalStorageProp('key0') key0: string = 'record'
  @LocalStorageProp('label0') label0: string = '录屏'
  @LocalStorageProp('icon0') icon0: string = '●'
  @LocalStorageProp('key1') key1: string = 'notes'
  @LocalStorageProp('label1') label1: string = '笔记'
  @LocalStorageProp('icon1') icon1: string = '文'
  @LocalStorageProp('key2') key2: string = 'color'
  @LocalStorageProp('label2') label2: string = '取色器'
  @LocalStorageProp('icon2') icon2: string = '◈'
  @LocalStorageProp('key3') key3: string = 'qr'
  @LocalStorageProp('label3') label3: string = '二维码'
  @LocalStorageProp('icon3') icon3: string = '▦'
  @LocalStorageProp('key4') key4: string = 'web'
  @LocalStorageProp('label4') label4: string = '本地服务'
  @LocalStorageProp('icon4') icon4: string = '⇄'
  @LocalStorageProp('key5') key5: string = 'device'
  @LocalStorageProp('label5') label5: string = '设备信息'
  @LocalStorageProp('icon5') icon5: string = '◎'
  @LocalStorageProp('key6') key6: string = 'text'
  @LocalStorageProp('label6') label6: string = '编解码'
  @LocalStorageProp('icon6') icon6: string = 'A'
  @LocalStorageProp('key7') key7: string = 'home'
  @LocalStorageProp('label7') label7: string = '工具箱'
  @LocalStorageProp('icon7') icon7: string = '＋'

  @Builder
  tile($$: QuickTile) {
    Column({ space: 3 }) {
      Text($$.icon)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($$.ink)
        .textAlign(TextAlign.Center)
        .width(32)
        .height(32)
        .borderRadius(11)
        .backgroundColor($$.tint)
      Text($$.label)
        .fontSize(11)
        .fontColor('#F2F6FF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'MainAbility',
        params: { quickFormId: this.quickFormId, quickSize: this.quickSize, quickTool: $$.tool }
      })
    })
  }

  build() {
    Column() {
      Row() {
        this.tile({ tool: this.key0, label: this.label0, icon: this.icon0, tint: '#FFE0DB', ink: '#C24344' })
        this.tile({ tool: this.key1, label: this.label1, icon: this.icon1, tint: '#FFEDBC', ink: '#905708' })
        if (this.quickSize === '8') {
          this.tile({ tool: this.key2, label: this.label2, icon: this.icon2, tint: '#A8F1DE', ink: '#086557' })
          this.tile({ tool: this.key3, label: this.label3, icon: this.icon3, tint: '#C5E1FF', ink: '#1C59A3' })
        }
      }
      .width('100%')
      .layoutWeight(1)

      Row() {
        if (this.quickSize === '8') {
          this.tile({ tool: this.key4, label: this.label4, icon: this.icon4, tint: '#C5E1FF', ink: '#1C59A3' })
          this.tile({ tool: this.key5, label: this.label5, icon: this.icon5, tint: '#A8F1DE', ink: '#086557' })
          this.tile({ tool: this.key6, label: this.label6, icon: this.icon6, tint: '#E2D9FF', ink: '#663DB7' })
          this.tile({ tool: this.key7, label: this.label7, icon: this.icon7, tint: '#FFE0DB', ink: '#C24344' })
        } else {
          this.tile({ tool: this.key2, label: this.label2, icon: this.icon2, tint: '#A8F1DE', ink: '#086557' })
          this.tile({ tool: this.key3, label: this.label3, icon: this.icon3, tint: '#C5E1FF', ink: '#1C59A3' })
        }
      }
      .width('100%')
      .layoutWeight(1)

      Row() {
        Text('快捷工具').fontSize(11).fontColor('#C4D3E8')
        Text('编辑 ›').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#A8F1DE')
      }
      .width('94%')
      .height(26)
      .padding({ left: 10, right: 10 })
      .justifyContent(FlexAlign.SpaceBetween)
      .backgroundColor('#16FFFFFF')
      .borderRadius(13)
      .onClick(() => {
        postCardAction(this, {
          action: 'router',
          abilityName: 'MainAbility',
          params: { quickFormId: this.quickFormId, quickSize: this.quickSize, quickTool: 'edit' }
        })
      })
    }
    .width('100%')
    .height('100%')
    .padding({ top: 4, bottom: 8, left: 6, right: 6 })
    .linearGradient({ angle: 145, colors: [['#253D5D', 0], ['#131E35', 1]] })
  }
}
