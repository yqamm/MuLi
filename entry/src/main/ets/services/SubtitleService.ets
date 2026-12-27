/**
 * 字幕解析与条目（P0-3 的一半，对照 Pilink SubtitleSource / SubtitleView）。
 *
 * 只做本地可渲染的字幕：不碰 AI 字幕、不做云端同步。
 * 数据来自 B 站 player/v2 的 subtitle.subtitles（url 为 json，body 为 [{from,to,content}]）。
 */

export interface SubtitleItem {
  /** 起始时间（毫秒） */
  from: number;
  /** 结束时间（毫秒） */
  to: number;
  /** 字幕正文（已去首尾空白） */
  text: string;
}

/** 一个可用字幕轨（来自 player/v2 subtitle.subtitles） */
export interface SubtitleTrack {
  lan: string;
  lanDoc: string;
  url: string;
  /** 是否 AI 生成字幕（lan 以 ai- 开头） */
  ai: boolean;
}

export class SubtitleParser {
  /** 识别 AI 字幕（Pilink isAiSubtitleLan）：lan 形如 ai-zh / ai-en */
  static isAiLan(lan: string): boolean {
    return lan.indexOf('ai-') === 0;
  }

  /**
   * 规范化字幕轨 URL（Pilink normalizeSubtitleTrackUrl）：
   * 接口有时给协议相对的 //host/path，补成 https:；空串返回空。
   */
  static normalizeUrl(raw: string): string {
    const url: string = raw.trim();
    if (url.length === 0) {
      return '';
    }
    if (url.indexOf('//') === 0) {
      return `https:${url}`;
    }
    return url;
  }

  /**
   * 解析字幕 JSON（player/v2 字幕体，body 数组）。
   * 容错：缺字段 / 类型不对的条目直接跳过，不因一条坏数据抛异常。
   */
  static parse(body: string): Array<SubtitleItem> {
    const out: Array<SubtitleItem> = [];
    if (body.length === 0) {
      return out;
    }
    let root: Object | null = null;
    try {
      root = JSON.parse(body) as Object;
    } catch (e) {
      return out;
    }
    // 有的接口直接给数组，有的包一层 { body: [...] }
    let list: Array<Object> | null = null;
    if (Array.isArray(root)) {
      list = root as Array<Object>;
    } else if (root !== null) {
      const holder: Record<string, Object> | null = root as Record<string, Object>;
      const inner: Object | undefined = holder['body'];
      if (Array.isArray(inner)) {
        list = inner as Array<Object>;
      }
    }
    if (list === null) {
      return out;
    }
    for (let i = 0; i < list.length; i++) {
      const row: Object = list[i];
      if (row === null || row === undefined) {
        continue;
      }
      const rec: Record<string, Object> = row as Record<string, Object>;
      const from: number = SubtitleParser.msOf(rec['from']);
      const to: number = SubtitleParser.msOf(rec['to']);
      const content: string = SubtitleParser.textOf(rec['content']);
      if (to <= from || content.length === 0) {
        continue;
      }
      out.push({ from: from, to: to, text: content });
    }
    out.sort((a: SubtitleItem, b: SubtitleItem): number => a.from - b.from);
    return out;
  }

  /** 把 from/to 统一成毫秒：数字按原值，字符串按数字解析，其他归 0 */
  private static msOf(value: Object | undefined): number {
    if (typeof value === 'number') {
      return Math.max(0, Math.floor(value as number));
    }
    if (typeof value === 'string') {
      const parsed: number = Number.parseFloat(value as string);
      if (!Number.isNaN(parsed) && parsed > 0) {
        return Math.floor(parsed);
      }
    }
    return 0;
  }

  private static textOf(value: Object | undefined): string {
    if (typeof value === 'string') {
      return (value as string).trim();
    }
    return '';
  }

  /**
   * 取当前时刻应显示的字幕（可能存在重叠，取开始时间最晚的一条，更贴合「刚刚说话」）。
   */
  static pick(items: Array<SubtitleItem>, positionMs: number): SubtitleItem | null {
    let best: SubtitleItem | null = null;
    for (let i = 0; i < items.length; i++) {
      const item: SubtitleItem = items[i];
      if (item.from > positionMs) {
        break;
      }
      if (item.to > positionMs) {
        best = item;
      }
    }
    return best;
  }
}
