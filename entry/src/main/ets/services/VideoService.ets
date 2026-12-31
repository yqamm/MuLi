import { BiliHttp, J } from './BiliHttp';
import { WbiSign } from './WbiSign';
import { SubtitleParser, SubtitleItem, SubtitleTrack } from './SubtitleService';
import { AuthorStat, SeasonEpisode, VideoDetail, VideoSeason } from '../model/BiliModels';
import { shortCount, pubTimeText } from '../common/Format';

const TAG = 'MuLiVideo';

/**
 * 视频详情与播放地址。
 *
 * 播放地址说明（实测）：
 * - 走 web 端 `platform=html5&high_quality=1` 分支，返回的是 **单文件 mp4（含音轨）**，
 *   可以直接交给 AVPlayer；若用默认 web 分支则返回分离的 video/audio 两条 DASH 流，需要做混流，不适合首版。
 * - 编码实际为 H.264，qn 请求 80 时服务端通常回落 64（720P），以返回的 data.quality 为准。
 */
/** 一档可播放的源（V2.1.5） */
export class PlaySource {
  /** 视频流地址：DASH 视频轨（无音轨）或单文件 mp4（含音轨） */
  url: string = '';
  /** 音轨地址：只有走 DASH 时才有值，此时播放器要同时挂两路 */
  audioUrl: string = '';
  /** 服务端真正给出的清晰度 id（16=360P / 32=480P / 64=720P / 80=1080P） */
  quality: number = 0;
  /** 选中的视频轨编码（7=AVC / 12=HEVC / 13=AV1），单文件 mp4 时为 0 */
  codecId: number = 0;

  qualityText(): string {
    if (this.quality >= 120) {
      return '4K';
    }
    if (this.quality >= 116) {
      return '1080P60';
    }
    if (this.quality >= 112) {
      return '1080P+';
    }
    if (this.quality >= 80) {
      return '1080P';
    }
    if (this.quality >= 74) {
      return '720P60';
    }
    if (this.quality >= 64) {
      return '720P';
    }
    if (this.quality >= 32) {
      return '480P';
    }
    return '360P';
  }
}

export class VideoService {
  /** 字幕轨列表缓存：按 bvid#cid 去重 60s，避免反复进播放页重复请求 player/v2 */
  private static readonly SUBTITLE_CACHE_MS: number = 60000;
  private static subtitleCache: Map<string, Array<SubtitleTrack>> = new Map<string, Array<SubtitleTrack>>();
  private static subtitleCacheAt: Map<string, number> = new Map<string, number>();

  /** 视频详情（标题 / 播放量 / 简介 / UP 主） */
  static async detail(bvid: string, aid: number): Promise<VideoDetail> {
    const query: Record<string, string> = {};
    if (bvid.length > 0) {
      query['bvid'] = bvid;
    } else {
      query['aid'] = `${aid}`;
    }
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/web-interface/view', query);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `视频详情返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const owner: Record<string, Object> = J.obj(data, 'owner');
    const stat: Record<string, Object> = J.obj(data, 'stat');
    const item: VideoDetail = new VideoDetail();
    item.aid = J.num(data, 'aid');
    item.bvid = J.str(data, 'bvid');
    item.cid = J.num(data, 'cid');
    item.title = J.str(data, 'title');
    item.cover = J.str(data, 'pic').replace(/^http:/, 'https:');
    item.desc = J.str(data, 'desc');
    item.pubTs = J.num(data, 'pubdate');
    item.duration = J.num(data, 'duration');
    item.viewText = `${shortCount(J.num(stat, 'view'))}播放`;
    item.danmuText = shortCount(J.num(stat, 'danmaku'));
    item.likeText = shortCount(J.num(stat, 'like'));
    item.likeCount = J.num(stat, 'like');
    item.coinText = shortCount(J.num(stat, 'coin'));
    item.favText = shortCount(J.num(stat, 'favorite'));
    item.shareText = shortCount(J.num(stat, 'share'));
    item.replyText = shortCount(J.num(stat, 'reply'));
    item.authorName = J.str(owner, 'name');
    item.authorFace = J.str(owner, 'face').replace(/^http:/, 'https:');
    item.authorMid = J.num(owner, 'mid');
    item.tname = J.str(data, 'tname');
    // 多 P 视频：cid 可能是 cid 列表，取第一 P
    const pages: Array<Object> = J.arr(data, 'pages');
    if (item.cid === 0 && pages.length > 0) {
      item.cid = J.num(pages[0] as Record<string, Object>, 'cid');
    }
    item.season = VideoService.parseSeason(data);
    return item;
  }

