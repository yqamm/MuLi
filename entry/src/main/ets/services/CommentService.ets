import { BiliCookie, BiliHttp, J } from './BiliHttp';
import { pubTimeText } from '../common/Format';

const TAG = 'MuLiComment';

/** 评论正文里的表情：b 站正文用 `[doge]` 这样的文字标记，emote 给它对应的图片地址 */
export class CommentEmote {
  /** 正文里的原始标记，例如 `[doge]`（文字表情包则为要插入的文字） */
  text: string = '';
  /** 表情图片地址（https）；文字表情包为空 */
  url: string = '';
  /** 是否是文字表情（`type == 4` 的包或没有图片地址的条目）：面板里显示文字而非图片 */
  isText: boolean = false;
}

/** 表情包（/x/emote/user/panel/web 的 packages 单项）：每个包对应面板底部一个 Tab */
export class CommentEmotePackage {
  /** 包 Tab 上显示的图标（可能为空，此时用包名首字兜底） */
  iconUrl: string = '';
  /** 包名（接口 text 字段，可能为空） */
  name: string = '';
  /** 1 = 普通图片表情包，4 = 文字表情包（参考 PiliNara Package.type） */
  kind: number = 0;
  /** 包内表情（保持接口顺序） */
  emotes: Array<CommentEmote> = [];
}

/** 评论正文里附带的图片（V2.1.7：只展示别人评论里的图，自己不接图片发送） */
export class CommentPicture {
  /** 图片地址（https） */
  url: string = '';
  /** 原图宽高：渲染时按比例占位，避免加载完成后列表跳动 */
  width: number = 0;
  height: number = 0;
}

/** 一条视频评论（扁平化：接口原始结构层次太深，组件层只看这些字段） */
export class VideoComment {
  rpid: string = '';
  mid: number = 0;
  name: string = '';
  face: string = '';
  level: number = 0;
  message: string = '';
  like: number = 0;
  ctime: number = 0;
  /** 楼中楼回复数 */
  rcount: number = 0;
  /** 是否是 UP 主本人的评论 */
  fromUp: boolean = false;
  /** 已点赞（接口 action == 1，需登录 cookie） */
  liked: boolean = false;
  /** 父评论 rpid：楼中楼层才有（顶层评论为空） */
  parentRpid: string = '';
  /** 「回复 @某人」里的昵称：由父 rpid 在本楼层内解析得到，解析不到就留空 */
  replyToName: string = '';
  /** reply/main 自带的楼中楼预览（最多 2~3 条），用于展开时先展示，省一次请求 */
  preview: Array<VideoComment> = [];
  /** 正文里出现的表情（`[doge]` → 图片地址），渲染时内联成图片 */
  emotes: Array<CommentEmote> = [];
  /** 评论附图（content.pictures），最多 9 张 */
  pictures: Array<CommentPicture> = [];
  /** 是否是 UP 主置顶的那条评论（置顶不随排序变化，始终排在最前） */
  isUpTop: boolean = false;

  /** 展示用：发布时间文案 */
  timeText(): string {
    return pubTimeText(this.ctime);
  }
}

/** 一页评论 */
export class CommentFeed {
  items: Array<VideoComment> = [];
  /**
   * 置顶评论（UP 主置顶）。
   *
   * 接口在 data.top_replies / data.upper.top / data.top 三处之一下发，
   * 这里统一解析成同一份数组，页面把它固定排在列表最前，不随「热度 / 时间」排序改变。
   */
  pinned: Array<VideoComment> = [];
  /** 评论总数（接口的 all_count） */
  total: number = 0;
  /** 下一页游标：请求时原样传回 next 参数 */
  cursor: string = '';
  isEnd: boolean = true;
}

/** 一页楼中楼回复 */
export class SubReplyFeed {
  items: Array<VideoComment> = [];
  total: number = 0;
  page: number = 1;
  hasMore: boolean = false;
}

