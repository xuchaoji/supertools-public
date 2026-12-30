import { ScrollHeader } from '../utils/ScrollHeader';
import { ToolLayout } from '../utils/ToolLayout';
import { HMRouter, HMRouterMgr, HMLifecycleState, IHMLifecycleOwner } from '@hadss/hmrouter';
import { loadWebText, saveWebText, webCopyName } from '../utils/WebFileEditor';
import { PageNames } from '../constant/PageNames';
import { SpKeys } from '../constant/SpKeys';
import { encodePreviewPath, WebServerUtil } from '../utils/WebServerUtil';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { FloatWindowUtil } from '../utils/FloatWindowUtil';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common, bundleManager } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { TargetConstants } from 'main/ets/TargetConstants';
import { AppUtil, PreferencesUtil } from '@pura/harmony-utils';
import { WallpaperHost } from '../components/WallpaperHost';
import { PageHeader } from '../components/PageHeader';
import { GlassBackButton } from '../components/GlassBackButton';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { LightSense } from '../utils/LightSense';
import { SafeArea } from '../utils/SafeArea';

// --- 类型定义 ---
interface MenuElement {
  value: string;
  action: () => void;
  enabled?: boolean;
}

class FileItem {
  name: string = "";
  size: number = 0;
  path: string = "";
  relativePath: string = "";
  isDir: boolean = false;
  modTime: number = 0;
  rateLimitMinutes: number = 0; // 新增：保存该文件的当前频控时间
}

class ClipboardItem {
  filePath: string = "";
  fileName: string = "";
  isDir: boolean = false;
  action: 'copy' | 'move' = 'copy';
}

// --- ViewModel ---
@ObservedV2
class WebViewModel {
  @Trace isServerRunning: boolean = false;
  @Trace serverStarting: boolean = false;
  @Trace serverPort: number = 8088;
  @Trace maxTransferMb: number = 200;
  @Trace bundleName: string = "";
  @Trace fileList: FileItem[] = [];
  @Trace currentPath: string = "";
  @Trace isEditing: boolean = false;
  @Trace editingFileContent: string = "";
  @Trace editingFilePath: string = "";
  @Trace editingFileName: string = "";
  @Trace previewUrl: string = "";
  @Trace isPreviewing: boolean = false;
  @Trace clipboard: ClipboardItem | null = null;
  webController: webview.WebviewController = new webview.WebviewController();
  rootDir: string = "";
  phyDirPath: string = "";
}

// --- 主页面 ---
@HMRouter({ pageUrl: PageNames.LOCAL_WEB_PAGE })
@ComponentV2
export struct LocalWebPage {
  @Event onExit: () => void = () => { HMRouterMgr.pop(); };
  @Event onHistory: () => void = () => { HMRouterMgr.push({ pageUrl: 'WebHistoryPage' }); };
  @Local viewModel: WebViewModel = new WebViewModel();
  private context = getContext(this) as common.UIAbilityContext;
  private newFolderDialogController: CustomDialogController | null = null;
  private renameDialogController: CustomDialogController | null = null;
  @Local dialogInputName: string = "";
  private renameTargetItem: FileItem | null = null;
  /** 沉浸光感：跟随系统深/浅色模式（顶部状态卡片毛玻璃用） */
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  @Local scrollHeader: ScrollHeader = new ScrollHeader();
  private bodyScroller: Scroller = new Scroller();
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private editorOriginal: string = '';
  private editorDisposed: boolean = false;
  private editRequest: number = 0;
  @Local editorLoading: boolean = false;
  @Local editorSaving: boolean = false;
  @Local editorConflict: boolean = false;
  private confirmingExit: boolean = false;
  private owner: IHMLifecycleOwner | null = null;
  private backObserver: () => boolean = () => this.closeLayer();
  private previewOrigin: string = '';
  private serverObserver: () => void = () => {
    const server = WebServerUtil.getInstance();
    this.viewModel.isServerRunning = server.isRunning;
    this.viewModel.serverStarting = server.isStarting;
  };

  aboutToAppear(): void {
    this.editorDisposed = false;
    if (this.context.abilityInfo.name !== 'LocalWebAbility') {
      this.owner = HMRouterMgr.getCurrentLifecycleOwner(this);
      this.owner?.addObserver(HMLifecycleState.onBackPressed, this.backObserver);
    }
    this.safeBottom = SafeArea.bottom();
    try {
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => {
        this.isDark = event.matches;
      });
    } catch (e) {
      this.isDark = false;
    }
    FloatWindowUtil.init(this.context);
    this.viewModel.rootDir = this.context.filesDir + '/wwwroot';
    let bundleName = this.context.applicationInfo.name;
    this.viewModel.phyDirPath = `/data/app/el2/100/base/${bundleName}/haps/main/files/wwwroot`;

