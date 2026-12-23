/**
 * 视频空降助手（SponsorBlock）服务。
 *
 * 数据源：BilibiliSponsorBlock（https://github.com/hanydd/BilibiliSponsorBlock），
 * 与 PiliNara 接的是同一套社区数据库 —— 用户标记的「空降时间点 / 恰饭片段 /
 * 三连提醒」等片段，播放器按配置自动跳过或仅提示。
 *
 * API 文档：https://github.com/hanydd/BilibiliSponsorBlock/wiki/API
 * 查询：GET https://www.bsbsb.top/api/skipSegments?videoID={bvid}&cid={cid}
 * 上报：GET https://www.bsbsb.top/api/viewedVideoSponsorTime?UUID={uuid}
 * （上报只带 uuid、无响应体，用 GET 而不是 POST —— PiliNara 同款行为。）
 */

import { BiliHttp } from './BiliHttp';

/** 片段分类（与社区数据库的 category 字段一一对应） */
export class SponsorCategory {
  static readonly SPONSOR: string = 'sponsor';
  static readonly SELF_PROMO: string = 'selfpromo';
  static readonly EXCLUSIVE_ACCESS: string = 'exclusive_access';
  static readonly INTERACTION: string = 'interaction';
  static readonly POI_HIGHLIGHT: string = 'poi_highlight';
  static readonly INTRO: string = 'intro';
  static readonly OUTRO: string = 'outro';
  static readonly PREVIEW: string = 'preview';
  static readonly FILLER: string = 'filler';
  static readonly MUSIC_OFFTOPIC: string = 'music_offtopic';
  static readonly PADDING: string = 'padding';
  static readonly JUMPSCARE: string = 'jumpscare';

  /** 短标题（进度条图例 / 跳过提示用） */
  static shortTitle(category: string): string {
    switch (category) {
      case SponsorCategory.SPONSOR:
        return '赞助';
      case SponsorCategory.SELF_PROMO:
        return '推广';
      case SponsorCategory.EXCLUSIVE_ACCESS:
        return '品牌合作';
      case SponsorCategory.INTERACTION:
        return '三连提醒';
      case SponsorCategory.POI_HIGHLIGHT:
        return '精彩时刻';
      case SponsorCategory.INTRO:
        return '开场动画';
      case SponsorCategory.OUTRO:
        return '片尾';
      case SponsorCategory.PREVIEW:
        return '预览';
      case SponsorCategory.FILLER:
        return '离题';
      case SponsorCategory.MUSIC_OFFTOPIC:
        return '非音乐';
      case SponsorCategory.PADDING:
        return '填充内容';
      case SponsorCategory.JUMPSCARE:
        return '惊吓';
      default:
        return category;
    }
  }

  /** 图例颜色（与 PiliNara 的 SegmentType 色板一致，进度条分段标记用） */
  static color(category: string): string {
    switch (category) {
      case SponsorCategory.SPONSOR:
        return '#00d400';
      case SponsorCategory.SELF_PROMO:
        return '#ffff00';
      case SponsorCategory.EXCLUSIVE_ACCESS:
        return '#008a5c';
      case SponsorCategory.INTERACTION:
        return '#cc00ff';
      case SponsorCategory.POI_HIGHLIGHT:
        return '#ff1684';
      case SponsorCategory.INTRO:
        return '#00ffff';
      case SponsorCategory.OUTRO:
        return '#0202ed';
      case SponsorCategory.PREVIEW:
        return '#008fd6';
      case SponsorCategory.FILLER:
        return '#7300FF';
      case SponsorCategory.MUSIC_OFFTOPIC:
        return '#ff9900';
      case SponsorCategory.PADDING:
        return '#222222';
      case SponsorCategory.JUMPSCARE:
        return '#e53935';
      default:
        return '#888888';
    }
  }
}

/** 单个空降片段（segment 单位为秒，内部转 ms 存放） */
export class SponsorSegment {
  /** 分类名（SponsorCategory.* 之一） */
  category: string = '';
  /** 起止时间（毫秒） */
  startMs: number = 0;
  endMs: number = 0;
  /** 社区片段 uuid（上报已观看用） */
  uuid: string = '';
  /** 视频总时长（毫秒，服务端带的校正参考） */
  videoDurationMs: number = 0;
  /** 动作类型：skip=跳过 / poi=跳到该点 / full=整个视频 / mute=静音（MuLi 只做跳过类） */
  actionType: string = '';

  static fromJson(obj: Record<string, Object>): SponsorSegment | null {
    const seg: Object | undefined = obj['segment'];
    if (!Array.isArray(seg) || seg.length < 2) {
      return null;
    }
    const category: string = `${obj['category'] ?? ''}`;
    const startSec: number = Number(seg[0]);
    const endSec: number = Number(seg[1]);
    if (!isFinite(startSec) || !isFinite(endSec)) {
      return null;
    }
    const item: SponsorSegment = new SponsorSegment();
    item.category = category;
    item.startMs = Math.round(startSec * 1000);
    item.endMs = Math.round(endSec * 1000);
    item.uuid = `${obj['UUID'] ?? ''}`;
    const vd: Object | undefined = obj['videoDuration'];
    item.videoDurationMs = vd === undefined ? 0 : Math.round(Number(vd) * 1000);
    const action: Object | undefined = obj['actionType'];
    item.actionType = Array.isArray(action) && action.length > 0 ? `${action[0]}` : `${action ?? ''}`;
    return item;
  }
}

export class SponsorBlockService {
  /** BilibiliSponsorBlock 公共服务器（与 PiliNara 默认值一致） */
  static readonly DEFAULT_SERVER: string = 'https://www.bsbsb.top';

  /**
   * 拉取一个视频的空降片段。
   * 失败 / 没有数据返回空数组 —— 空降助手是「补充信息」，绝不能拖垮起播。
   */
  static async segments(bvid: string, cid: number,
    server: string = SponsorBlockService.DEFAULT_SERVER): Promise<Array<SponsorSegment>> {
    try {
      // 服务器是第三方社区站，不是 b 站 API：不带 Cookie、不带 b 站 Referer
      const base: string = server.replace(/\/+$/, '');
      const res: Record<string, Object> = await BiliHttp.getJson(
        base.replace('https://', ''), '/api/skipSegments',
        { 'videoID': bvid, 'cid': `${cid}` }, server + '/');
      if (!Array.isArray(res)) {
        return [];
      }
      const list: Array<Object> = res as Array<Object>;
      const out: Array<SponsorSegment> = [];
      for (let i = 0; i < list.length; i++) {
        const item: SponsorSegment | null =
          SponsorSegment.fromJson(list[i] as Record<string, Object>);
        if (item !== null && item.endMs >= item.startMs) {
          out.push(item);
        }
      }
      out.sort((a: SponsorSegment, b: SponsorSegment) => a.startMs - b.startMs);
      return out;
    } catch (err) {
      console.warn(`MuLiSponsorBlock segments failed: ${String(err)}`);
      return [];
    }
  }

  /** 上报「已跟随跳过」一次片段（帮助社区统计；失败静默） */
  static async reportViewed(uuid: string,
    server: string = SponsorBlockService.DEFAULT_SERVER): Promise<void> {
    if (uuid.length === 0) {
      return;
    }
    try {
      const base: string = server.replace(/\/+$/, '');
      await BiliHttp.getJson(base.replace('https://', ''), '/api/viewedVideoSponsorTime',
        { 'UUID': uuid }, server + '/');
    } catch (err) {
      // 上报失败不影响任何体验
    }
  }
}
