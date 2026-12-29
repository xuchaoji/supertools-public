const DAY_MS: number = 86400000;

export class DateLabMath {
  static timestamp(text: string, milliseconds: boolean): number {
    const value = text.trim();
    if (!/^[+-]?\d+$/.test(value)) {
      return NaN;
    }
    const ms = Number(value) * (milliseconds ? 1 : 1000);
    return Number.isSafeInteger(ms) ? ms : NaN;
  }

  static parse(text: string, utc: boolean, dateOnly: boolean = false): number {
    const parts = /^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?)?$/.exec(text.trim());
    if (!parts || (dateOnly && parts[4])) {
      return NaN;
    }
    const year = Number(parts[1]);
    const month = Number(parts[2]) - 1;
    const day = Number(parts[3]);
    const hour = Number(parts[4] || '0');
    const minute = Number(parts[5] || '0');
    const second = Number(parts[6] || '0');
    const ms = Number((parts[7] || '').padEnd(3, '0'));
    if (year < 1 || hour > 23 || minute > 59 || second > 59) {
      return NaN;
    }
    // 不使用 Date.parse 的宽松解析；setFullYear 避免 0001–0099 被解释为 1901–1999。
    const date = new Date(0);
    if (utc) {
      date.setUTCFullYear(year, month, day);
      date.setUTCHours(hour, minute, second, ms);
      if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month || date.getUTCDate() !== day) {
        return NaN;
      }
    } else {
      date.setFullYear(year, month, day);
      date.setHours(hour, minute, second, ms);
      // 回读本地时间，拒绝非法日期及夏令时跳过的时刻。
      if (date.getFullYear() !== year || date.getMonth() !== month || date.getDate() !== day ||
        date.getHours() !== hour || date.getMinutes() !== minute || date.getSeconds() !== second) {
        return NaN;
      }
    }
    return date.getTime();
  }

  static format(ms: number, utc: boolean, dateOnly: boolean = false): string {
    const date = new Date(ms);
    const year = utc ? date.getUTCFullYear() : date.getFullYear();
    if (!Number.isFinite(year) || year < 1 || year > 9999) {
      return '';
    }
    const month = (utc ? date.getUTCMonth() : date.getMonth()) + 1;
    const day = utc ? date.getUTCDate() : date.getDate();
    const calendar = `${year.toString().padStart(4, '0')}-${month.toString().padStart(2, '0')}-${day.toString().padStart(2, '0')}`;
    if (dateOnly) {
      return calendar;
    }
    const hour = utc ? date.getUTCHours() : date.getHours();
    const minute = utc ? date.getUTCMinutes() : date.getMinutes();
    const second = utc ? date.getUTCSeconds() : date.getSeconds();
    return `${calendar} ${hour.toString().padStart(2, '0')}:${minute.toString().padStart(2, '0')}:${second.toString().padStart(2, '0')}.${date.getMilliseconds().toString().padStart(3, '0')}`;
  }

  // 将日历日期映射到 UTC 零点，避免本地夏令时的 23/25 小时日影响天数。
  static difference(start: string, end: string): number {
    return (DateLabMath.parse(end, true, true) - DateLabMath.parse(start, true, true)) / DAY_MS;
  }

  static shift(start: string, days: string): string {
    if (!/^[+-]?\d+$/.test(days.trim())) {
      return '';
    }
    return DateLabMath.format(DateLabMath.parse(start, true, true) + Number(days) * DAY_MS, true, true);
  }
}
