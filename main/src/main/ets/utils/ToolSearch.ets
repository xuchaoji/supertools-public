// 仅补充检索词，不定义入口；调用方先按当前版本、开关过滤卡片。
const TOOL_ALIASES: Record<string, string> = {
  'App Linking 解析': 'applinking deeplink 深度链接 应用链接',
  'H5 页面打开': '浏览器 网页 网址 browser url',
  '录屏': 'lp 屏幕录制 录制视频 gif 实况图 screenrecord',
  '本地web服务': '局域网 文件传输 文件共享 上传 下载 http server',
  '取色器': 'qsq 颜色 色值 rgb color picker',
  '字符串转换': 'zfczh 编码 解码 base64 urlencode urldecode',
  'JSON 工作台': 'jsongzt json格式化 美化 beautify',
  '文本对比': 'wbdb diff 差异比较 文本比较',
  '文件哈希': 'wjhx hash md5 sha1 sha256 sha512 摘要 校验和',
  '时间戳与日期': 'sjc rq unix timestamp date 时间转换',
  '正则实验室': 'zz zzsys regex regexp 正则匹配',
  'Markdown': 'md 笔记 bj 便签 文档 notes',
  '二维码生成': 'ewm qrcode qr 生成二维码',
  'DSH 面板': 'deepseek harness agent 智能体',
  '网络抓包': 'wlzb zb proxy http https har 抓包 代理',
  'CPAMC': 'cliproxyapi cpa 配额 额度',
  'SSH 终端': 'zd shell terminal 服务器 远程连接',
  'HDC 调试': 'zd 终端 shell terminal 鸿蒙调试 hilog 日志',
  '设备信息': 'sbxx 硬件 系统信息 device info',
  '屏幕标尺': 'pmbc 尺子 分辨率 ruler',
  '压测工具': 'yc cpu 压力测试 stress',
  'Router 页面跳转': '路由 页面跳转',
  '模拟游戏': 'mnyx game'
};

export function matchesTool(name: string, description: string, query: string): boolean {
  const words = query.trim().toLowerCase().split(/\s+/);
  const fields = `${name} ${description} ${TOOL_ALIASES[name] ?? ''}`.toLowerCase();
  const compact = fields.replace(/[\s_-]+/g, '');
  return words.every((word: string) => {
    const token = word.replace(/[_-]+/g, '');
    return fields.includes(word) || (token.length > 0 && compact.includes(token));
  });
}
