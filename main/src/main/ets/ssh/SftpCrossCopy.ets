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
      Text('仅普通文件。先经本机加密会话下载到应用缓存，再上传到所选会话上次打开 SFTP 的目录；不覆盖同名文件，成功或失败后清理缓存。需保持两个会话连接。').fontSize(12).fontColor('#B8CDE1')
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
      if (this.busy) { Text('队列中的取消会中止当前步骤，不能保证已提交文件的去留。').fontSize(12).fontColor('#E6A0A6') }
    }.width('100%').height('100%').padding(14).backgroundColor('#0C121B')
  }
}
