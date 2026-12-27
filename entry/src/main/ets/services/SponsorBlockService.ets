/**
 * 视频空降助手（SponsorBlock）服务。
 *
 * 数据源：BilibiliSponsorBlock 社区（原 hanydd/BilibiliSponsorBlock 已于 2026-12-04 停止维护并关停服务端）。
 * V2.2.4 起改接社区续作「我将如闪电般空降」的公共 API（bsb.prts.cc），接口协议不变。
 *
 * 查询：GET https://bsb.prts.cc/api/skipSegments?videoID={bvid}&cid={cid}
 * 上报：GET https://bsb.prts.cc/api/viewedVideoSponsorTime?UUID={uuid}
 * （上报只带 uuid、无响应体，用 GET 而不是 POST —— PiliNara 同款行为。）
 */

import { BiliHttp, J } from './BiliHttp';

/** 空降助手分类展示信息（配置页列表用） */
export class SponsorCategoryInfo {
  key: string = '';
  title: string = '';
  desc: string = '';
  color: string = '#888888';
}

/** 空降助手用户统计（GET /api/userInfo） */
export class SponsorUserInfo {
  viewCount: number = 0;
  minutesSaved: number = 0;
  segmentCount: number = 0;
}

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

  private static info(key: string, title: string, desc: string, color: string): SponsorCategoryInfo {
    const item: SponsorCategoryInfo = new SponsorCategoryInfo();
    item.key = key;
    item.title = title;
    item.desc = desc;
    item.color = color;
    return item;
  }

  /** 全部分类（顺序与 SponsorBlock 官方一致，配置页按此渲染） */
  static all(): Array<SponsorCategoryInfo> {
    const list: Array<SponsorCategoryInfo> = [];
    list.push(SponsorCategory.info(SponsorCategory.SPONSOR, '赞助广告',
      '视频中直接推广金主产品的片段', '#00d46a'));
    list.push(SponsorCategory.info(SponsorCategory.SELF_PROMO, '自我推广',
      'UP 主宣传自己的频道、周边或其它作品', '#ffbf00'));
    list.push(SponsorCategory.info(SponsorCategory.EXCLUSIVE_ACCESS, '独家/会员推广',
      '推广只有会员或特定渠道才能看到的内容', '#008aff'));
    list.push(SponsorCategory.info(SponsorCategory.INTERACTION, '互动求三连',
      '提醒点赞、投币、收藏、关注的片段', '#cc00ff'));
    list.push(SponsorCategory.info(SponsorCategory.POI_HIGHLIGHT, '精彩时刻',
      '精彩看点、高光回放', '#ff1684'));
    list.push(SponsorCategory.info(SponsorCategory.INTRO, '开场动画',
      '片头动画或固定开场白', '#00ffff'));
    list.push(SponsorCategory.info(SponsorCategory.OUTRO, '片尾',
      '片尾字幕、结束画面', '#0202ed'));
    list.push(SponsorCategory.info(SponsorCategory.PREVIEW, '回顾预告',
      '本集回顾或下集预告', '#008fd6'));
    list.push(SponsorCategory.info(SponsorCategory.FILLER, '填充内容',
      '与主题无关的填充、闲聊片段', '#7300ff'));
    list.push(SponsorCategory.info(SponsorCategory.MUSIC_OFFTOPIC, '音乐无关',
      '非音乐视频中的歌曲片段', '#ff9900'));
    list.push(SponsorCategory.info(SponsorCategory.PADDING, '黑屏填充',
      '黑屏、静音等填充片段', '#cccccc'));
    list.push(SponsorCategory.info(SponsorCategory.JUMPSCARE, '惊吓片段',
      '突然出现的惊吓画面或音效', '#ff0000'));
    return list;
  }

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
  /** SponsorBlock 社区公共服务器（V2.2.4：原 bsbsb.top 已停止维护，改用社区续作 bsb.prts.cc） */
  static readonly DEFAULT_SERVER: string = 'https://bsb.prts.cc';

  /**
   * 拉取一个视频的空降片段。
   * 失败 / 没有数据返回空数组 —— 空降助手是「补充信息」，绝不能拖垮起播。
   */
  static async segments(bvid: string, cid: number,
    server: string = SponsorBlockService.DEFAULT_SERVER,
    userId: string = ''): Promise<Array<SponsorSegment>> {
    try {
      // 服务器是第三方社区站，不是 b 站 API：不带 Cookie、不带 b 站 Referer
      const base: string = server.replace(/\/+$/, '');
      const query: Record<string, string> = { 'videoID': bvid, 'cid': `${cid}` };
      if (userId.length > 0) {
        query['userID'] = userId;
      }
      const res: Record<string, Object> = await BiliHttp.getJson(
        base.replace('https://', ''), '/api/skipSegments', query, server + '/');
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

  /** 检查服务器在线状态（GET /api/status/uptime 返回数字文本，PiliNara 同款判定） */
  static async uptime(server: string = SponsorBlockService.DEFAULT_SERVER): Promise<boolean> {
    try {
      const base: string = server.replace(/\/+$/, '');
      const text: string = await BiliHttp.getText(base.replace('https://', ''), '/api/status/uptime',
        {}, base + '/');
      return text.trim().length > 0 && /^\d+$/.test(text.trim());
    } catch (err) {
      return false;
    }
  }

  /** 查询该用户 ID 的社区统计数据（观看次数 / 节省分钟数 / 提交片段数） */
  static async userInfo(userId: string,
    server: string = SponsorBlockService.DEFAULT_SERVER): Promise<SponsorUserInfo | null> {
    if (userId.length === 0) {
      return null;
    }
    try {
      const base: string = server.replace(/\/+$/, '');
      const body: Record<string, Object> = await BiliHttp.getJson(
        base.replace('https://', ''), '/api/userInfo',
        { 'userID': userId, 'values': '["viewCount","minutesSaved","segmentCount"]' }, base + '/');
      const info: SponsorUserInfo = new SponsorUserInfo();
      info.viewCount = J.num(body, 'viewCount');
      info.minutesSaved = J.num(body, 'minutesSaved');
      info.segmentCount = J.num(body, 'segmentCount');
      return info;
    } catch (err) {
      return null;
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
