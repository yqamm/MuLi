import { BiliHttp, BiliCookie, J } from './BiliHttp';
import { WbiSign } from './WbiSign';
import { DynamicService } from './DynamicService';
import { AuthService } from './AuthService';
import {
  DynamicCard,
  FollowTag,
  RelationPage,
  RelationUser,
  SpaceArchivePage,
  SpaceArticle,
  SpaceArticlePage,
  SpaceBangumi,
  SpaceBangumiPage,
  SpaceBundle,
  SpaceSeasonSeries,
  SpaceSeasonSeriesPage,
  UserSpace,
  VideoCard
} from '../model/BiliModels';
import { shortCount } from '../common/Format';

const TAG = 'MuLiSpace';

/** 空间接口被风控时的退避间隔（实测 acc/info 连打两次即 -799，必须拉开时间） */
const RETRY_DELAY_MS: number = 1600;

/**
 * 其他用户主页数据源（V2.1.2）。
 *
 * 接口清单与注意点（均为实测结论）：
 * - /x/space/wbi/acc/info 拿昵称/头像/签名/等级/背景图（top_photo_v2.l_img 优先），
 *   **必须 wbi 签名**，且极易被 -352/-412 风控 → 失败后隔 1.6s 重试一次，再失败就在
 *   feed/space 的作者模块里兜底昵称头像；
 * - /x/space/wbi/arc/search 拿投稿列表，**必须 wbi 签名**，时长只有 "mm:ss" 字符串；
 * - /x/polymer/web-dynamic/v1/feed/space 拿该用户的动态，**必须 wbi 签名**，
 *   且**不能**带 dm_img_* 参数，IP 属地只能从这里取；
 * - /x/relation/stat 与 /x/space/navnum 无需签名，稳定返回粉丝数与投稿数。
 */
export class SpaceService {
  /** 主页首屏：资料 + 首屏动态（一次请求喂两个模块，IP 属地从动态里取） */
  static async bundle(mid: number): Promise<SpaceBundle> {
    const result: SpaceBundle = new SpaceBundle();
    let dynamics: Array<DynamicCard> = [];
    try {
      dynamics = await DynamicService.loadSpace(mid, '');
    } catch (err) {
      console.warn(`${TAG} feed/space failed: ${String(err)}`);
    }
    result.dynamics = dynamics;

    const space: UserSpace = await SpaceService.profile(mid);
    // acc/info 拿不到（风控）时用动态作者字段兜底，保证页面不是空白
    if (!space.resolved && dynamics.length > 0) {
      const first: DynamicCard = dynamics[0];
      space.mid = mid;
      space.name = first.authorName;
      space.face = first.authorFace;
    }
    for (let i = 0; i < dynamics.length; i++) {
      if (dynamics[i].pubLocation.length > 0) {
        space.ipLocation = dynamics[i].pubLocation;
        break;
      }
    }
    result.space = space;
    return result;
  }

  /** 仅资料（详情页作者行 / 卡片长按进主页时用） */
  static async profile(mid: number): Promise<UserSpace> {
    const space: UserSpace = new UserSpace();
    space.mid = mid;
    const info: Record<string, Object> | null = await SpaceService.accInfo(mid);
    if (info !== null) {
      SpaceService.fillFromAccInfo(space, info);
      space.resolved = true;
    }
    // acc/info 的 is_followed 在登录态下并不可靠（经常回 0），关系接口才准（V2.1.7）
    const relation: boolean | null = await SpaceService.relationFollowed(mid);
    if (relation !== null) {
      space.followed = relation;
    }
    await SpaceService.fillCounters(space);
    return space;
  }

