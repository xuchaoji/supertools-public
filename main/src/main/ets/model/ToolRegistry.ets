// 值是持久化协议，发布后不要改名或复用。新增工具须在此登记。
export enum ToolId {
  APP_LINKING = 'app_linking',
  H5 = 'h5',
  SCREEN_RECORD = 'screen_record',
  LOCAL_WEB = 'local_web',
  COLOR_PICKER = 'color_picker',
  STRING_CONVERT = 'string_convert',
  JSON_LAB = 'json_lab',
  TEXT_DIFF = 'text_diff',
  FILE_HASH = 'file_hash',
  DATE_LAB = 'date_lab',
  REGEX_LAB = 'regex_lab',
  MARKDOWN = 'markdown',
  QR_CODE = 'qr_code',
  DSH = 'dsh',
  PROXY = 'proxy',
  CPAMC = 'cpamc',
  SSH = 'ssh',
  HDC = 'hdc',
  ROUTER_DEMO = 'router_demo',
  ADS_KIT = 'ads_kit',
  ADS_SDK = 'ads_sdk',
  ADS_HSP = 'ads_hsp',
  GAME_DEMO = 'game_demo',
  DEVICE_INFO = 'device_info',
  SCREEN_RULER = 'screen_ruler',
  CPU_STRESS = 'cpu_stress'
}

interface ToolDefinition {
  id: ToolId;
  legacyName: string;
  title?: string;
  aliases: string;
}

// legacyName 是旧版本布局的键，必须保留。改显示名只需增改 title。
const tools: ToolDefinition[] = [
  { id: ToolId.APP_LINKING, legacyName: 'App Linking 解析', aliases: 'applinking deeplink 深度链接 应用链接' },
  { id: ToolId.H5, legacyName: 'H5 页面打开', aliases: '浏览器 网页 网址 browser url' },
  { id: ToolId.SCREEN_RECORD, legacyName: '录屏', aliases: 'lp 屏幕录制 录制视频 gif 实况图 screenrecord' },
  { id: ToolId.LOCAL_WEB, legacyName: '本地web服务', aliases: '局域网 文件传输 文件共享 上传 下载 http server' },
  { id: ToolId.COLOR_PICKER, legacyName: '取色器', aliases: 'qsq 颜色 色值 rgb color picker' },
  { id: ToolId.STRING_CONVERT, legacyName: '字符串转换', aliases: 'zfczh 编码 解码 base64 urlencode urldecode' },
  { id: ToolId.JSON_LAB, legacyName: 'JSON 工作台', aliases: 'jsongzt json格式化 美化 beautify' },
  { id: ToolId.TEXT_DIFF, legacyName: '文本对比', aliases: 'wbdb diff 差异比较 文本比较' },
  { id: ToolId.FILE_HASH, legacyName: '文件哈希', aliases: 'wjhx hash md5 sha1 sha256 sha512 摘要 校验和' },
  { id: ToolId.DATE_LAB, legacyName: '时间戳与日期', aliases: 'sjc rq unix timestamp date 时间转换' },
  { id: ToolId.REGEX_LAB, legacyName: '正则实验室', aliases: 'zz zzsys regex regexp 正则匹配' },
  { id: ToolId.MARKDOWN, legacyName: 'Markdown', aliases: 'md 笔记 bj 便签 文档 notes' },
  { id: ToolId.QR_CODE, legacyName: '二维码生成', aliases: 'ewm qrcode qr 生成二维码' },
  { id: ToolId.DSH, legacyName: 'DSH 面板', aliases: 'deepseek harness agent 智能体' },
  { id: ToolId.PROXY, legacyName: '网络抓包', aliases: 'wlzb zb proxy http https har 抓包 代理' },
  { id: ToolId.CPAMC, legacyName: 'CPAMC', aliases: 'cliproxyapi cpa 配额 额度' },
  { id: ToolId.SSH, legacyName: 'SSH 终端', aliases: 'zd shell terminal 服务器 远程连接' },
  { id: ToolId.HDC, legacyName: 'HDC 调试', aliases: 'zd 终端 shell terminal 鸿蒙调试 hilog 日志' },
  { id: ToolId.ROUTER_DEMO, legacyName: 'Router 页面跳转', aliases: '路由 页面跳转' },
  { id: ToolId.ADS_KIT, legacyName: 'AdsKit广告测试', aliases: '' },
  { id: ToolId.ADS_SDK, legacyName: '广告 SDK 自测', aliases: '' },
  { id: ToolId.ADS_HSP, legacyName: 'Ads Hsp广告', aliases: '' },
  { id: ToolId.GAME_DEMO, legacyName: '模拟游戏', aliases: 'mnyx game' },
  { id: ToolId.DEVICE_INFO, legacyName: '设备信息', aliases: 'sbxx 硬件 系统信息 device info' },
  { id: ToolId.SCREEN_RULER, legacyName: '屏幕标尺', aliases: 'pmbc 尺子 分辨率 ruler' },
  { id: ToolId.CPU_STRESS, legacyName: '压测工具', aliases: 'yc cpu 压力测试 stress' }
];

const byId = new Map<string, ToolDefinition>();
const legacyIds = new Map<string, string>();
for (const tool of tools) {
  byId.set(tool.id, tool);
  legacyIds.set(tool.legacyName, tool.id);
}

export function toolTitle(id: string): string {
  const tool = byId.get(id);
  return tool?.title ?? tool?.legacyName ?? id;
}

export function toolAliases(id: string): string {
  return byId.get(id)?.aliases ?? '';
}

// 不依赖当前可见列表：隐藏入口和其他构建目标的工具也能迁移。
export function normalizeToolOrder(saved: string[]): string[] {
  const ids: string[] = [];
  for (const key of saved) {
    if (typeof key !== 'string') continue;
    const id = legacyIds.get(key) ?? key;
    if (byId.has(id) && !ids.includes(id)) ids.push(id);
  }
  return ids;
}

export function normalizeToolSizes(saved: Record<string, number>): Record<string, number> {
  const sizes: Record<string, number> = {};
  for (const tool of tools) {
    const current = saved[tool.id];
    const legacy = saved[tool.legacyName];
    // 混合格式中优先使用有效 ID 值，损坏时仍能恢复旧尺寸。
    const size = current === 1 || current === 2 || current === 3 ? current : legacy;
    if (size === 1 || size === 2 || size === 3) sizes[tool.id] = size;
  }
  return sizes;
}