    try {
      bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).then((data) => {
        this.viewModel.bundleName = data.name;
      });
    } catch (e) {
    }

    let server = WebServerUtil.getInstance();
    this.viewModel.maxTransferMb = PreferencesUtil.getNumberSync(SpKeys.WEB_SERVER_MAX_TRANSFER_MB, 200);
    server.setMaxTransferMb(this.viewModel.maxTransferMb);
    server.init(this.viewModel.rootDir, this.viewModel.serverPort);
    server.observe(this.serverObserver);
    this.refreshFileList();
  }

  aboutToDisappear(): void {
    this.editorDisposed = true;
    WebServerUtil.getInstance().unobserve(this.serverObserver);
    this.previewOrigin = '';
    this.owner?.removeObserver(HMLifecycleState.onBackPressed, this.backObserver);
    this.owner = null;
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  // --- 逻辑部分 ---
  refreshFileList(): void {
    try {
      let fullCurrentPath = this.viewModel.rootDir + this.viewModel.currentPath;
      if (!fs.accessSync(fullCurrentPath)) {
        fs.mkdirSync(fullCurrentPath, true);
      }

      let filenames = fs.listFileSync(fullCurrentPath);
      let items: FileItem[] = [];
      let server = WebServerUtil.getInstance(); // 获取 Server 实例读取频控

      filenames.forEach((name) => {
        let path = fullCurrentPath + '/' + name;
        try {
          let stat = fs.statSync(path);
          items.push({
            name: name,
            size: stat.size,
            path: path,
            relativePath: (this.viewModel.currentPath === "" ? "" : this.viewModel.currentPath + "/") + name,
            isDir: stat.isDirectory(),
            modTime: stat.mtime,
            rateLimitMinutes: stat.isDirectory() ? 0 : server.getRateLimitMinutes(path) // 读取频控分钟数
          });
        } catch (e) {
        }
      });

      items.sort((a, b) => {
        if (a.isDir && !b.isDir) {
          return -1;
        }
        if (!a.isDir && b.isDir) {
          return 1;
        }
        return a.name.localeCompare(b.name);
      });
      this.viewModel.fileList = items;
    } catch (e) {
      promptAction.showToast({ message: "刷新失败" });
    }
  }

  openRenameDialog(item: FileItem): void {
    this.renameTargetItem = item;
    this.dialogInputName = item.name;
    this.renameDialogController?.open();
  }

  execRename(): void {
    if (!this.renameTargetItem || !this.dialogInputName) {
      return;
    }
    try {
      let newPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + this.dialogInputName;
      if (fs.accessSync(newPath)) {
        promptAction.showToast({ message: "名称已存在" });
        return;
      }
      fs.renameSync(this.renameTargetItem.path, newPath);
      this.refreshFileList();
    } catch (e) {
    }
  }

  addToClipboard(item: FileItem, action: 'copy' | 'move'): void {
    this.viewModel.clipboard = {
      filePath: item.path,
      fileName: item.name,
      isDir: item.isDir,
      action: action
    };
    promptAction.showToast({ message: action === 'copy' ? "已复制" : "已准备移动" });
  }

  execPaste(): void {
    if (!this.viewModel.clipboard) {
      return;
    }
    const clip = this.viewModel.clipboard;
    let destPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + clip.fileName;

    if (destPath.startsWith(clip.filePath + '/')) {
      promptAction.showToast({ message: "无法粘贴到源文件夹内" });
      return;
    }

    if (fs.accessSync(destPath)) {
      let counter = 1;
      let originalName = clip.fileName;
      while (fs.accessSync(destPath)) {
        let dotIndex = originalName.lastIndexOf('.');
        let name = dotIndex > -1 ? originalName.substring(0, dotIndex) : originalName;
        let ext = dotIndex > -1 ? originalName.substring(dotIndex) : "";
        destPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + `${name}(${counter})${ext}`;
        counter++;
      }
    }

    try {
      if (clip.action === 'move') {
        fs.renameSync(clip.filePath, destPath);
        this.viewModel.clipboard = null;
      } else {
        clip.isDir ? this.copyDirRecursive(clip.filePath, destPath) : fs.copyFileSync(clip.filePath, destPath);
      }
      this.refreshFileList();
      promptAction.showToast({ message: "操作成功" });
    } catch (e) {
      promptAction.showToast({ message: "操作失败" });
    }
  }

  copyDirRecursive(src: string, dest: string): void {
    if (!fs.accessSync(dest)) {
      fs.mkdirSync(dest);
    }
    let files = fs.listFileSync(src);
    for (let file of files) {
      let srcPath = src + '/' + file;
      let destPath = dest + '/' + file;
      let stat = fs.statSync(srcPath);
      stat.isDirectory() ? this.copyDirRecursive(srcPath, destPath) : fs.copyFileSync(srcPath, destPath);
    }
  }

  duplicateItem(item: FileItem): void {
    try {
      let destPath = "";
      let counter = 1;
      let originalName = item.name;
      let dotIndex = originalName.lastIndexOf('.');
      let name = dotIndex > -1 ? originalName.substring(0, dotIndex) : originalName;
      let ext = dotIndex > -1 ? originalName.substring(dotIndex) : "";

      do {
        let suffix = counter === 1 ? "_copy" : `_copy(${counter})`;
        destPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + `${name}${suffix}${ext}`;
        counter++;
      } while (fs.accessSync(destPath));

      item.isDir ? this.copyDirRecursive(item.path, destPath) : fs.copyFileSync(item.path, destPath);
      this.refreshFileList();
    } catch (e) {
    }
  }

  async importFiles(): Promise<void> {
    try {
      let documentPicker = new picker.DocumentViewPicker();
      let result = await documentPicker.select({ maxSelectNumber: 10 });
      if (result.length > 0) {
        result.forEach((uri) => {
          try {
            let originalName = "file";
            try {
              originalName = decodeURIComponent(uri).split('/').pop() || "file";
            } catch (e) {
            }
            let file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
            let destPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + originalName;
            let counter = 1;
            while (fs.accessSync(destPath)) {
              let dotIndex = originalName.lastIndexOf('.');
              let name = dotIndex > -1 ? originalName.substring(0, dotIndex) : originalName;
              let ext = dotIndex > -1 ? originalName.substring(dotIndex) : "";
              destPath = this.viewModel.rootDir + this.viewModel.currentPath + '/' + `${name}(${counter})${ext}`;
              counter++;
            }
            fs.copyFileSync(file.fd, destPath);
            fs.closeSync(file);
          } catch (e) {
          }
        });
        this.refreshFileList();
      }
    } catch (e) {
    }
  }

  createFolder(): void {
    if (!this.dialogInputName) {
      return;
    }
    try {
      let path = this.viewModel.rootDir + this.viewModel.currentPath + '/' + this.dialogInputName;
      if (!fs.accessSync(path)) {
        fs.mkdirSync(path);
      }
      this.refreshFileList();
    } catch (e) {
    }
  }

  deleteItem(item: FileItem): void {
    try {
      item.isDir ? this.deleteRecursive(item.path) : fs.unlinkSync(item.path);
      this.refreshFileList();
    } catch (e) {
    }
  }

  private deleteRecursive(path: string): void {
    if (fs.statSync(path).isDirectory()) {
      fs.listFileSync(path).forEach(f => {
        let p = path + "/" + f;
        fs.statSync(p).isDirectory() ? this.deleteRecursive(p) : fs.unlinkSync(p);
      });
      fs.rmdirSync(path);
    } else {
      fs.unlinkSync(path);
    }
  }

  async toggleServer(enabled: boolean): Promise<void> {
    const server = WebServerUtil.getInstance();
    if (server.isStarting || enabled === server.isRunning) return;
    if (!enabled) {
      server.stop();
      if (PreferencesUtil.getBooleanSync(SpKeys.AUTO_START_ENABLED, true)) {
        PreferencesUtil.put(SpKeys.WEB_SERVER_ON, false);
        console.info('[StateRestore] put WEB_SERVER_ON = false');
      }
      if (TargetConstants.HAS_FLOATING_PERM) {
        FloatWindowUtil.destroyFloatWindow();
      }
      BackgroundServiceManager.stopWebServer();
    } else {
      try {
        await server.start();
      } catch (e) {
        const error = e as BusinessError;
        if (error.message === 'Web start cancelled') return;
        const occupied = error.code === 2303198 || error.message === 'Web port occupied';
        promptAction.showToast({ message: occupied ? '端口 8088 已占用，请释放端口后重试' :
          `Web 服务启动失败，请检查网络与端口后重试${error.code ? '（' + error.code + '）' : ''}` });
        return;
      }
      if (!server.isRunning) return;
      if (PreferencesUtil.getBooleanSync(SpKeys.AUTO_START_ENABLED, true)) {
        PreferencesUtil.put(SpKeys.WEB_SERVER_ON, true);
      }
      if (TargetConstants.HAS_FLOATING_PERM) FloatWindowUtil.showFloatWindow();
      BackgroundServiceManager.startWebServer(server.getIpAddress(), true);
    }
  }

  enterFolder(item: FileItem): void {
    this.viewModel.currentPath = this.viewModel.currentPath + "/" + item.name;
    this.refreshFileList();
  }

  goBack(): void {
    let path = this.viewModel.currentPath;
    if (path === "") {
      return;
    }
    let lastSlash = path.lastIndexOf('/');
    this.viewModel.currentPath = lastSlash <= 0 ? "" : path.substring(0, lastSlash);
    this.refreshFileList();
  }

  showTransferLimitMenu(): void {
    const limits: number[] = [50, 100, 200, 500, 1024];
    promptAction.showActionMenu({
      title: `单次上传/下载上限（当前 ${this.viewModel.maxTransferMb} MB）`,
      buttons: [
        { text: '50 MB', color: '#007DFF' },
        { text: '100 MB', color: '#007DFF' },
        { text: '200 MB', color: '#007DFF' },
        { text: '500 MB', color: '#007DFF' },
        { text: '1024 MB', color: '#007DFF' }
      ]
    }).then(data => {
      if (data.index < 0 || data.index >= limits.length) return;
      const value: number = limits[data.index];
      this.viewModel.maxTransferMb = value;
      WebServerUtil.getInstance().setMaxTransferMb(value);
      PreferencesUtil.put(SpKeys.WEB_SERVER_MAX_TRANSFER_MB, value);
      promptAction.showToast({ message: `单次传输上限已设为 ${value} MB` });
    }).catch(() => {});
  }

  showHdcGuide(): void {
    let remotePath = `${this.viewModel.phyDirPath}\/`;
    if (this.viewModel.currentPath !== "") {
      remotePath += this.viewModel.currentPath.substring(1) + "/";
    }
    let command = `hdc file send "local_file" "${remotePath}"`;

    let devMessage =
      `调试路径：\n${remotePath}\n\n示例：\n${command}\n\nHDC推送场景需要授予权限：\nhdc shell chmod 777 -R ${this.viewModel.phyDirPath}\/`;
    let message = `由于鸿蒙系统机制，可能后台无法常驻;\n如出现，建议使用小窗模式运行;\n或联系作者通过调试证书安装。`;
    promptAction.showDialog({
      title: 'web服务常驻说明', message: TargetConstants.IS_AG_TARGET ? message : devMessage,
      buttons: [{ text: '关闭', color: '#666' }, { text: 'ok', color: '#007DFF' }]
    }).then(resp => {
      if (resp.index === 1) {
        let data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, remotePath);
        pasteboard.getSystemPasteboard().setData(data);
        promptAction.showToast({ message: "理解万岁~" });
      }
    });
  }

  canEdit(name: string): boolean {
    const exts = ['.txt', '.json', '.html', '.css', '.js', '.md', '.xml', '.ts', '.ets'];
    return exts.some(ext => name.toLowerCase().endsWith(ext));
  }

  async openEditor(item: FileItem): Promise<void> {
    if (this.viewModel.isEditing || this.editorDisposed) return;
    const request = ++this.editRequest;
    this.editorLoading = true;
    this.viewModel.editingFilePath = item.path;
    this.viewModel.editingFileName = item.name;
    this.viewModel.isEditing = true;
    try {
      const loaded = await loadWebText(item.path);
      if (this.editorDisposed || request !== this.editRequest) return;
      if (typeof loaded !== 'string') {
        this.finishEditing();
        promptAction.showToast({ message: '文件超过 2 MiB，不支持在线编辑' });
        return;
      }
      this.editorOriginal = loaded;
      this.viewModel.editingFileContent = loaded;
      this.editorLoading = false;
    } catch (e) {
      if (this.editorDisposed || request !== this.editRequest) return;
      this.finishEditing();
      promptAction.showToast({ message: "读取失败" });
    }
  }

  private finishEditing(): void {
    ++this.editRequest;
    this.editorLoading = false;
    this.editorSaving = false;
    this.editorConflict = false;
    this.viewModel.isEditing = false;
    this.viewModel.editingFileContent = '';
    this.viewModel.editingFileName = '';
    this.viewModel.editingFilePath = '';
    this.editorOriginal = '';
  }

  private closeLayer(): boolean {
    if (this.viewModel.isEditing) {
      if (this.editorSaving || this.confirmingExit) return true;
      if (this.editorLoading || this.viewModel.editingFileContent === this.editorOriginal) {
        this.finishEditing();
      } else {
        this.confirmExit();
      }
      return true;
    }
    if (this.viewModel.isPreviewing) {
      this.closePreview();
      return true;
    }
    return false;
  }

  private async confirmExit(): Promise<void> {
    this.confirmingExit = true;
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: '文件尚未保存', message: `是否保存对 ${this.viewModel.editingFileName} 的修改？`,
        buttons: [{ text: '继续编辑', color: '#777777' }, { text: '放弃修改', color: '#D94848' },
          { text: this.editorConflict ? '另存副本' : '保存', color: '#007DFF' }]
      });
      if (this.editorDisposed) return;
      if (result.index === 1) this.finishEditing();
      if (result.index === 2) await this.saveFile();
    } catch (_) {
      // 返回键或点遮罩取消弹窗：保留编辑现场。
    } finally {
      this.confirmingExit = false;
    }
  }

  async saveFile(): Promise<void> {
    if (!this.viewModel.isEditing || this.editorLoading || this.editorSaving || this.editorDisposed) return;
    const text = this.viewModel.editingFileContent;
    if (!this.editorConflict && text === this.editorOriginal) {
      this.finishEditing();
      return;
    }
    this.editorSaving = true;
    const request = this.editRequest;
    let copyName = '';
    try {
      if (this.editorConflict) copyName = webCopyName(this.viewModel.editingFileName);
      const status = await saveWebText(this.context.filesDir, this.viewModel.editingFilePath, this.editorOriginal,
        text, copyName);
      if (this.editorDisposed || request !== this.editRequest) return;
      if (status === 'oversize') {
        promptAction.showToast({ message: '内容超过 2 MiB，请缩减后保存或复制备份' });
        return;
      }
      if (status === 'conflict') {
        this.editorConflict = true;
        return;
      }
      if (status !== 'saved') throw new Error('Unexpected editor result');
    } catch (e) {
      if (this.editorDisposed || request !== this.editRequest) return;
      promptAction.showToast({ message: '保存失败，已保留编辑内容，请检查存储空间后重试' });
      return;
    } finally {
      if (!this.editorDisposed && request === this.editRequest) this.editorSaving = false;
    }
    this.finishEditing();
    this.refreshFileList();
    promptAction.showToast({ message: copyName ? `已另存为 ${copyName}` : '保存成功' });
  }

  openPreview(item: FileItem): void {
    if (this.viewModel.isPreviewing || this.viewModel.isEditing) return;
    try {
      const path = encodePreviewPath(item.relativePath);
      this.previewOrigin = `https://${util.generateRandomUUID(true).toLowerCase()}.invalid`;
      this.viewModel.previewUrl = this.previewOrigin + path;
      this.viewModel.isPreviewing = true;
    } catch (_) {
      this.previewOrigin = '';
      promptAction.showToast({ message: '无法创建本地预览，请检查文件名后重试' });
    }
  }

  private closePreview(): void {
    this.previewOrigin = '';
    this.viewModel.isPreviewing = false;
    this.viewModel.previewUrl = '';
  }

  // --- 新增：展示频控菜单 ---
  showRateLimitMenu(item: FileItem): void {
    promptAction.showActionMenu({
      title: `设置访问频控: \n${item.name}`,
      buttons: [
        { text: '无频控', color: '#007DFF' },
        { text: '1分钟', color: '#007DFF' },
        { text: '3分钟', color: '#007DFF' },
        { text: '5分钟', color: '#007DFF' },
        { text: '10分钟', color: '#007DFF' },
        { text: '30分钟', color: '#007DFF' }
      ]
    }).then(data => {
      const minutesMap: Record<number, number> = {
        0: 0, 1: 1, 2: 3, 3: 5, 4: 10, 5: 30
      };
      if (data.index >= 0 && data.index <= 5) {
        let minutes = minutesMap[data.index];
        WebServerUtil.getInstance().setRateLimit(item.path, minutes);

        this.refreshFileList(); // 设置完成后刷新列表状态

        if (minutes === 0) {
          promptAction.showToast({ message: "已取消该文件的频控限制" });
        } else {
          promptAction.showToast({ message: `已设置成功，冷却时间：${minutes}分钟` });
        }
      }
    }).catch((err: Error) => {
      console.info("ActionMenu canceled");
    });
  }

  getMenuItems(item: FileItem): MenuElement[] {
    let menus: MenuElement[] = [];
    if (!item.isDir && this.canEdit(item.name)) {
      menus.push({ value: '编辑代码', action: () => this.openEditor(item) });
    }

    // 如果是普通文件，允许设置访问频控
    if (!item.isDir) {
      menus.push({ value: '设置频控', action: () => this.showRateLimitMenu(item) });
    }

    menus.push({ value: '重命名', action: () => this.openRenameDialog(item) });
    menus.push({ value: '创建副本', action: () => this.duplicateItem(item) });
    menus.push({ value: '复制', action: () => this.addToClipboard(item, 'copy') });
    menus.push({ value: '移动 (剪切)', action: () => this.addToClipboard(item, 'move') });
    menus.push({
      value: '删除',
      action: () => {
        promptAction.showDialog({
          title: '删除', message: `确认删除 ${item.name}?`,
          buttons: [{ text: '取消', color: '#666' }, { text: '删除', color: '#F00' }]
        }).then(r => {
          if (r.index === 1) {
            this.deleteItem(item)
          }
        })
      }
    });
    return menus;
  }

  // --- UI 构建 ---

  @Builder
  InputDialog(title: string, onConfirm: () => void) {
    Column() {
      Text(title).fontSize(18).fontWeight(FontWeight.Bold).margin({ bottom: 15 })
      TextInput({ placeholder: "请输入名称", text: this.dialogInputName })
        .onChange((val) => {
          this.dialogInputName = val;
        })
        .backgroundColor(ImmersiveStyles.inputBg())
        .backdropBlur(ImmersiveStyles.inputBlur())
        .borderRadius(ImmersiveStyles.inputRadius())
        .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
        .width('100%').margin({ bottom: 20 })
      Row() {
        GlassButton({
          label: "取消",
          fillWidth: true,
          bgColor: '#F5F5F5',
          textColor: '#666',
          strokeWidth: 0,
          blurRadius: 0,
          btnHeight: 40,
          padX: 16,
          onAction: () => {
            this.newFolderDialogController?.close();
            this.renameDialogController?.close();
          }
        })
          .layoutWeight(1)
          .margin({ right: 10 })
        GlassButton({
          label: "确定",
          fillWidth: true,
          bgColor: '#007DFF',
          textColor: Color.White,
          strokeWidth: 0,
          blurRadius: 0,
          btnHeight: 40,
          padX: 16,
          onAction: () => {
            onConfirm();
            this.newFolderDialogController?.close();
            this.renameDialogController?.close();
          }
        })
          .layoutWeight(1)
      }.width('100%')
    }.padding(20).backgroundColor($r('sys.color.ohos_id_color_background'))
  }

  @Builder
  HeaderSection() {
    Column() {
      GlassCard() {
        Row() {
        Column() {
          Row() {
            Text(this.viewModel.serverStarting ? '服务启动中…' : (this.viewModel.isServerRunning ? '服务运行中' : '服务已停止'))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.viewModel.isServerRunning ? $r('sys.color.ohos_id_color_connected') :
                $r('sys.color.ohos_id_color_warning'))
            GlassButton({
              label: "?",
              fillWidth: true,
              bgColor: $r('sys.color.ohos_id_color_tertiary'),
              textColor: $r('sys.color.ohos_id_color_text_primary'),
              strokeWidth: 0,
              blurRadius: 0,
              btnHeight: 20,
              radius: 10,
              fontSize: 12,
              onAction: () => { this.showHdcGuide(); }
            })
              .width(20)
              .margin({ left: 8 })
          }

          if (this.viewModel.isServerRunning) {
            Text(WebServerUtil.getInstance().getAccessUrl())
              .fontSize(14)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .margin({ top: 4 })
              .onClick(() => {
                let data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
                  WebServerUtil.getInstance().getAccessUrl());
                pasteboard.getSystemPasteboard().setData(data);
                promptAction.showToast({ message: '访问地址已复制' });
              })
            Text(`单次传输上限 ${this.viewModel.maxTransferMb} MB（点击设置）`)
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .margin({ top: 4 })
              .onClick(() => this.showTransferLimitMenu())
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)

        Button('访问记录')
          .fontSize(13).height(36).padding({ left: 10, right: 10 })
          .backgroundColor('#180A59F7').fontColor($r('sys.color.font_emphasize'))
          .margin({ right: 8 })
          .onClick(() => { this.onHistory(); })
        Toggle({ type: ToggleType.Switch, isOn: this.viewModel.isServerRunning || this.viewModel.serverStarting })
          .enabled(!this.viewModel.serverStarting)
          .onChange((enabled: boolean) => this.toggleServer(enabled))
      }
      // 光感状态卡片：通透玻璃 + 边缘折射（非磨砂），壁纸透出
      .padding(ToolLayout.card)
      }
    }
    .width('100%')
    .padding({ left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.gap, bottom: ToolLayout.gap })
  }

  @Builder
  OperationSection() {
    Column() {
      Row() {
        if (this.viewModel.currentPath !== '') {
          GlassBackButton({ diameter: 32, iconSize: 18 })
            .accessibilityText('返回上级目录').onClick(() => this.goBack()).margin({ right: 8 })
        }
        Text(this.viewModel.currentPath === "" ? "根目录" : `...${this.viewModel.currentPath}`)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .padding({
        left: 16,
        right: 16,
        top: 12,
        bottom: 8
      })

      Row() {
        GlassButton({
          label: "导入",
          btnHeight: 32,
          fontSize: 13,
          padX: 14,
          onAction: () => { this.importFiles(); }
        })
          .margin({ right: 10 })
        GlassButton({
          label: "建文件夹",
          btnHeight: 32,
          fontSize: 13,
          padX: 14,
          onAction: () => {
            this.dialogInputName = "";
            this.newFolderDialogController?.open();
          }
        })
          .margin({ right: 10 })
        Blank()
        GlassButton({
          label: "刷新",
          btnHeight: 32,
          fontSize: 13,
          padX: 14,
          onAction: () => { this.refreshFileList(); }
        })
      }.width('100%').padding({ left: 16, right: 16, bottom: 12 })
    }
  }

  @Builder
  FileListSection() {
    List({ scroller: this.bodyScroller }) {
      ForEach(this.viewModel.fileList, (item: FileItem) => {
        ListItem() {
          GlassCard() {
            Row() {
              Row() {
                Text(item.isDir ? "📂" : (item.name.endsWith('.json') ? "{ }" : "📄")).fontSize(24).margin({ right: 12 })
                Column() {
                  Text(item.name).fontSize(16).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })

                  // --- 显示文件大小与频控标签 ---
                  Row() {
                    Text(item.isDir ? "文件夹" : (item.size / 1024).toFixed(1) + " KB")
                      .fontSize(12)
                      .fontColor($r('sys.color.ohos_id_color_text_secondary'))

                    // 如果有频控且不是文件夹，展示橙色小标签
                    if (!item.isDir && item.rateLimitMinutes > 0) {
                      Text(`⏱️ ${item.rateLimitMinutes}分钟`)
                        .fontSize(10)
                        .fontColor('#FF9800')
                        .backgroundColor('#FFF3E0')
                        .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                        .borderRadius(4)
                        .margin({ left: 8 })
                    }
                  }.alignItems(VerticalAlign.Center).margin({ top: 4 })

                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              }
              .layoutWeight(1)
              .onClick(() => {
                item.isDir ? this.enterFolder(item) : this.openPreview(item)
              })

              // bindMenu 需要直接挂在原生可点击节点上；GlassButton 内部会消费点击事件，
              // 导致绑定在自定义组件外层的菜单无法弹出。
              Button("⚙️")
                .type(ButtonType.Normal)
                .fontSize(22)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .width(40)
                .height(40)
                .bindMenu(this.getMenuItems(item))
            }
            .padding(12).width('100%')
          }
        }
      })
      if (this.viewModel.fileList.length === 0) {
        ListItem() {
          Text("空文件夹")
            .fontSize(14)
            .fontColor('#999')
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(20)
        }
      }
    }.layoutWeight(1).divider({ strokeWidth: 1, color: $r('sys.color.ohos_id_color_list_separator') })
      .onDidScroll((dy: number, state: ScrollState) => {
        this.scrollHeader.update(this.getUIContext(), dy, state, this.bodyScroller.currentOffset().yOffset);
      })
      .onReachStart(() => this.scrollHeader.reset(this.getUIContext()))
  }

  @Builder
  EditorLayer() {
    Column() {
      Row() {
        GlassButton({
          label: "取消",
          isEnabled: !this.editorSaving,
          bgColor: Color.Transparent,
          textColor: $r('sys.color.ohos_id_color_text_secondary'),
          strokeWidth: 0,
          blurRadius: 0,
          padX: 16,
          onAction: () => { this.closeLayer(); }
        })
        Text(`编辑: ${this.viewModel.editingFileName}`)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        GlassButton({
          label: this.editorLoading ? '读取中' : this.editorSaving ? '保存中' : this.editorConflict ? '另存副本' : '保存',
          isEnabled: !this.editorLoading && !this.editorSaving,
          bgColor: Color.Transparent,
          textColor: '#007DFF',
          strokeWidth: 0,
          blurRadius: 0,
          padX: 16,
          onAction: () => {
            this.saveFile();
          }
        })
      }.height(56).width('100%').border({ width: { bottom: 1 }, color: $r('sys.color.ohos_id_color_list_separator') })

      if (this.editorConflict) {
        Text('原文件已变更或删除。可继续编辑，再点击「另存副本」保存到同一目录，不覆盖原文件。')
          .fontSize(14).padding(12).width('100%').fontColor($r('sys.color.ohos_id_color_text_primary'))
      }
      TextArea({ text: this.viewModel.editingFileContent })
        .enabled(!this.editorLoading && !this.editorSaving)
        .onChange((val) => {
          if (!this.editorLoading && !this.editorSaving && this.viewModel.isEditing) {
            this.viewModel.editingFileContent = val;
          }
        })
        .layoutWeight(1)
        .width('100%')
        .fontFamily('Monospace')
        .fontSize(14)
        .backgroundColor(ImmersiveStyles.inputBg())
        .backdropBlur(ImmersiveStyles.inputBlur())
        .borderRadius(ImmersiveStyles.inputRadius())
        .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
        .padding(12)
        .backgroundColor($r('sys.color.ohos_id_color_background'))
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
    }.width('100%').height('100%').padding({ bottom: this.safeBottom })
    .position({ x: 0, y: 0 }).zIndex(200).backgroundColor($r('sys.color.ohos_id_color_background'))
  }

  @Builder
  PreviewLayer() {
    Column() {
      Row() {
        Text("本地预览 · 仅限静态资源")
          .fontWeight(FontWeight.Bold)
          .margin({ left: 16 })
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Blank()
        GlassButton({
          label: "关闭",
          bgColor: Color.Transparent,
          textColor: $r('sys.color.ohos_id_color_text_primary'),
          strokeWidth: 0,
          blurRadius: 0,
          padX: 16,
          onAction: () => {
            this.closePreview();
          }
        })
      }.height(50).width('100%').border({ width: { bottom: 1 }, color: $r('sys.color.ohos_id_color_list_separator') })

      Web({ src: this.viewModel.previewUrl, controller: this.viewModel.webController }).layoutWeight(1).width('100%')
        .fileAccess(false)
        .allowWindowOpenMethod(false)
        .onLoadIntercept((event) => !event || !this.previewOrigin ||
          !event.data.getRequestUrl().startsWith(this.previewOrigin + '/'))
        .onInterceptRequest((event) => WebServerUtil.getInstance().previewResponse(this.previewOrigin,
          event?.request.getRequestUrl() ?? '', event?.request.getRequestMethod() ?? ''))
    }.position({ x: 0, y: 0 }).zIndex(100).backgroundColor($r('sys.color.ohos_id_color_background'))
  }

  build() {
    NavDestination() {
      // 全局壁纸宿主：本地 web 服务页继承主页壁纸背景
      WallpaperHost() {
        Stack() {
          Column() {
            // ---------- 标题栏 ----------
            if (!this.scrollHeader.hidden) {
              Column() {
                PageHeader({ title: '本地 Web 服务', subtitle: '局域网静态文件服务与网页上传',
                  onBack: () => { if (!this.closeLayer()) this.onExit(); } })
                  .padding(ToolLayout.headerArea())
              }
              .width('100%')
              .transition(ScrollHeader.transition())
            }

            this.HeaderSection()
            Divider().color($r('sys.color.ohos_id_color_list_separator'))
            this.OperationSection()

          if (this.viewModel.clipboard) {
            Row() {
              Text(`已选择: ${this.viewModel.clipboard.fileName} (${this.viewModel.clipboard.action === 'move' ?
                '移动' : '复制'})`)
                .fontSize(12)
                .fontColor(Color.White)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              GlassButton({
                label: "取消",
                bgColor: '#FFFFFF',
                textColor: '#007DFF',
                strokeWidth: 0,
                blurRadius: 0,
                btnHeight: 24,
                radius: 12,
                fontSize: 12,
                padX: 10,
                onAction: () => { this.viewModel.clipboard = null; }
              })
                .margin({ right: 8 })
              GlassButton({
                label: "粘贴到此处",
                bgColor: '#FFFFFF',
                textColor: '#007DFF',
                strokeWidth: 0,
                blurRadius: 0,
                btnHeight: 24,
                radius: 12,
                fontSize: 12,
                padX: 10,
                onAction: () => { this.execPaste(); }
              })
            }
            .width('100%')
            .padding({
              left: 16,
              right: 16,
              top: 8,
              bottom: 8
            })
            .backgroundColor('#007DFF')
          }

          this.FileListSection()
        }
        .height('100%').width('100%')
        .enabled(!this.viewModel.isEditing && !this.viewModel.isPreviewing)
        .backgroundColor(Color.Transparent)
        // 文件列表 List 会一直铺到屏幕底部，需避让系统手势条，否则最后一行被压住
        .padding({ bottom: this.safeBottom })

        if (this.viewModel.isEditing) {
          this.EditorLayer()
        }
        if (this.viewModel.isPreviewing) {
          this.PreviewLayer()
        }
        }
      }
    }
    .title("超熵实验室 Web")
    // 隐藏标题栏：否则标题栏白底会在状态栏下方形成一条白条，挡住壁纸
    .hideTitleBar(true)
    .onBackPressed(() => this.closeLayer())
    .backgroundColor(Color.Transparent)
    .onReady((context: NavDestinationContext) => {
      this.newFolderDialogController = new CustomDialogController({
        builder: () => {
          this.InputDialog("新建文件夹", () => this.createFolder())
        },
        alignment: DialogAlignment.Center
      });
      this.renameDialogController = new CustomDialogController({
        builder: () => {
          this.InputDialog("重命名", () => this.execRename())
        },
        alignment: DialogAlignment.Center
      });
    })
  }
}