/**
 * 视频评论服务。
 *
 * 顶层评论：`/x/v2/reply/main`（网页端当前在用，20 条 + 游标分页）
 * - 旧版 `/x/v2/reply` 现在只回 3 条（服务端对网页端做了收敛），不要再用；
 * - mode = 2 按时间，mode = 3 按热度；分页把上次响应里的 cursor.next 作为下一次的 next。
 *
 * 楼中楼：`/x/v2/reply/reply?root=<顶层 rpid>&pn=<页码>&ps=10`
 * - 这里用的是**页码**分页，不是游标；总数看 page.count；
 * - 子回复的 `parent` 是父评论 rpid（数字），需要在本楼层内映射成昵称才能显示「回复 @某人」。
 */
export class CommentService {
  static readonly MODE_TIME: number = 2;
  static readonly MODE_HOT: number = 3;
  private static readonly PAGE_SIZE: string = '20';
  private static readonly SUB_PAGE_SIZE: string = '10';
  /**
   * 表情登记表：`[doge]` → 图片地址。
   *
   * 来源有两条：① 评论正文的 content.emote（哪个表情被用过就登记哪个，未登录也能拿到图）；
   * ② 输入面板接口 /x/emote/user/panel/web（登录后返回完整表情包）。
   * 两者合并后供输入面板渲染，接口拿不到时至少能显示评论里见过的那些。
   */
  private static emoteCache: Map<string, string> = new Map<string, string>();

  static async list(aid: number, mode: number, cursor: string): Promise<CommentFeed> {
    const feed: CommentFeed = new CommentFeed();
    if (aid <= 0) {
      return feed;
    }
    const query: Record<string, string> = {};
    query['type'] = '1';
    query['oid'] = `${aid}`;
    query['mode'] = `${mode}`;
    query['next'] = cursor.length > 0 ? cursor : '0';
    query['ps'] = CommentService.PAGE_SIZE;
    query['plat'] = '1';
    query['web_location'] = '1315875';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/v2/reply/main', query, 'https://www.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `评论加载失败（${code}）`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const cursorObj: Record<string, Object> = J.obj(data, 'cursor');
    feed.total = J.num(cursorObj, 'all_count');
    feed.cursor = J.str(cursorObj, 'next');
    feed.isEnd = J.bool(cursorObj, 'is_end');
    const replies: Array<Object> = J.arr(data, 'replies');
    const items: Array<VideoComment> = [];
    for (let i = 0; i < replies.length; i++) {
      const item: VideoComment = CommentService.toComment(replies[i] as Record<string, Object>);
      if (item.rpid.length > 0) {
        items.push(item);
      }
    }
    feed.items = items;
    feed.pinned = CommentService.parsePinned(data);
    console.info(`${TAG} aid=${aid} mode=${mode} got=${items.length} top=${feed.pinned.length} total=${feed.total} end=${feed.isEnd}`);
    return feed;
  }

  /**
   * 解析 UP 主置顶评论。
   *
   * 服务端在不同版本里分别放在 data.top_replies[]（可能多条）、data.upper.top、
   * data.top 三处；这里全部容错读取并按 rpid 去重 —— 拿不到就是空数组，
   * 页面照常按普通列表展示，不会因为字段缺失而报错。
   */
  private static parsePinned(data: Record<string, Object>): Array<VideoComment> {
    const out: Array<VideoComment> = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    const tops: Array<Object> = J.arr(data, 'top_replies');
    for (let i = 0; i < tops.length; i++) {
      CommentService.pushPinned(out, seen, tops[i]);
    }
    const upper: Record<string, Object> = J.obj(data, 'upper');
    if (Object.keys(upper).length > 0) {
      CommentService.pushPinned(out, seen, upper['top']);
    }
    if (data['top'] !== undefined && data['top'] !== null) {
      CommentService.pushPinned(out, seen, data['top']);
    }
    if (out.length > 0) {
      console.info(`${TAG} pinned count=${out.length} first=${out[0].rpid}`);
    }
    return out;
  }