  /**
   * 解析合集（V2.1.6）。
   *
   * view 接口只在稿件属于某个合集 / 系列时才给 `ugc_season`：里面可能分多节
   * （`sections`），这里把各节的 episodes 按顺序摊平成一列，播放页只按「第几集」展示。
   * 任何一环缺字段都返回 null —— 合集是锦上添花，缺了不该影响正常播放。
   */
  private static parseSeason(data: Record<string, Object>): VideoSeason | null {
    const ugc: Record<string, Object> = J.obj(data, 'ugc_season');
    if (Object.keys(ugc).length === 0) {
      return null;
    }
    const season: VideoSeason = new VideoSeason();
    season.id = J.num(ugc, 'id');
    season.title = J.str(ugc, 'title');
    const sections: Array<Object> = J.arr(ugc, 'sections');
    for (let i = 0; i < sections.length; i++) {
      const episodes: Array<Object> = J.arr(sections[i] as Record<string, Object>, 'episodes');
      for (let k = 0; k < episodes.length; k++) {
        const raw: Record<string, Object> = episodes[k] as Record<string, Object>;
        const arc: Record<string, Object> = J.obj(raw, 'arc');
        const ep: SeasonEpisode = new SeasonEpisode();
        ep.bvid = J.str(raw, 'bvid');
        ep.aid = J.num(raw, 'aid');
        ep.cid = J.num(raw, 'cid');
        // 合集里给的是短标题，arc.title 是完整标题：优先短标题，短标题空时才退完整标题
        const short: string = J.str(raw, 'title');
        ep.title = short.length > 0 ? short : J.str(arc, 'title');
        ep.cover = J.str(arc, 'pic').replace(/^http:/, 'https:');
        ep.duration = J.num(arc, 'duration');
        const stat: Record<string, Object> = J.obj(arc, 'stat');
        ep.viewText = shortCount(J.num(stat, 'view'));
        if (ep.bvid.length > 0) {
          season.episodes.push(ep);
        }
      }
    }
    if (season.episodes.length === 0) {
      return null;
    }
    const total: number = J.num(ugc, 'ep_count');
    season.total = total > 0 ? total : season.episodes.length;
    return season;
  }

  /**
   * 稿件标签（V2.1.6）：横屏简介区要显示 tag。
   *
   * view 接口已经不返回标签，得单独打 `/x/tag/archive/tags`。拉不到就返回空数组，
   * 播放页据此不渲染标签行 —— 标签是装饰，失败不该弹任何错误。
   */
  static async tags(bvid: string): Promise<Array<string>> {
    const result: Array<string> = [];
    if (bvid.length === 0) {
      return result;
    }
    try {
      const query: Record<string, string> = {};
      query['bvid'] = bvid;
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/tag/archive/tags', query, 'https://www.bilibili.com/');
      if (J.num(body, 'code') !== 0) {
        return result;
      }
      const list: Array<Object> = J.arr(body, 'data');
      for (let i = 0; i < list.length; i++) {
        const name: string = J.str(list[i] as Record<string, Object>, 'tag_name');
        if (name.length > 0 && result.indexOf(name) < 0) {
          result.push(name);
        }
      }
    } catch (err) {
      console.warn(`${TAG} tags failed: ${String(err)}`);
    }
    return result;
  }

  /**
   * 取一档播放源（V2.1.5：画质修复）。
   *
   * 「设置了 1080P 还是像 480P」的根因不在设置，而在取流方式：
   * 旧实现只要 durl（单文件 mp4），走的是 html5 分支，服务端对未开大会员的账号
   * 基本只回 360P / 480P 的单文件，qn 传 80 也会被压回去。真正的高清在 **DASH** 里
   * （视频轨 + 音轨分开给），所以要：
   * 1) 先按 fnval=4048 要 DASH，按用户选的档位挑视频轨（AVC 优先，避开 AV1）与最高码率音轨；
   * 2) DASH 拿不到（老稿件 / 该稿件只有 mp4）再回落到原来的单文件三档，至少能播。
   */
  static async playSource(bvid: string, cid: number, aid: number, qn: number = 0,
    tryLook: boolean = false, preferCodec: number = 0): Promise<PlaySource> {
    if (cid <= 0) {
      throw new Error('缺少分 P 信息，无法获取播放地址');
    }
    const dash: PlaySource | null = await VideoService.dashSource(bvid, cid, aid, qn, tryLook, preferCodec);
    if (dash !== null) {
      return dash;
    }
    const source: PlaySource = new PlaySource();
    source.url = await VideoService.playUrl(bvid, cid, aid, qn, tryLook);
    return source;
  }

