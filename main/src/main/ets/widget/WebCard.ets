interface WebCardRow {
  arrow: string
  name: string
  time: string
  count: string
}

let webStorage = new LocalStorage()

@Entry(webStorage)
@Component
struct WebCard {
  @LocalStorageProp('id') formId: string = ''
  @LocalStorageProp('size') cardSize: string = '4'
  @LocalStorageProp('status') status: string = '待确认'
  @LocalStorageProp('updated') updated: string = '--:--'
  @LocalStorageProp('mode') mode: string = '最近访问'
  @LocalStorageProp('rows') rows: string = '0'
  @LocalStorageProp('name0') name0: string = ''
  @LocalStorageProp('time0') time0: string = ''
  @LocalStorageProp('count0') count0: string = ''
  @LocalStorageProp('arrow0') arrow0: string = ''
  @LocalStorageProp('name1') name1: string = ''
  @LocalStorageProp('time1') time1: string = ''
  @LocalStorageProp('count1') count1: string = ''
  @LocalStorageProp('arrow1') arrow1: string = ''
  @LocalStorageProp('name2') name2: string = ''
  @LocalStorageProp('time2') time2: string = ''
  @LocalStorageProp('count2') count2: string = ''
  @LocalStorageProp('arrow2') arrow2: string = ''

  @Builder
  fileLine($$: WebCardRow) {
    Row({ space: 6 }) {
      Text($$.arrow === '' ? '·' : $$.arrow)
        .fontSize(14).fontWeight(FontWeight.Bold)
        .fontColor($$.arrow === '↑' ? '#FFC68C' : '#85F5DC')
        .width(17).height(17).textAlign(TextAlign.Center)
        .backgroundColor('#15FFFFFF').borderRadius(6)
      Text($$.name)
        .layoutWeight(1).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor('#F5FCFF').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text($$.time)
        .fontSize(11).maxLines(1).fontColor('#C0D8E4')
      Text($$.count)
        .width(52).textAlign(TextAlign.End).fontSize(11).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor('#9FEBD8')
    }
    .width('100%').height(22)
  }

  @Builder
  compactFile() {
    Column({ space: 4 }) {
      Row({ space: 5 }) {
        if (this.arrow0 !== '') {
          Text(this.arrow0).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor(this.arrow0 === '↑' ? '#FFC68C' : '#85F5DC')
        }
        Text(this.name0)
          .layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor('#F5FCFF')
      }
      .width('100%')
      Row({ space: 3 }) {
        Text(this.time0).fontSize(10).maxLines(1).fontColor('#C0D8E4')
        Text(this.count0)
          .layoutWeight(1).textAlign(TextAlign.End).fontSize(10).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor('#9FEBD8')
      }
      .width('100%')
    }
    .width('100%')
  }

  build() {
    Column() {
      Column() {
        Row({ space: 5 }) {
          Text('Web 服务').fontSize(14).fontWeight(FontWeight.Bold).fontColor('#F5FCFF').maxLines(1)
          if (this.cardSize === '8') {
            Text(this.mode).fontSize(11).fontColor('#A5CCD4').maxLines(1)
          }
          Blank()
          Text(this.status).fontSize(10).maxLines(1)
            .fontColor(this.status === '运行中' ? '#85F5DC' : (this.status === '待确认' ? '#FFD498' : '#C0D8E4'))
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor('#18FFFFFF').borderRadius(10)
        }
        .width('100%').height(22)
        if (this.cardSize !== '8') {
          Text(this.mode).width('100%').fontSize(11).fontColor('#A5CCD4').maxLines(1)
        }
        Column() {
          if (this.rows === '0') {
            Text(this.mode === '指定文件' ? '点编辑选择文件' : '暂无访问记录')
              .fontSize(13).fontColor('#C0D8E4').maxLines(1)
          } else if (this.cardSize === '8') {
            this.fileLine({ arrow: this.arrow0, name: this.name0, time: this.time0, count: this.count0 })
            if (this.rows === '2' || this.rows === '3') {
              this.fileLine({ arrow: this.arrow1, name: this.name1, time: this.time1, count: this.count1 })
            }
            if (this.rows === '3') {
              this.fileLine({ arrow: this.arrow2, name: this.name2, time: this.time2, count: this.count2 })
            }
          } else {
            this.compactFile()
          }
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      }
      .width('100%').layoutWeight(1)
      .onClick(() => {
        postCardAction(this, {
          action: 'router', abilityName: 'MainAbility',
          params: { quickFormId: this.formId, quickSize: this.cardSize, quickTool: 'web' }
        })
      })
      Row() {
        Text('更新 ' + this.updated).fontSize(10).fontColor('#C0D8E4').maxLines(1)
        Text('编辑 ›').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#85F5DC').maxLines(1)
      }
      .width('100%').height(25).padding({ left: 8, right: 8 })
      .justifyContent(FlexAlign.SpaceBetween).backgroundColor('#16FFFFFF').borderRadius(13)
      .onClick(() => {
        postCardAction(this, {
          action: 'router', abilityName: 'MainAbility',
          params: { quickFormId: this.formId, quickSize: this.cardSize, quickTool: 'webEdit' }
        })
      })
    }
    .width('100%').height('100%')
    .padding({ top: 9, bottom: 8, left: 11, right: 11 })
    .linearGradient({ angle: 145, colors: [['#164C54', 0], ['#13263E', 1]] })
  }
}