  /**
   * 关注状态：/x/relation?fid= 的 attribute 才是权威值。
   * 2 = 已关注、6 = 互粉、128 = 特别关注；未登录或接口失败返回 null（保留原值）。
   */
  private static async relationFollowed(mid: number): Promise<boolean | null> {
    if (mid <= 0 || !BiliCookie.isLogin()) {
      return null;
    }
    try {
      const query: Record<string, string> = {};
      query['fid'] = `${mid}`;
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/relation', query, `https://space.bilibili.com/${mid}`);
      const code: number = J.num(body, 'code');
      const attribute: number = J.num(J.obj(body, 'data'), 'attribute');
      console.info(`${TAG} relation mid=${mid} code=${code} attribute=${attribute}`);
      if (code !== 0) {
        return null;
      }
      return attribute === 2 || attribute === 6 || attribute === 128;
    } catch (err) {
      console.warn(`${TAG} relation failed: ${String(err)}`);
      return null;
    }
  }

  /** 供播放页作者栏用：只要布尔值，未登录 / 失败按「未关注」处理 */
  static async isFollowing(mid: number): Promise<boolean> {
    const followed: boolean | null = await SpaceService.relationFollowed(mid);
    return followed === true;
  }

  private static async accInfo(mid: number): Promise<Record<string, Object> | null> {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const params: Record<string, string> = {};
        params['mid'] = `${mid}`;
        params['token'] = '';
        params['platform'] = 'web';
        params['web_location'] = '1550101';
        const query: Record<string, string> = await WbiSign.signQuery(params);
        const body: Record<string, Object> = await BiliHttp.getJson(
          BiliHttp.API_HOST, '/x/space/wbi/acc/info', query, `https://space.bilibili.com/${mid}`);
        const code: number = J.num(body, 'code');
        if (code === 0) {
          return J.obj(body, 'data');
        }
        console.warn(`${TAG} acc/info code=${code} mid=${mid} attempt=${attempt}`);
        // -352 风控 / -799 请求过于频繁 / -412 封禁：全部按「退避后重试一次」处理
        if (attempt === 0) {
          await SpaceService.delay(RETRY_DELAY_MS);
          WbiSign.invalidate();
        }
      } catch (err) {
        console.warn(`${TAG} acc/info failed: ${String(err)}`);
        if (attempt === 0) {
          await SpaceService.delay(RETRY_DELAY_MS);
        }
      }
    }
    return null;
  }

  private static fillFromAccInfo(space: UserSpace, data: Record<string, Object>): void {
    space.name = J.str(data, 'name');
    space.face = J.str(data, 'face').replace(/^http:/, 'https:');
    space.sign = J.str(data, 'sign');
    space.level = J.num(data, 'level');
    space.cover = SpaceService.coverOf(data);
    space.followed = J.bool(data, 'is_followed');
  }

  /** 顶部背景：top_photo_v2.l_img > top_photo（旧字段无域名）> 空（页面回退头像大图） */
  private static coverOf(data: Record<string, Object>): string {
    const v2: Record<string, Object> = J.obj(data, 'top_photo_v2');
    let cover: string = J.str(v2, 'l_img');
    if (cover.length === 0) {
      cover = J.str(v2, 'l_200h_img');
    }
    if (cover.length === 0) {
      const legacy: string = J.str(data, 'top_photo');
      if (legacy.length > 0) {
        cover = legacy.startsWith('http') ? legacy : `https://i0.hdslb.com/${legacy}`;
      }
    }
    return cover.replace(/^http:/, 'https:');
  }

  /** 粉丝 / 关注 / 投稿数：两个轻接口，任一失败就留空 */
  private static async fillCounters(space: UserSpace): Promise<void> {
    try {
      const query: Record<string, string> = {};
      query['vmid'] = `${space.mid}`;
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/relation/stat', query, `https://space.bilibili.com/${space.mid}`);
      if (J.num(body, 'code') === 0) {
        const data: Record<string, Object> = J.obj(body, 'data');
        space.followerText = shortCount(J.num(data, 'follower'));
        space.followingText = shortCount(J.num(data, 'following'));
      }
    } catch (err) {
      console.warn(`${TAG} relation stat failed: ${String(err)}`);
    }
    try {
      const query: Record<string, string> = {};
      query['mid'] = `${space.mid}`;
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/space/navnum', query, `https://space.bilibili.com/${space.mid}`);
      if (J.num(body, 'code') === 0) {
        space.archiveText = shortCount(J.num(J.obj(body, 'data'), 'video'));
      }
    } catch (err) {
      console.warn(`${TAG} navnum failed: ${String(err)}`);
    }
  }

  /**
   * 投稿列表分页。
   * vlist 里没有 duration 数字字段，只有 "19:33" 这种 length 字符串，需要自己解析成秒。
   */
  static async archives(mid: number, page: number, pageSize: number,
    order: string = 'pubdate'): Promise<SpaceArchivePage> {
    const result: SpaceArchivePage = new SpaceArchivePage();
    result.page = page;
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['ps'] = `${pageSize}`;
    params['pn'] = `${page}`;
    params['order'] = order;
    params['platform'] = 'web';
    params['web_location'] = '1550101';
    const query: Record<string, string> = await WbiSign.signQuery(params);
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/space/wbi/arc/search', query, `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `投稿接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    SpaceService.parseArchiveCards(result, data, mid, pageSize);
    console.info(`${TAG} archives mid=${mid} page=${page} got=${result.cards.length} total=${result.total}`);
    return result;
  }

  /**
   * UP 主主页二级搜索（V2.1.7）：在该 UP 主自己的投稿里按关键词检索。
   *
   * 与投稿列表同一个接口，只多一个 keyword；标题里的 `<em class="keyword">` 高亮标记
   * 不能直接上屏，先剥标签再解码 HTML 实体，否则列表里会出现一堆 `&amp;`。
   */
  static async searchArchives(mid: number, keyword: string, page: number,
    pageSize: number): Promise<SpaceArchivePage> {
    const result: SpaceArchivePage = new SpaceArchivePage();
    result.page = page;
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['keyword'] = keyword;
    params['ps'] = `${pageSize}`;
    params['pn'] = `${page}`;
    params['tid'] = '0';
    params['order'] = 'pubdate';
    params['platform'] = 'web';
    params['web_location'] = '333.1387';
    params['order_avoided'] = 'true';
    const query: Record<string, string> = await WbiSign.signQuery(params);
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/space/wbi/arc/search', query, `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `搜索接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    SpaceService.parseArchiveCards(result, data, mid, pageSize);
    console.info(`${TAG} search mid=${mid} page=${page} keyword=${keyword} got=${result.cards.length} total=${result.total}`);
    return result;
  }

  /** 投稿列表 / 搜索共用的 vlist 解析 */
  private static parseArchiveCards(result: SpaceArchivePage, data: Record<string, Object>,
    mid: number, pageSize: number): void {
    const pageInfo: Record<string, Object> = J.obj(data, 'page');
    result.total = J.num(pageInfo, 'count');
    const list: Record<string, Object> = J.obj(data, 'list');
    const vlist: Array<Object> = J.arr(list, 'vlist');
    for (let i = 0; i < vlist.length; i++) {
      const item: Record<string, Object> = vlist[i] as Record<string, Object>;
      const title: string = SpaceService.cleanTitle(J.str(item, 'title'));
      if (title.length === 0) {
        continue;
      }
      result.cards.push({
        aid: J.num(item, 'aid'),
        bvid: J.str(item, 'bvid'),
        cid: 0,
        title: title,
        cover: J.str(item, 'pic').replace(/^http:/, 'https:'),
        author: J.str(item, 'author'),
        authorFace: '',
        authorMid: mid,
        duration: SpaceService.parseLength(J.str(item, 'length')),
        pubTs: J.num(item, 'created'),
        viewText: `${shortCount(J.num(item, 'play'))}播放`,
        danmuText: `${shortCount(J.num(item, 'video_review'))}弹幕`,
        likeText: '',
        replyText: `${shortCount(J.num(item, 'comment'))}评论`,
        cornerText: '',
        followed: false,
        vertical: false
      });
    }
    result.hasMore = result.cards.length >= pageSize &&
      (result.total === 0 || result.page * pageSize < result.total);
  }

  /**
   * UP 主主页「合集 / 系列」页签（V2.2.5）：`/x/polymer/web-space/seasons_series_list`。
   *
   * 一个接口同时返回合集（seasons_list）与系列（series_list），两边都只有
   * meta（id / 标题 / 封面 / 视频数）；meta 里的 total 才是条目数，外层的 page 是分页信息。
   */
  static async seasonsSeries(mid: number, page: number,
    pageSize: number = 10): Promise<SpaceSeasonSeriesPage> {
    const result: SpaceSeasonSeriesPage = new SpaceSeasonSeriesPage();
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['page_num'] = `${page}`;
    params['page_size'] = `${pageSize}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/polymer/web-space/seasons_series_list', params,
      `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `合集接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const lists: Record<string, Object> = J.obj(data, 'items_lists');
    const pageInfo: Record<string, Object> = J.obj(lists, 'page');
    result.total = J.num(pageInfo, 'total');
    const seasons: Array<Object> = J.arr(lists, 'seasons_list');
    for (let i = 0; i < seasons.length; i++) {
      const meta: Record<string, Object> = J.obj(seasons[i] as Record<string, Object>, 'meta');
      const item: SpaceSeasonSeries = new SpaceSeasonSeries();
      item.kind = 'season';
      item.id = J.num(meta, 'season_id');
      item.title = J.str(meta, 'name').length > 0 ? J.str(meta, 'name') : J.str(meta, 'title');
      item.cover = J.str(meta, 'cover').replace(/^http:/, 'https:');
      item.total = J.num(meta, 'total');
      if (item.id > 0 && item.title.length > 0) {
        result.items.push(item);
      }
    }
    const series: Array<Object> = J.arr(lists, 'series_list');
    for (let i = 0; i < series.length; i++) {
      const meta: Record<string, Object> = J.obj(series[i] as Record<string, Object>, 'meta');
      const item: SpaceSeasonSeries = new SpaceSeasonSeries();
      item.kind = 'series';
      item.id = J.num(meta, 'series_id');
      item.title = J.str(meta, 'name').length > 0 ? J.str(meta, 'name') : J.str(meta, 'title');
      item.cover = J.str(meta, 'cover').replace(/^http:/, 'https:');
      item.total = J.num(meta, 'total');
      if (item.id > 0 && item.title.length > 0) {
        result.items.push(item);
      }
    }
    result.hasMore = result.items.length >= pageSize &&
      (result.total === 0 || page * pageSize < result.total);
    console.info(`${TAG} seasonsSeries mid=${mid} page=${page} got=${result.items.length} total=${result.total}`);
    return result;
  }

  /** 合集内的视频列表：`/x/polymer/web-space/seasons_archives_list` */
  static async seasonArchives(mid: number, seasonId: number, page: number,
    pageSize: number = 30, ascending: boolean = false): Promise<SpaceArchivePage> {
    const result: SpaceArchivePage = new SpaceArchivePage();
    result.page = page;
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['season_id'] = `${seasonId}`;
    params['sort_reverse'] = ascending ? 'true' : 'false';
    params['page_size'] = `${pageSize}`;
    params['page_num'] = `${page}`;
    params['web_location'] = '333.1387';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/polymer/web-space/seasons_archives_list', params,
      `https://space.bilibili.com/${mid}/lists/${seasonId}?type=season`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `合集视频接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const pageInfo: Record<string, Object> = J.obj(data, 'page');
    result.total = J.num(pageInfo, 'total');
    SpaceService.parseSimpleArchives(result, J.arr(data, 'archives'), mid);
    result.hasMore = result.cards.length >= pageSize &&
      (result.total === 0 || page * pageSize < result.total);
    return result;
  }

  /** 系列内的视频列表：`/x/series/archives`（旧接口，现行仍可用） */
  static async seriesArchives(mid: number, seriesId: number, page: number,
    pageSize: number = 30, sort: string = 'desc'): Promise<SpaceArchivePage> {
    const result: SpaceArchivePage = new SpaceArchivePage();
    result.page = page;
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['series_id'] = `${seriesId}`;
    params['sort'] = sort;
    params['ps'] = `${pageSize}`;
    params['pn'] = `${page}`;
    params['web_location'] = '333.1387';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/series/archives', params,
      `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `系列视频接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const pageInfo: Record<string, Object> = J.obj(data, 'page');
    result.total = J.num(pageInfo, 'total');
    SpaceService.parseSimpleArchives(result, J.arr(data, 'archives'), mid);
    result.hasMore = result.cards.length >= pageSize &&
      (result.total === 0 || page * pageSize < result.total);
    return result;
  }

  /** 合集 / 系列共用：archives 里每条只有 aid / bvid / title / pic / duration / pubdate / stat */
  private static parseSimpleArchives(result: SpaceArchivePage, list: Array<Object>, mid: number): void {
    for (let i = 0; i < list.length; i++) {
      const item: Record<string, Object> = list[i] as Record<string, Object>;
      const title: string = J.str(item, 'title');
      if (title.length === 0) {
        continue;
      }
      const stat: Record<string, Object> = J.obj(item, 'stat');
      result.cards.push({
        aid: J.num(item, 'aid'),
        bvid: J.str(item, 'bvid'),
        cid: 0,
        title: title,
        cover: J.str(item, 'pic').replace(/^http:/, 'https:'),
        author: '',
        authorFace: '',
        authorMid: mid,
        duration: J.num(item, 'duration'),
        pubTs: J.num(item, 'pubdate'),
        viewText: `${shortCount(J.num(stat, 'view'))}播放`,
        danmuText: `${shortCount(J.num(stat, 'danmaku'))}弹幕`,
        likeText: '',
        replyText: '',
        cornerText: '',
        followed: false,
        vertical: false
      });
    }
  }

  /** UP 主专栏文章：`/x/space/article`（data 里是 articles / count） */
  static async articles(mid: number, page: number, pageSize: number = 20): Promise<SpaceArticlePage> {
    const result: SpaceArticlePage = new SpaceArticlePage();
    const params: Record<string, string> = {};
    params['mid'] = `${mid}`;
    params['pn'] = `${page}`;
    params['ps'] = `${pageSize}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/space/article', params, `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `专栏接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    result.total = J.num(data, 'count');
    const list: Array<Object> = J.arr(data, 'articles');
    for (let i = 0; i < list.length; i++) {
      const raw: Record<string, Object> = list[i] as Record<string, Object>;
      const item: SpaceArticle = new SpaceArticle();
      item.id = J.num(raw, 'id');
      item.title = SpaceService.cleanTitle(J.str(raw, 'title'));
      let cover: string = J.str(raw, 'banner_url');
      if (cover.length === 0) {
        const images: Array<Object> = J.arr(raw, 'origin_image_urls');
        if (images.length > 0) {
          cover = images[0] as string;
        }
      }
      item.cover = cover.replace(/^http:/, 'https:');
      item.pubTs = J.num(raw, 'publish_time');
      const stat: Record<string, Object> = J.obj(raw, 'stats');
      item.viewText = `${shortCount(J.num(stat, 'view'))}阅读`;
      item.replyText = `${shortCount(J.num(stat, 'reply'))}评论`;
      if (item.id > 0) {
        result.items.push(item);
      }
    }
    result.hasMore = result.items.length >= pageSize &&
      (result.total === 0 || page * pageSize < result.total);
    console.info(`${TAG} articles mid=${mid} page=${page} got=${result.items.length} total=${result.total}`);
    return result;
  }

  /** 搜索结果标题：去掉 <em class="keyword"> 并解码常见 HTML 实体 */
  private static cleanTitle(raw: string): string {
    let text: string = raw.replace(/<\/?em[^>]*>/g, '');
    text = text.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
      .replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&nbsp;/g, ' ');
    return text.trim();
  }

  /**
   * 用户追的番剧 / 影视分页（V2.1.2 主页第三个页签）。
   *
   * type=1 追番、type=2 追剧，两者合并成一次展示（官方主页的「番剧」页签也是合并的）。
   * 接口不需要 wbi、也不需要登录；但用户把追番设为隐私时返回 53013，
   * 此时置 restricted 让页面显示「该用户未公开追番」而不是「还没有追番」。
   */
  static async bangumi(mid: number, page: number, pageSize: number): Promise<SpaceBangumiPage> {
    const result: SpaceBangumiPage = new SpaceBangumiPage();
    result.page = page;
    const typeQuery: Record<string, string> = {};
    typeQuery['type'] = '1';
    typeQuery['follow_status'] = '0';
    typeQuery['pn'] = `${page}`;
    typeQuery['ps'] = `${pageSize}`;
    typeQuery['vmid'] = `${mid}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/space/bangumi/follow/list', typeQuery,
      `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code === 53013) {
      result.restricted = true;
      return result;
    }
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `番剧接口返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    result.total = J.num(data, 'total');
    const list: Array<Object> = J.arr(data, 'list');
    for (let i = 0; i < list.length; i++) {
      const item: Record<string, Object> = list[i] as Record<string, Object>;
      const title: string = J.str(item, 'title');
      if (title.length === 0) {
        continue;
      }
      const newEp: Record<string, Object> = J.obj(item, 'new_ep');
      let progress: string = J.str(newEp, 'index_show');
      if (progress.length === 0) {
        const total: number = J.num(item, 'total_count');
        progress = total > 0 ? `全 ${total} 话` : '';
      }
      result.items.push({
        seasonId: J.num(item, 'season_id'),
        title: title,
        cover: J.str(item, 'cover').replace(/^http:/, 'https:'),
        totalCount: J.num(item, 'total_count'),
        finished: J.num(item, 'is_finish') === 1,
        typeName: J.str(item, 'season_type_name'),
        progressText: progress,
        viewCount: J.num(J.obj(item, 'stat'), 'view'),
        badge: J.str(item, 'badge')
      });
    }
    result.hasMore = result.items.length >= pageSize &&
      (result.total === 0 || page * pageSize < result.total);
    console.info(`${TAG} bangumi mid=${mid} page=${page} got=${result.items.length} total=${result.total}`);
    return result;
  }

  /** 关注分组列表（/x/relation/tags，data 直接是数组，无需登录判断由页面负责） */
  static async followTags(): Promise<Array<FollowTag>> {
    const result: Array<FollowTag> = [];
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/tags', {}, 'https://space.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `分组接口返回 ${code}`);
    }
    const list: Array<Object> = J.arr(body, 'data');
    for (let i = 0; i < list.length; i++) {
      const item: Record<string, Object> = list[i] as Record<string, Object>;
      result.push({
        tagid: J.num(item, 'tagid'),
        name: J.str(item, 'name'),
        count: J.num(item, 'count')
      });
    }
    return result;
  }

  /**
   * 关注列表（V2.1.8 关注页）。
   *
   * 两条接口分工（对照 PiliNara MemberHttp.followUpGroup / FollowHttp.followings）：
   * - 「全部」走 `/x/relation/followings?vmid=&pn=&ps=`；
   * - 指定分组走 `/x/relation/tag?mid=&tagid=&pn=&ps=`，**不能**给 followings 带 tagid ——
   *   实测带 tagid 会被忽略，永远返回全部关注（V2.1.8 修过这个坑）。
   * - attribute 2/6/128 都表示已关注。
   */
  static async followings(mid: number, tagid: number, pn: number, ps: number = 20): Promise<RelationPage> {
    if (tagid !== 0) {
      return SpaceService.followingsOfTag(mid, tagid, pn, ps);
    }
    const page: RelationPage = new RelationPage();
    page.page = pn;
    if (mid <= 0) {
      return page;
    }
    const query: Record<string, string> = {};
    query['vmid'] = `${mid}`;
    query['pn'] = `${Math.max(1, pn)}`;
    query['ps'] = `${ps}`;
    query['order'] = 'desc';
    query['order_type'] = 'user';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/followings', query, `https://space.bilibili.com/${mid}/fans/follow`);
    SpaceService.fillRelationPage(page, body, pn, ps);
    console.info(`${TAG} followings mid=${mid} tag=${tagid} page=${pn} got=${page.items.length} total=${page.total}`);
    return page;
  }

  /**
   * 某个关注分组下的人：`/x/relation/tag?mid=&tagid=&pn=&ps=`
   *
   * 与 followings 的差别：data 直接是数组（不是 {list,total}），所以没有 total，
   * hasMore 只能按「这一页是否拿满」判断。
   */
  private static async followingsOfTag(mid: number, tagid: number, pn: number,
    ps: number = 20): Promise<RelationPage> {
    const page: RelationPage = new RelationPage();
    page.page = pn;
    if (mid <= 0) {
      return page;
    }
    const query: Record<string, string> = {};
    query['mid'] = `${mid}`;
    query['tagid'] = `${tagid}`;
    query['pn'] = `${Math.max(1, pn)}`;
    query['ps'] = `${ps}`;
    query['order_type'] = '';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/tag', query, `https://space.bilibili.com/${mid}/fans/follow`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      if (code === -101) {
        throw new Error('账号未登录，请先登录');
      }
      throw new Error(message.length > 0 ? message : `分组加载失败（${code}）`);
    }
    const list: Array<Object> = J.arr(body, 'data');
    page.items = SpaceService.parseRelationRows(list);
    page.hasMore = page.items.length >= ps;
    console.info(`${TAG} followingsOfTag mid=${mid} tag=${tagid} page=${pn} got=${page.items.length}`);
    return page;
  }

  /** 粉丝列表：`/x/relation/followers`，字段与关注列表一致 */
  static async followers(mid: number, pn: number, ps: number = 20): Promise<RelationPage> {
    const page: RelationPage = new RelationPage();
    page.page = pn;
    if (mid <= 0) {
      return page;
    }
    const query: Record<string, string> = {};
    query['vmid'] = `${mid}`;
    query['pn'] = `${Math.max(1, pn)}`;
    query['ps'] = `${ps}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/followers', query, `https://space.bilibili.com/${mid}/fans/fans`);
    SpaceService.fillRelationPage(page, body, pn, ps);
    console.info(`${TAG} followers mid=${mid} page=${pn} got=${page.items.length} total=${page.total}`);
    return page;
  }

  /** 关注 / 粉丝接口的公共解析（两个接口的 data.list 结构一致） */
  private static fillRelationPage(page: RelationPage, body: Record<string, Object>,
    pn: number, ps: number): void {
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      if (code === -101) {
        throw new Error('账号未登录，请先登录');
      }
      if (code === 22007) {
        throw new Error('对方设置了隐私，关注列表不可见');
      }
      throw new Error(message.length > 0 ? message : `列表加载失败（${code}）`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    page.total = J.num(data, 'total');
    const list: Array<Object> = J.arr(data, 'list');
    page.items = SpaceService.parseRelationRows(list);
    page.hasMore = page.items.length >= ps && (page.total === 0 || pn * ps < page.total);
  }

  /**
   * 关注 / 粉丝行解析（两个接口的 list 元素字段一致）。
   *
   * 记住两件事：attribute 2/6/128 才算已关注（1 = 未关注）；fans 字段才是粉丝数。
   */
  private static parseRelationRows(list: Array<Object>): Array<RelationUser> {
    const items: Array<RelationUser> = [];
    for (let i = 0; i < list.length; i++) {
      const raw: Record<string, Object> = list[i] as Record<string, Object>;
      const user: RelationUser = new RelationUser();
      user.mid = J.num(raw, 'mid');
      user.name = J.str(raw, 'uname');
      user.face = J.str(raw, 'face').replace(/^http:/, 'https:');
      user.sign = J.str(raw, 'sign');
      user.follower = J.num(raw, 'fans');
      const attr: number = J.num(raw, 'attribute');
      user.followed = attr === 2 || attr === 6 || attr === 128;
      const verify: Record<string, Object> = J.obj(raw, 'official_verify');
      if (J.num(verify, 'type') >= 0) {
        user.official = J.str(verify, 'desc');
      }
      if (user.mid > 0 && user.name.length > 0) {
        items.push(user);
      }
    }
    return items;
  }

  /** 目标 mid 是不是自己（分组接口不返 attribute，靠这个判断要不要补已关注） */
  static isSelf(mid: number): boolean {
    return mid > 0 && mid === SpaceService.selfMid();
  }

  /** 本地登录态里的 mid（0 = 未登录）；与 LibraryService.mid() 同源，避免互相 import */
  static selfMid(): number {
    const fromCookie: number = BiliCookie.mid();
    if (fromCookie > 0) {
      return fromCookie;
    }
    return AuthService.current().mid;
  }

  /** 新建关注分组：`/x/relation/tag/create`，返回新 tagid */
  static async createTag(name: string): Promise<number> {
    SpaceService.requireLogin();
    const title: string = name.trim();
    if (title.length === 0) {
      throw new Error('分组名称不能为空');
    }
    const form: Record<string, string> = {};
    form['tag'] = title;
    form['csrf'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/relation/tag/create', form, 'https://space.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `新建分组失败（${code}）`);
    }
    const tagid: number = J.num(J.obj(body, 'data'), 'tagid');
    console.info(`${TAG} createTag ${title} -> ${tagid}`);
    return tagid;
  }

  /**
   * 关注 / 取消关注。
   * act=1 关注、act=2 取消（对照 PiliNara relationMod）。
   */
  static async setFollow(mid: number, follow: boolean): Promise<void> {
    SpaceService.requireLogin();
    const query: Record<string, string> = {};
    query['statistics'] = '{"appId":100,"platform":5}';
    query['x-bili-device-req-json'] = '{"platform":"web","device":"pc","spmid":"333.1387"}';
    const form: Record<string, string> = {};
    form['fid'] = `${mid}`;
    form['act'] = follow ? '1' : '2';
    form['re_src'] = '11';
    form['gaia_source'] = 'web_main';
    form['spmid'] = '333.1387';
    form['extend_content'] = `{"entity":"user","entity_id":${mid},"fp":""}`;
    form['csrf'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/relation/modify', form,
      `https://space.bilibili.com/${mid}/dynamic`, query);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `关注操作失败（${code}）`);
    }
  }

  /**
   * 把某个用户放进指定关注分组。
   * tagids=0 表示移回默认分组（对照 PiliNara addUsers 的注释）。
   */
  static async addToTag(mid: number, tagid: number): Promise<void> {
    SpaceService.requireLogin();
    const query: Record<string, string> = {};
    query['x-bili-device-req-json'] = '{"platform":"web","device":"pc","spmid":"333.1387"}';
    const form: Record<string, string> = {};
    form['fids'] = `${mid}`;
    form['tagids'] = `${tagid}`;
    form['csrf'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/relation/tags/addUsers', form,
      `https://space.bilibili.com/${mid}/dynamic`, query);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `分组操作失败（${code}）`);
    }
  }

  /** 加入小黑屋（拉黑）：act=5 */
  static async blockUser(mid: number): Promise<void> {
    SpaceService.requireLogin();
    const query: Record<string, string> = {};
    query['statistics'] = '{"appId":100,"platform":5}';
    query['x-bili-device-req-json'] = '{"platform":"web","device":"pc","spmid":"333.1387"}';
    const form: Record<string, string> = {};
    form['fid'] = `${mid}`;
    form['act'] = '5';
    form['re_src'] = '11';
    form['gaia_source'] = 'web_main';
    form['spmid'] = '333.1387';
    form['extend_content'] = `{"entity":"user","entity_id":${mid},"fp":""}`;
    form['csrf'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/relation/modify', form,
      `https://space.bilibili.com/${mid}/dynamic`, query);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `拉黑失败（${code}）`);
    }
  }

  private static requireLogin(): void {
    if (!BiliCookie.isLogin() || BiliCookie.csrf().length === 0) {
      throw new Error('请先登录后再操作');
    }
  }

  /** "19:33" / "1:02:03" → 秒；解析失败返回 0 */
  private static parseLength(text: string): number {
    if (text.length === 0) {
      return 0;
    }
    const parts: Array<string> = text.split(':');
    let seconds: number = 0;
    for (let i = 0; i < parts.length; i++) {
      const value: number = Number(parts[i]);
      if (!Number.isFinite(value)) {
        return 0;
      }
      seconds = seconds * 60 + value;
    }
    return seconds;
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, ms);
    });
  }
}