  private static pushPinned(out: Array<VideoComment>, seen: Map<string, boolean>, raw: Object | undefined): void {
    if (raw === undefined || raw === null) {
      return;
    }
    if (typeof raw !== 'object') {
      return;
    }
    const item: VideoComment = CommentService.toComment(raw as Record<string, Object>);
    // 已删除 / 被夹的置顶服务端仍会给壳，正文和昵称都空，直接跳过
    if (item.rpid.length === 0 || item.message.trim().length === 0 || item.name.length === 0) {
      return;
    }
    if (seen.has(item.rpid)) {
      return;
    }
    seen.set(item.rpid, true);
    item.isUpTop = true;
    out.push(item);
  }

  /** 楼中楼：root 是顶层评论的 rpid，page 从 1 开始 */
  static async subList(aid: number, rootRpid: string, page: number): Promise<SubReplyFeed> {
    const feed: SubReplyFeed = new SubReplyFeed();
    feed.page = page;
    if (aid <= 0 || rootRpid.length === 0) {
      return feed;
    }
    const query: Record<string, string> = {};
    query['oid'] = `${aid}`;
    query['type'] = '1';
    query['root'] = rootRpid;
    query['pn'] = `${page}`;
    query['ps'] = CommentService.SUB_PAGE_SIZE;
    query['web_location'] = '333.1365';
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/v2/reply/reply', query, 'https://www.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `回复加载失败（${code}）`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const pageInfo: Record<string, Object> = J.obj(data, 'page');
    feed.total = J.num(pageInfo, 'count');
    const replies: Array<Object> = J.arr(data, 'replies');
    const items: Array<VideoComment> = [];
    for (let i = 0; i < replies.length; i++) {
      const item: VideoComment = CommentService.toComment(replies[i] as Record<string, Object>);
      if (item.rpid.length > 0) {
        items.push(item);
      }
    }
    feed.items = items;
    feed.hasMore = page * Number(CommentService.SUB_PAGE_SIZE) < feed.total && items.length > 0;
    console.info(`${TAG} sub root=${rootRpid} page=${page} got=${items.length} total=${feed.total}`);
    return feed;
  }

  /**
   * 按 rpid 取这条评论所在的「顶楼」（V2.1.4：消息中心点进来要定位到具体评论）。
   *
   * 走 `/x/v2/reply/reply?root=<rpid>`：这是网页端「查看回复」用的同一接口。
   * - rpid 是顶层评论 → data.root 就是它；
   * - rpid 是楼中楼 → data.root 是它所属的顶层评论。
   * 因此无论消息给的是根评论还是子回复，都能拿到可以在评论区定位的那一层。
   * 评论已被删除 / 不可见时返回 null（页面照常进视频，只是不定位）。
   */
  static async focus(aid: number, rpid: string): Promise<VideoComment | null> {
    if (aid <= 0 || rpid.length === 0) {
      return null;
    }
    const query: Record<string, string> = {};
    query['oid'] = `${aid}`;
    query['type'] = '1';
    query['root'] = rpid;
    query['pn'] = '1';
    query['ps'] = CommentService.SUB_PAGE_SIZE;
    query['web_location'] = '333.1365';
    try {
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/v2/reply/reply', query, 'https://www.bilibili.com/');
      if (J.num(body, 'code') !== 0) {
        return null;
      }
      const root: Record<string, Object> = J.obj(J.obj(body, 'data'), 'root');
      if (J.str(root, 'rpid').length === 0) {
        return null;
      }
      const item: VideoComment = CommentService.toComment(root);
      /**
       * 内容和作者都要有才算真的命中（V2.1.6）。
       *
       * 已删除 / 被折叠的评论，服务端仍会回 data.root，但 content.message 与 member 都是空的 ——
       * 之前照样当成「找到了」插进列表头部，用户看到的就是一条空白评论，感觉「定位不准」。
       * 这种直接判失败，让上层继续试备选 rpid，最后如实提示「可能已被删除」。
       */
      if (item.rpid.length === 0 || item.message.trim().length === 0 || item.name.length === 0) {
        console.info(`MuLiComment focus empty rpid=${rpid} msg=${item.message.length} user=${item.name.length}`);
        return null;
      }
      return item;
    } catch (err) {
      console.warn(`${TAG} focus rpid=${rpid} failed: ${String(err)}`);
      return null;
    }
  }