  /** DASH 取流：拿不到（无 dash / 接口拒绝）返回 null，交给单文件分支兜底 */
  private static async dashSource(bvid: string, cid: number, aid: number,
    qn: number, tryLook: boolean = false, preferCodec: number = 0): Promise<PlaySource | null> {
    const query: Record<string, string> = {};
    if (bvid.length > 0) {
      query['bvid'] = bvid;
    } else {
      query['avid'] = `${aid}`;
    }
    query['cid'] = `${cid}`;
    query['qn'] = `${qn > 0 ? qn : 80}`;
    if (tryLook) {
      query['try_look'] = '1';
    }
    // 4048 = DASH + 4K + HDR + 杜比音频等全量能力位；fourk=1 才允许 4K / 1080P+
    query['fnval'] = '4048';
    query['fnver'] = '0';
    query['fourk'] = '1';
    query['platform'] = 'pc';
    query['otype'] = 'json';
    let body: Record<string, Object>;
    try {
      body = await BiliHttp.getJson(BiliHttp.API_HOST, '/x/player/playurl', query, 'https://www.bilibili.com/');
    } catch (err) {
      console.warn(`${TAG} dash request failed: ${String(err)}`);
      return null;
    }
    if (J.num(body, 'code') !== 0) {
      console.warn(`${TAG} dash rejected: ${J.num(body, 'code')} ${J.str(body, 'message')}`);
      return null;
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const dash: Record<string, Object> = J.obj(data, 'dash');
    if (Object.keys(dash).length === 0) {
      return null;
    }
    const video: Record<string, Object> | null =
      VideoService.pickVideoTrack(J.arr(dash, 'video'), qn, preferCodec);
    if (video === null) {
      return null;
    }
    const videoUrl: string = VideoService.trackUrl(video);
    if (videoUrl.length === 0) {
      return null;
    }
    const audio: Record<string, Object> | null = VideoService.pickAudioTrack(J.arr(dash, 'audio'));
    const source: PlaySource = new PlaySource();
    source.url = videoUrl;
    source.audioUrl = audio === null ? '' : VideoService.trackUrl(audio);
    source.quality = J.num(video, 'id');
    source.codecId = J.num(video, 'codecid');
    console.info(`${TAG} dash ok q=${source.quality} codec=${source.codecId} audio=${source.audioUrl.length > 0}`);
    return source;
  }

  /**
   * 从 dash.video 里挑一轨。
   *
   * 规则：先按用户选的档位卡上限（选 1080P 就不给 4K，省带宽也省解码），
   * 同档内 AVC(7) > HEVC(12) > 其它，AV1(13) 直接跳过 ——
   * 很多机型对 AV1 只有软解，1080P 会直接卡成幻灯片，比清晰度更影响观感。
   */
  private static pickVideoTrack(tracks: Array<Object>, qn: number,
    preferCodec: number = 0): Record<string, Object> | null {
    const ceiling: number = qn > 0 ? qn : 80;
    let best: Record<string, Object> | null = null;
    let bestScore: number = -1;
    for (let i = 0; i < tracks.length; i++) {
      const track: Record<string, Object> = tracks[i] as Record<string, Object>;
      const id: number = J.num(track, 'id');
      const codec: number = J.num(track, 'codecid');
      if (id <= 0 || codec === 13 || id > ceiling) {
        continue;
      }
      let bonus: number = 0;
      if (preferCodec === 1) {
        // 音频设置-首选编码：AVC 优先
        bonus = codec === 7 ? 6 : 1;
      } else if (preferCodec === 2) {
        // 音频设置-首选编码：HEVC 优先
        bonus = codec === 12 ? 6 : 1;
      } else if (codec === 7) {
        bonus = 3;
      } else if (codec === 12) {
        bonus = 2;
      } else {
        bonus = 1;
      }
      const score: number = id * 10 + bonus;
      if (score > bestScore) {
        bestScore = score;
        best = track;
      }
    }
    return best;
  }

  /** 音轨挑码率最高的一条（30280 = 192k，30232 = 132k，30216 = 64k） */
  private static pickAudioTrack(tracks: Array<Object>): Record<string, Object> | null {
    let best: Record<string, Object> | null = null;
    let bestBandwidth: number = -1;
    for (let i = 0; i < tracks.length; i++) {
      const track: Record<string, Object> = tracks[i] as Record<string, Object>;
      const bandwidth: number = J.num(track, 'bandwidth');
      if (bandwidth > bestBandwidth) {
        bestBandwidth = bandwidth;
        best = track;
      }
    }
    return best;
  }

  /** dash 轨道地址：新接口是 baseUrl，老接口是 base_url；都空时退到 backupUrl 第一条 */
  private static trackUrl(track: Record<string, Object>): string {
    let url: string = J.str(track, 'baseUrl');
    if (url.length === 0) {
      url = J.str(track, 'base_url');
    }
    if (url.length === 0) {
      const backups: Array<Object> = J.arr(track, 'backupUrl');
      if (backups.length === 0) {
        return '';
      }
      url = `${backups[0]}`;
    }
    return url.replace(/^http:/, 'https:');
  }

  /**
   * 取可直接交给 AVPlayer 的单文件播放地址。
   *
   * 只用一套参数会偶发「该视频暂无可用播放地址」——不同稿件可用的分支不一样：
   * 1) html5 + fnval=16：首选，返回单文件 mp4（含音轨），画质通常 720P；
   * 2) html5 且不带 fnval：部分稿件在 1) 里只给 DASH，这一档会回落成 mp4；
   * 3) pc + fnval=0：旧版 durl 分支，只在低清晰度下可用，作为最后兜底。
   * 三档都拿不到时，把服务端最后一次的提示原样抛出去，不再统一显示「暂无地址」。
   */
  static async playUrl(bvid: string, cid: number, aid: number, qn: number = 0,
    tryLook: boolean = false): Promise<string> {
    if (cid <= 0) {
      throw new Error('缺少分 P 信息，无法获取播放地址');
    }
    const base: Record<string, string> = {};
    if (bvid.length > 0) {
      base['bvid'] = bvid;
    } else {
      base['avid'] = `${aid}`;
    }
    base['cid'] = `${cid}`;
    if (tryLook) {
      base['try_look'] = '1';
    }
    const attempts: Array<Record<string, string>> = [
      {
        'qn': qn > 0 ? `${qn}` : '80',
        'fnval': '16',
        'fourk': '1',
        'platform': 'html5',
        'high_quality': '1'
      },
      {
        'qn': '64',
        'platform': 'html5',
        'high_quality': '1'
      },
      {
        'qn': '32',
        'fnval': '0',
        'platform': 'pc'
      }
    ];
    let lastMessage: string = '';
    let dashOnly: boolean = false;
    for (let i = 0; i < attempts.length; i++) {
      const query: Record<string, string> = {};
      const baseKeys: Array<string> = Object.keys(base);
      for (let k = 0; k < baseKeys.length; k++) {
        query[baseKeys[k]] = base[baseKeys[k]];
      }
      const attemptKeys: Array<string> = Object.keys(attempts[i]);
      for (let k = 0; k < attemptKeys.length; k++) {
        query[attemptKeys[k]] = attempts[i][attemptKeys[k]];
      }
      let body: Record<string, Object>;
      try {
        body = await BiliHttp.getJson(BiliHttp.API_HOST, '/x/player/playurl', query, 'https://www.bilibili.com/');
      } catch (err) {
        lastMessage = err instanceof Error ? err.message : '播放地址请求失败';
        continue;
      }
      const code: number = J.num(body, 'code');
      if (code !== 0) {
        lastMessage = VideoService.playErrorMessage(code, J.str(body, 'message'));
        if (code === -10403 || code === -404) {
          break;
        }
        continue;
      }
      const data: Record<string, Object> = J.obj(body, 'data');
      const durl: Array<Object> = J.arr(data, 'durl');
      if (durl.length > 0) {
        const url: string = J.str(durl[0] as Record<string, Object>, 'url').replace(/^http:/, 'https:');
        if (url.length > 0) {
          console.info(`${TAG} playUrl ok branch=${i} quality=${J.num(data, 'quality')} host=${VideoService.hostOf(url)}`);
          return url;
        }
      }
      const dash: Record<string, Object> = J.obj(data, 'dash');
      if (Object.keys(dash).length > 0) {
        dashOnly = true;
      }
    }
    if (lastMessage.length > 0) {
      throw new Error(lastMessage);
    }
    if (dashOnly) {
      throw new Error('该视频仅提供 DASH 流，暂不可播放');
    }
    throw new Error('该视频暂无可用播放地址');
  }

  /** 把服务端的返回码翻译成用户能看懂的一句话 */
  private static playErrorMessage(code: number, message: string): string {
    if (code === -404) {
      return '视频不存在或已失效';
    }
    if (code === -10403) {
      return '该视频为充电专属 / 大会员专享，暂不可播放';
    }
    if (code === -352) {
      return '请求被服务端风控拦截，请稍后再试';
    }
    if (code === -400) {
      return '播放参数无效，请重试';
    }
    return message.length > 0 ? message : `播放地址返回 ${code}`;
  }

  /** 发布时间文案，供播放页副标题使用 */
  static publishedText(ts: number): string {
    return pubTimeText(ts);
  }

  /**
   * UP 主粉丝数 / 投稿数（参考图作者行副标题）。
   * 两个接口互相独立，任一失败只留空该字段，绝不影响详情与播放。
   */
  static async authorStat(mid: number): Promise<AuthorStat> {
    const stat: AuthorStat = new AuthorStat();
    if (mid <= 0) {
      return stat;
    }
    const followerJob: Promise<void> = VideoService.fetchFollower(mid).then((text: string): void => {
      stat.followerText = text;
    }).catch((): void => {
      // 风控或网络失败：保持空字符串，作者行只显示已有字段
    });
    const archiveJob: Promise<void> = VideoService.fetchArchive(mid).then((text: string): void => {
      stat.archiveText = text;
    }).catch((): void => {
    });
    await Promise.all([followerJob, archiveJob]);
    return stat;
  }

  private static async fetchFollower(mid: number): Promise<string> {
    const query: Record<string, string> = {};
    query['vmid'] = `${mid}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/stat', query, 'https://space.bilibili.com/');
    if (J.num(body, 'code') !== 0) {
      return '';
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const follower: number = J.num(data, 'follower');
    return follower > 0 ? shortCount(follower) : '';
  }

  private static async fetchArchive(mid: number): Promise<string> {
    const query: Record<string, string> = {};
    query['mid'] = `${mid}`;
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/space/navnum', query, 'https://space.bilibili.com/');
    if (J.num(body, 'code') !== 0) {
      return '';
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const video: number = J.num(data, 'video');
    return video > 0 ? shortCount(video) : '';
  }

  /**
   * 字幕轨列表（P0-3 的一半，对照 Pilink SubtitleSource）。
   *
   * 走 wbi 签名的 /x/player/v2：未登录通常返回空数组，字幕属于锦上添花，
   * 任何失败都返回空数组，不向播放链路抛错。
   */
  static async subtitles(bvid: string, cid: number, aid: number): Promise<Array<SubtitleTrack>> {
    const tracks: Array<SubtitleTrack> = [];
    if (cid <= 0) {
      return tracks;
    }
    const cacheKey: string = `${bvid}#${cid}`;
    const cachedAt: number | undefined = VideoService.subtitleCacheAt.get(cacheKey);
    if (cachedAt !== undefined && Date.now() - cachedAt < VideoService.SUBTITLE_CACHE_MS) {
      const cached: Array<SubtitleTrack> | undefined = VideoService.subtitleCache.get(cacheKey);
      if (cached !== undefined) {
        return cached;
      }
    }
    try {
      const params: Record<string, string> = {};
      if (bvid.length > 0) {
        params['bvid'] = bvid;
      } else {
        params['aid'] = `${aid}`;
      }
      params['cid'] = `${cid}`;
      const query: Record<string, string> = await WbiSign.signQuery(params);
      const body: Record<string, Object> = await BiliHttp.getJson(BiliHttp.API_HOST,
        '/x/player/v2', query, 'https://www.bilibili.com/');
      const data: Record<string, Object> = J.obj(body, 'data');
      const subtitle: Record<string, Object> = J.obj(data, 'subtitle');
      const list: Array<Object> = J.arr(subtitle, 'subtitles');
      for (let i = 0; i < list.length; i++) {
        const raw: Record<string, Object> = list[i] as Record<string, Object>;
        const lan: string = J.str(raw, 'lan');
        const url: string = SubtitleParser.normalizeUrl(J.str(raw, 'subtitle_url'));
        if (lan.length === 0 || url.length === 0) {
          continue;
        }
        tracks.push({
          lan: lan,
          lanDoc: J.str(raw, 'lan_doc'),
          url: url,
          ai: SubtitleParser.isAiLan(lan)
        });
      }
    } catch (err) {
      console.warn(`${TAG} subtitles failed: ${String(err)}`);
    }
    VideoService.subtitleCache.set(cacheKey, tracks);
    VideoService.subtitleCacheAt.set(cacheKey, Date.now());
    return tracks;
  }

  /**
   * 取一条字幕轨的字幕条目；失败返回空数组。
   */
  static async subtitleItems(track: SubtitleTrack): Promise<Array<SubtitleItem>> {
    const text: string = await BiliHttp.getUrlText(track.url);
    return SubtitleParser.parse(text);
  }

  private static hostOf(url: string): string {
    const start: number = url.indexOf('://');
    if (start < 0) {
      return '';
    }
    const rest: string = url.substring(start + 3);
    const slash: number = rest.indexOf('/');
    return slash > 0 ? rest.substring(0, slash) : rest;
  }
}
