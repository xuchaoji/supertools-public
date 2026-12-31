@ComponentV2
export struct SftpCrossCopy {
  @Param source: string = '';
  @Param name: string = '';
  @Param targets: string[] = [];
  @Param busy: boolean = false;
  @Param status: string = '';
  @Event choose: (index: number) => void = () => {};
  @Event cancel: () => void = () => {};
  @Event hide: () => void = () => {};

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('跨会话传送').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#EAF3FF').layoutWeight(1)
        Button('收起').height(34).fontSize(13).backgroundColor('#20394E').enabled(!this.busy).onClick(() => this.hide())
      }.width('100%')
      Text(`来源 ${this.source} · ${this.name}`).width('100%').fontSize(13).fontColor('#79D5FF').maxLines(3)
      Text('仅普通文件。经本机内存流式中转，不写本地缓存。目标为另一会话最近打开的目录，同名不覆盖。请保持两边连接。').fontSize(12).fontColor('#B8CDE1')
      if (!this.targets.length) {
        Text('没有可用的其他会话。请先连接另一个服务器并打开一次 SFTP 文件面板，再回来重试。').fontSize(14).fontColor('#E6C687')
      }
      List() {
        ForEach(this.targets, (label: string, index: number) => {
          ListItem() {
            Button(label).width('100%').height(44).fontSize(13).backgroundColor('#173A52').fontColor('#DFEEFE')
              .enabled(!this.busy).onClick(() => this.choose(index))
          }.padding({ top: 4, bottom: 4 })
        }, (label: string, index: number) => `${index}:${label}`)
      }.width('100%').layoutWeight(1)
      if (this.status) { Text(this.status).fontSize(13).fontColor('#E4CFA0').width('100%') }
      if (this.busy && this.status !== '正在提交目标文件…') {
        Button('停止传送').height(38).fontSize(14).backgroundColor('#69343B').onClick(() => this.cancel())
      }
    }.width('100%').height('100%').padding(14).backgroundColor('#0C121B')
  }
}