  /**
   * 输入面板的表情包列表：`/x/emote/user/panel/web` 返回当前登录用户的表情包
   * （未登录时为空）。参考 PiliNara 按 packages 分组：每包一个 Tab，
   * 包内表情取自 `emote`（接口实际字段名，旧代码误读 `emotes` 导致整包丢失）；
   * `type == 4` 为文字表情包，没有图片地址，面板里直接显示文字。
   * 评论里见过的表情（content.emote）也会补进「常用」包，保证至少有图可用。
   */
  static async emotePanel(): Promise<Array<CommentEmotePackage>> {
    const out: Array<CommentEmotePackage> = [];
    const allSeen: Set<string> = new Set<string>();
    try {
      const query: Record<string, string> = {};
      query['business'] = 'reply';
      query['web_location'] = '333.1245';
      const body: Record<string, Object> = await BiliHttp.getJson(
        BiliHttp.API_HOST, '/x/emote/user/panel/web', query, 'https://www.bilibili.com/');
      if (J.num(body, 'code') === 0) {
        const data: Record<string, Object> = J.obj(body, 'data');
        const packages: Array<Object> = J.arr(data, 'packages');
        for (let i = 0; i < packages.length; i++) {
          const pkg: Record<string, Object> = packages[i] as Record<string, Object>;
          // 接口字段名为单数 `emote`；少数接口/旧缓存用 `emotes`，两者都兼容
          let rawEmotes: Array<Object> = J.arr(pkg, 'emote');
          if (rawEmotes.length === 0) {
            rawEmotes = J.arr(pkg, 'emotes');
          }
          if (rawEmotes.length === 0) {
            continue;
          }
          const pack: CommentEmotePackage = new CommentEmotePackage();
          pack.name = J.str(pkg, 'text');
          if (pack.name.length === 0) {
            pack.name = J.str(pkg, 'package_name');
          }
          pack.kind = J.num(pkg, 'type');
          pack.iconUrl = CommentService.normalizeEmoteUrl(J.str(pkg, 'url'));
          const textPkg: boolean = pack.kind === 4;
          const localSeen: Set<string> = new Set<string>();
          for (let k = 0; k < rawEmotes.length; k++) {
            const raw: Record<string, Object> = rawEmotes[k] as Record<string, Object>;
            const text: string = J.str(raw, 'text');
            let url: string = J.str(raw, 'url');
            if (url.length === 0) {
              url = J.str(raw, 'gif_url');
            }
            url = CommentService.normalizeEmoteUrl(url);
            if (text.length === 0 && url.length === 0) {
              continue;
            }
            const key: string = text.length > 0 ? text : url;
            if (localSeen.has(key)) {
              continue;
            }
            localSeen.add(key);
            const emote: CommentEmote = new CommentEmote();
            emote.text = text.length > 0 ? text : url;
            emote.url = url;
            emote.isText = textPkg || url.length === 0;
            pack.emotes.push(emote);
            if (url.length > 0 && text.length > 0) {
              CommentService.emoteCache.set(text, url);
              allSeen.add(text);
            }
          }
          if (pack.emotes.length === 0) {
            continue;
          }
          if (pack.iconUrl.length === 0) {
            pack.iconUrl = pack.emotes[0].url;
          }
          if (pack.name.length === 0) {
            pack.name = `表情包 ${out.length + 1}`;
          }
          out.push(pack);
        }
      }
    } catch (err) {
      console.warn(`${TAG} emote panel failed: ${String(err)}`);
    }
    // 补上评论里见过、但面板接口没返回的表情（未登录时尤其重要）
    const cachedEmotes: Array<CommentEmote> = [];
    CommentService.emoteCache.forEach((url: string, text: string) => {
      if (!allSeen.has(text) && url.length > 0) {
        allSeen.add(text);
        const emote: CommentEmote = new CommentEmote();
        emote.text = text;
        emote.url = url;
        emote.isText = false;
        cachedEmotes.push(emote);
      }
    });
    if (cachedEmotes.length > 0) {
      const pack: CommentEmotePackage = new CommentEmotePackage();
      pack.name = '常用';
      pack.iconUrl = cachedEmotes[0].url;
      pack.kind = 1;
      pack.emotes = cachedEmotes;
      out.push(pack);
    }
    let total: number = 0;
    for (let i = 0; i < out.length; i++) {
      total += out[i].emotes.length;
    }
    console.info(`${TAG} emote panel packages=${out.length} emotes=${total}`);
    return out;
  }

  private static normalizeEmoteUrl(url: string): string {
    let out: string = url;
    if (out.startsWith('//')) {
      out = `https:${out}`;
    }
    return out.replace(/^http:/, 'https:');
  }

  private static toComment(raw: Record<string, Object>): VideoComment {
    const item: VideoComment = new VideoComment();
    const member: Record<string, Object> = J.obj(raw, 'member');
    const content: Record<string, Object> = J.obj(raw, 'content');
    const levelInfo: Record<string, Object> = J.obj(member, 'level_info');
    item.rpid = J.str(raw, 'rpid_str');
    if (item.rpid.length === 0) {
      item.rpid = `${J.num(raw, 'rpid')}`;
    }
    item.mid = J.num(member, 'mid');
    item.name = J.str(member, 'uname');
    item.face = J.str(member, 'avatar').replace(/^http:/, 'https:');
    item.level = J.num(levelInfo, 'current_level');
    item.message = J.str(content, 'message');
    // 表情：content.emote 是 { '[doge]': { url, gif_url } } 的映射，
    // 取出来交给渲染层按标记内联成图片，避免正文里露出 `[doge]` 这样的文字。
    const emoteObj: Record<string, Object> = J.obj(content, 'emote');
    const emoteKeys: Array<string> = Object.keys(emoteObj);
    if (emoteKeys.length > 0) {
      const emotes: Array<CommentEmote> = [];
      for (let i = 0; i < emoteKeys.length; i++) {
        const key: string = emoteKeys[i];
        const emoteRaw: Record<string, Object> = emoteObj[key] as Record<string, Object>;
        let url: string = J.str(emoteRaw, 'url');
        if (url.length === 0) {
          url = J.str(emoteRaw, 'gif_url');
        }
        url = url.replace(/^http:/, 'https:');
        if (url.startsWith('//')) {
          url = `https:${url}`;
        }
        if (url.length > 0) {
          const emote: CommentEmote = new CommentEmote();
          emote.text = key;
          emote.url = url;
          emotes.push(emote);
          // 顺手登记：输入面板也就知道这个表情长什么样了
          CommentService.emoteCache.set(key, url);
        }
      }
      item.emotes = emotes;
    }
    item.like = J.num(raw, 'like');
    item.ctime = J.num(raw, 'ctime');
    item.rcount = J.num(raw, 'rcount');
    item.liked = J.num(raw, 'action') === 1;
    item.fromUp = false;
    item.isUpTop = J.num(J.obj(raw, 'reply_control'), 'is_up_top') === 1;
    // 评论附图（V2.1.7）：content.pictures 里是 { img_src, img_width, img_height }；
    // 地址可能是协议相对 //i0.hdslb.com/...，统一补成 https。
    const pictures: Array<Object> = J.arr(content, 'pictures');
    if (pictures.length > 0) {
      const outPics: Array<CommentPicture> = [];
      for (let i = 0; i < pictures.length && outPics.length < 9; i++) {
        const pic: Record<string, Object> = pictures[i] as Record<string, Object>;
        let url: string = J.str(pic, 'img_src');
        if (url.length === 0) {
          url = J.str(pic, 'img_url');
        }
        url = url.replace(/^http:/, 'https:');
        if (url.startsWith('//')) {
          url = `https:${url}`;
        }
        if (url.length === 0) {
          continue;
        }
        const itemPic: CommentPicture = new CommentPicture();
        itemPic.url = url;
        itemPic.width = J.num(pic, 'img_width');
        itemPic.height = J.num(pic, 'img_height');
        outPics.push(itemPic);
      }
      item.pictures = outPics;
    }
    // parent：新接口给 rpid 数字，老结构可能给对象，两种都兼容
    const parentRaw: Object | undefined = raw['parent'];
    if (parentRaw !== undefined && parentRaw !== null) {
      if (typeof parentRaw === 'number') {
        item.parentRpid = `${parentRaw}`;
      } else if (typeof parentRaw === 'string') {
        item.parentRpid = parentRaw as string;
      } else if (typeof parentRaw === 'object') {
        const parentObj: Record<string, Object> = parentRaw as Record<string, Object>;
        item.parentRpid = J.str(parentObj, 'rpid');
        if (item.parentRpid.length === 0) {
          item.parentRpid = `${J.num(parentObj, 'rpid')}`;
        }
        item.replyToName = J.str(J.obj(parentObj, 'member'), 'uname');
      }
    }
    // reply/main 会带 2 条楼中楼预览：先存下来，展开时立刻有内容
    const previewRaw: Array<Object> = J.arr(raw, 'replies');
    if (previewRaw.length > 0) {
      const preview: Array<VideoComment> = [];
      for (let i = 0; i < previewRaw.length; i++) {
        const sub: VideoComment = CommentService.toComment(previewRaw[i] as Record<string, Object>);
        if (sub.rpid.length > 0) {
          preview.push(sub);
        }
      }
      item.preview = preview;
    }
    return item;
  }

  /**
   * 把楼中楼里「回复 @某人」的昵称补全。
   *
   * 子回复只带 parent rpid，昵称得在本楼层内查：root 自己一条，其余由已加载的子回复补齐。
   * 查不到（父评论在更后面还没加载）就留空，UI 只显示「回复」不带 @。
   */
  static resolveReplyTargets(items: Array<VideoComment>, root: VideoComment): void {
    const names: Map<string, string> = new Map<string, string>();
    if (root.rpid.length > 0 && root.name.length > 0) {
      names.set(root.rpid, root.name);
    }
    for (let i = 0; i < items.length; i++) {
      if (items[i].rpid.length > 0 && items[i].name.length > 0) {
        names.set(items[i].rpid, items[i].name);
      }
    }
    for (let i = 0; i < items.length; i++) {
      const item: VideoComment = items[i];
      if (item.replyToName.length > 0) {
        continue;
      }
      if (item.parentRpid.length === 0 || item.parentRpid === item.rpid) {
        continue;
      }
      const name: string | undefined = names.get(item.parentRpid);
      if (name !== undefined && name.length > 0) {
        item.replyToName = name;
      }
    }
  }

  /** 补一次「是不是 UP 主」的判定（作者 mid 只有播放页知道） */
  static markUpper(items: Array<VideoComment>, authorMid: number): Array<VideoComment> {
    if (authorMid <= 0) {
      return items;
    }
    for (let i = 0; i < items.length; i++) {
      items[i].fromUp = items[i].mid === authorMid;
    }
    return items;
  }

  /**
   * 发评论 / 回复。
   * root 为空 = 发顶层评论；root 有值 + parent 有值 = 回复楼中楼里的某一条。
   */
  static async post(aid: number, message: string, rootRpid: string, parentRpid: string,
    pictures: Array<CommentPicture> = []): Promise<void> {
    const text: string = message.trim();
    if (text.length === 0) {
      throw new Error('内容不能为空');
    }
    if (aid <= 0) {
      throw new Error('视频信息还没就绪');
    }
    const csrf: string = BiliCookie.csrf();
    if (!BiliCookie.isLogin() || csrf.length === 0) {
      throw new Error('请先登录后再评论');
    }
    const form: Record<string, string> = {};
    form['oid'] = `${aid}`;
    form['type'] = '1';
    form['plat'] = '1';
    form['message'] = text;
    form['csrf'] = csrf;
    if (rootRpid.length > 0) {
      form['root'] = rootRpid;
      // 楼中楼里直接回楼主也必须带 parent（= root）：
      // 只给 root 不带 parent 时，服务端会把这条当成顶层评论，于是「回复楼主」会跳到楼外去。
      form['parent'] = parentRpid.length > 0 ? parentRpid : rootRpid;
    }
    // 评论配图（V2.1.8）：reply/add 的 pictures 必须是 **JSON 字符串**，
    // 传成数组不会报错，但图片会被服务端悄悄丢掉。
    if (pictures.length > 0) {
      const parts: Array<string> = [];
      for (let i = 0; i < pictures.length && i < 9; i++) {
        const pic: CommentPicture = pictures[i];
        if (pic.url.length === 0) {
          continue;
        }
        parts.push(`{"img_src":"${CommentService.escapeJson(pic.url)}",` +
          `"img_width":${Math.max(0, pic.width)},"img_height":${Math.max(0, pic.height)},"img_size":0}`);
      }
      if (parts.length > 0) {
        form['pictures'] = `[${parts.join(',')}]`;
      }
    }
    // 网页端同源字段：部分账号下不带这些字段的带图评论会被设成「仅自己可见」
    form['gaia_source'] = 'main_web';
    form['statistics'] = '{"appId":100,"platform":5}';
    form['sync_to_dynamic'] = '0';
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/v2/reply/add', form, `https://www.bilibili.com/video/av${aid}/`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const msg: string = J.str(body, 'message');
      throw new Error(msg.length > 0 ? msg : `发布失败（${code}）`);
    }
    console.info(`${TAG} posted aid=${aid} root=${rootRpid} parent=${parentRpid} len=${text.length}`);
  }

  /**
   * 点赞 / 取消点赞一条评论（顶层评论和楼中楼回复通用）。
   *
   * `/x/v2/reply/action` 只认 rpid，不区分层级，所以之前「多级评论不能点赞」
   * 纯粹是界面没挂点击事件，接口本身没有限制。
   */
  static async like(aid: number, rpid: string, liked: boolean): Promise<void> {
    if (aid <= 0 || rpid.length === 0) {
      throw new Error('评论信息不完整');
    }
    const csrf: string = BiliCookie.csrf();
    if (!BiliCookie.isLogin() || csrf.length === 0) {
      throw new Error('请先登录后再点赞');
    }
    const form: Record<string, string> = {};
    form['oid'] = `${aid}`;
    form['type'] = '1';
    form['rpid'] = rpid;
    form['action'] = liked ? '1' : '0';
    form['csrf'] = csrf;
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/v2/reply/action', form, `https://www.bilibili.com/video/av${aid}/`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const msg: string = J.str(body, 'message');
      throw new Error(msg.length > 0 ? msg : `点赞失败（${code}）`);
    }
    console.info(`${TAG} like rpid=${rpid} liked=${liked}`);
  }

  /** JSON 字符串转义：图片地址里通常没有引号，但别在拼 JSON 时把整段拼坏 */
  private static escapeJson(text: string): string {
    return text.split('\\').join('\\\\').split('"').join('\\"');
  }

  /**
   * 删除自己发的评论 / 回复：`/x/v2/reply/del`。
   * 服务端只允许删本人发的，删别人会返回权限类错误码，由调用方提示。
   */
  static async remove(aid: number, rpid: string): Promise<void> {
    if (aid <= 0 || rpid.length === 0) {
      throw new Error('评论信息不完整');
    }
    const csrf: string = BiliCookie.csrf();
    if (!BiliCookie.isLogin() || csrf.length === 0) {
      throw new Error('请先登录后再删除');
    }
    const form: Record<string, string> = {};
    form['oid'] = `${aid}`;
    form['type'] = '1';
    form['rpid'] = rpid;
    form['csrf'] = csrf;
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/v2/reply/del', form, `https://www.bilibili.com/video/av${aid}/`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const msg: string = J.str(body, 'message');
      throw new Error(msg.length > 0 ? msg : `删除失败（${code}）`);
    }
    console.info(`${TAG} deleted aid=${aid} rpid=${rpid}`);
  }
}
