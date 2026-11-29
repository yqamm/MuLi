import { BiliCookie, BiliHttp, J } from './BiliHttp';
import { WbiSign } from './WbiSign';
import {
  MSG_KIND_AT, MSG_KIND_LIKE, MSG_KIND_REPLY, MSG_KIND_SYS, MsgFeedPage, MsgItem, MsgUnread
} from '../model/MsgModels';

const TAG = 'MuLiMessage';

/** 未读总数写进 AppStorage 的 key：首页标题栏消息图标上的小红点读它 */
export const KEY_MSG_UNREAD: string = 'msgUnreadTotal';

/** 消息接口的公共 referer：官方网页版消息中心，写接口还会按它推导 Origin */
const MSG_REFERER: string = 'https://message.bilibili.com/';

/**
 * 消息中心数据源（V2.1.4）。
 *
 * 四条列表接口都在 api.bilibili.com，系统通知在 message.bilibili.com：
 * - /x/msgfeed/reply  回复我的      （cursor: id + reply_time）
 * - /x/msgfeed/at     @我的         （cursor: id + at_time）
 * - /x/msgfeed/like   收到的赞      （cursor: id + like_time）
 * - /x/sys-msg/query_notify_list   系统通知（游标取最后一条的 cursor，数据直接是数组）
 *
 * 全部要求登录态；未登录时接口返回 -101，这里统一抛错交给页面展示登录引导。
 */
export class MessageService {
  /** 未读数缓存：消息页宫格角标与首页红点共用 */
  static unread: MsgUnread = new MsgUnread();

  /**
   * 拉四类未读数。
   *
   * 网页端的 /x/msgfeed/unread 走 wbi 签名（缺 w_rid 会被判 -352/-403），
   * 但签名参数与风控偶发抽风，因此签名失败时用裸参数再试一次，两次都失败才抛错。
   */
  static async loadUnread(): Promise<MsgUnread> {
    MessageService.requireLogin();
    let body: Record<string, Object> = {};
    try {
      const signed: Record<string, string> = await WbiSign.signQuery({
        'build': '0',
        'mobi_app': 'web',
        'web_location': '333.40164'
      });
      body = await BiliHttp.getJson(BiliHttp.API_HOST, '/x/msgfeed/unread', signed, MSG_REFERER);
    } catch (err) {
      console.warn(`${TAG} unread signed failed: ${String(err)}`);
      body = {};
    }
    if (J.num(body, 'code') !== 0) {
      body = await BiliHttp.getJson(BiliHttp.API_HOST, '/x/msgfeed/unread', {
        'build': '0',
        'mobi_app': 'web',
        'web_location': '333.40164'
      }, MSG_REFERER);
    }
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      throw new Error(J.str(body, 'message').length > 0 ? J.str(body, 'message') : `未读数返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const unread: MsgUnread = new MsgUnread();
    unread.reply = J.num(data, 'reply');
    unread.at = J.num(data, 'at');
    unread.like = J.num(data, 'like');
    unread.sys = J.num(data, 'sys_msg');
    MessageService.unread = unread;
    MessageService.publishBadge(unread.total());
    return unread;
  }

  /** 把未读总数同步给 AppStorage（首页标题栏小红点订阅它） */
  static publishBadge(total: number): void {
    AppStorage.setOrCreate(KEY_MSG_UNREAD, total);
  }

  /** 只清某一类的本地未读数（点进列表时先清，避免返回后红点还挂着） */
  static clearLocal(kind: string): void {
    MessageService.unread.clear(kind);
    MessageService.publishBadge(MessageService.unread.total());
  }

  /**
   * 拉一页消息。
   *
   * @param kind       reply / at / like / sys
   * @param cursorId   上一页最后一条的游标 id（首页传 0）
   * @param cursorTime 上一页最后一条的游标时间（首页传 0；系统通知用它的 cursor 字段）
   */
  static async loadFeed(kind: string, cursorId: number, cursorTime: number): Promise<MsgFeedPage> {
    MessageService.requireLogin();
    if (kind === MSG_KIND_SYS) {
      return MessageService.loadSys(cursorTime);
    }
    const path: string = kind === MSG_KIND_AT
      ? '/x/msgfeed/at'
      : (kind === MSG_KIND_LIKE ? '/x/msgfeed/like' : '/x/msgfeed/reply');
    const query: Record<string, string> = {};
    query['platform'] = 'web';
    query['mobi_app'] = 'web';
    query['build'] = '0';
    query['web_location'] = '333.40164';
    if (cursorId > 0) {
      query['id'] = `${cursorId}`;
    }
    if (cursorTime > 0) {
      // 三个接口的时间参数名各不相同，传错会被当成「从头开始」
      const timeKey: string = kind === MSG_KIND_AT
        ? 'at_time'
        : (kind === MSG_KIND_LIKE ? 'like_time' : 'reply_time');
      query[timeKey] = `${cursorTime}`;
    }
    const body: Record<string, Object> = await BiliHttp.getJson(BiliHttp.API_HOST, path, query, MSG_REFERER);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      throw new Error(J.str(body, 'message').length > 0 ? J.str(body, 'message') : `消息返回 ${code}`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    const page: MsgFeedPage = new MsgFeedPage();
    const mapped: Array<MsgItem> = [];
    if (kind === MSG_KIND_LIKE) {
      /**
       * 收到的赞不是 {items, cursor} 的平铺结构，而是两段：
       * data.latest.items（最新）+ data.total.items（累计），游标在 data.total.cursor 上。
       * 之前按平铺解析得到空列表，页面就显示「暂时没有收到的赞」，而角标却是 99+。
       */
      const latest: Array<Object> = J.arr(J.obj(data, 'latest'), 'items');
      for (let i = 0; i < latest.length; i++) {
        mapped.push(MessageService.mapLike(latest[i] as Record<string, Object>, '最新'));
      }
      const total: Array<Object> = J.arr(J.obj(data, 'total'), 'items');
      for (let i = 0; i < total.length; i++) {
        mapped.push(MessageService.mapLike(total[i] as Record<string, Object>, '累计'));
      }
      const cursor: Record<string, Object> = J.obj(J.obj(data, 'total'), 'cursor');
      page.cursorId = J.num(cursor, 'id');
      page.cursorTime = J.num(cursor, 'time');
      page.hasMore = !J.bool(cursor, 'is_end') && total.length > 0;
    } else {
      const items: Array<Object> = J.arr(data, 'items');
      for (let i = 0; i < items.length; i++) {
        mapped.push(MessageService.mapReplyOrAt(items[i] as Record<string, Object>, kind));
      }
      const cursor: Record<string, Object> = J.obj(data, 'cursor');
      page.cursorId = J.num(cursor, 'id');
      page.cursorTime = J.num(cursor, 'time');
      page.hasMore = !J.bool(cursor, 'is_end') && mapped.length > 0;
    }
    page.items = mapped;
    return page;
  }

  /**
   * 系统通知。
   *
   * 这条接口的 data 直接是数组（不是 {items, cursor} 结构），翻页游标取**最后一条**的 cursor，
   * 是否还有下一页靠「这一页是否满 20 条」判断。
   */
  private static async loadSys(cursor: number): Promise<MsgFeedPage> {
    const query: Record<string, string> = {};
    query['page_size'] = '20';
    query['mobi_app'] = 'web';
    query['build'] = '0';
    query['web_location'] = '333.40164';
    if (cursor > 0) {
      query['cursor'] = `${cursor}`;
    }
    const body: Record<string, Object> = await BiliHttp.getJson(
      'message.bilibili.com', '/x/sys-msg/query_notify_list', query, MSG_REFERER);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      throw new Error(J.str(body, 'message').length > 0 ? J.str(body, 'message') : `系统通知返回 ${code}`);
    }
    const raw: Array<Object> = Array.isArray(body['data']) ? body['data'] as Array<Object> : [];
    const page: MsgFeedPage = new MsgFeedPage();
    const mapped: Array<MsgItem> = [];
    for (let i = 0; i < raw.length; i++) {
      mapped.push(MessageService.mapSys(raw[i] as Record<string, Object>));
    }
    page.items = mapped;
    if (mapped.length > 0) {
      page.cursorTime = mapped[mapped.length - 1].cursor;
    }
    page.hasMore = mapped.length >= 20;
    return page;
  }

  /** 删除一条消息（回复 / @ / 收到的赞；系统通知的删除接口要 JSON 数组 body，这版先不做） */
  static async remove(kind: string, id: number): Promise<void> {    MessageService.requireLogin();
    if (kind === MSG_KIND_SYS) {
      throw new Error('系统通知暂不支持删除');
    }
    // tp：回复 1、@ 2、赞 0（与网页端 x/msgfeed/del 的取值一致）
    const tp: string = kind === MSG_KIND_AT ? '2' : (kind === MSG_KIND_LIKE ? '0' : '1');
    const form: Record<string, string> = {};
    form['tp'] = tp;
    form['id'] = `${id}`;
    form['build'] = '0';
    form['mobi_app'] = 'web';
    form['csrf_token'] = BiliCookie.csrf();
    form['csrf'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/msgfeed/del', form, MSG_REFERER);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      throw new Error(J.str(body, 'message').length > 0 ? J.str(body, 'message') : `删除失败（${code}）`);
    }
  }

  /**
   * 一键已读（V2.1.4）。
   *
   * B 站网页端的「全部已读」没有稳定的公开接口：服务端是在**拉取列表**时把这一页标为已读的
   * （本地实测「打开列表 → 角标消失」就是这个机制）。因此这里对四类各拉一页首页，
   * 系统通知另外把游标推到最新（update_cursor），最后重取一次未读数把角标刷新掉。
   */
  static async markAllRead(): Promise<void> {
    MessageService.requireLogin();
    const kinds: Array<string> = [MSG_KIND_REPLY, MSG_KIND_AT, MSG_KIND_LIKE];
    for (let i = 0; i < kinds.length; i++) {
      try {
        await MessageService.loadFeed(kinds[i], 0, 0);
      } catch (err) {
        console.warn(`${TAG} mark read ${kinds[i]} failed: ${String(err)}`);
      }
    }
    try {
      const sys: MsgFeedPage = await MessageService.loadSys(0);
      if (sys.cursorTime > 0) {
        await MessageService.updateSysCursor(sys.cursorTime);
      }
    } catch (err) {
      console.warn(`${TAG} mark read sys failed: ${String(err)}`);
    }
    await MessageService.loadUnread();
  }

  /**
   * 系统通知游标推进：`/x/sys-msg/update_cursor`，把「看到这里」写回服务端即为已读。
   *
   * 这个接口只接受 GET（用 POST 会回 405 Method Not Allowed），参数全部走 query，
   * csrf 与网页端一致地传两次（csrf 与 csrf_token 同名参数在不同版本里都认）。
   */
  private static async updateSysCursor(cursor: number): Promise<void> {
    const query: Record<string, string> = {};
    query['cursor'] = `${cursor}`;
    query['has_up'] = '0';
    query['build'] = '0';
    query['mobi_app'] = 'web';
    query['csrf'] = BiliCookie.csrf();
    query['csrf_token'] = BiliCookie.csrf();
    const body: Record<string, Object> = await BiliHttp.getJson(
      'message.bilibili.com', '/x/sys-msg/update_cursor', query, MSG_REFERER);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      console.warn(`${TAG} sys cursor rejected: ${code}`);
    }
  }

  /**
   * 一键清空某一类（V2.1.4）。
   *
   * 删除接口只支持单条，所以一轮一轮删「最新一页」，删完再拉第一页，最多 10 轮（200 条）。
   * 每轮都从游标 0 开始：删掉前面的条目后原游标会失效，继续用旧游标会漏。
   * 返回真正删掉的条数，页面据此提示，不假装「已清空」。
   */
  static async clearFeed(kind: string, onRound?: (removed: number) => void): Promise<number> {
    MessageService.requireLogin();
    if (kind === MSG_KIND_SYS) {
      throw new Error('系统通知暂不支持一键清空');
    }
    let removed: number = 0;
    for (let round = 0; round < 10; round++) {
      const page: MsgFeedPage = await MessageService.loadFeed(kind, 0, 0);
      if (page.items.length === 0) {
        break;
      }
      let failed: number = 0;
      for (let i = 0; i < page.items.length; i++) {
        try {
          await MessageService.remove(kind, page.items[i].id);
          removed++;
        } catch (err) {
          failed++;
        }
      }
      if (onRound !== undefined) {
        onRound(removed);
      }
      // 一整页都删不掉（权限 / 风控）：停下，别原地打转
      if (failed >= page.items.length || !page.hasMore) {
        break;
      }
    }
    await MessageService.loadUnread();
    return removed;
  }

  // ---------------- 解析 ----------------

  private static requireLogin(): void {
    if (!BiliCookie.isLogin()) {
      throw new Error('请先登录后再查看消息');
    }
  }

  /** 回复我的 / @我的：结构几乎一样，只有时间字段与文案不同 */
  private static mapReplyOrAt(raw: Record<string, Object>, kind: string): MsgItem {
    const item: MsgItem = new MsgItem();
    item.id = J.num(raw, 'id');
    item.kind = kind;
    const user: Record<string, Object> = J.obj(raw, 'user');
    item.userMid = J.num(user, 'mid');
    item.userName = J.str(user, 'nickname');
    item.userFace = J.str(user, 'avatar');
    const content: Record<string, Object> = J.obj(raw, 'item');
    item.business = J.str(content, 'business');
    item.businessId = J.num(content, 'business_id');
    item.subjectTitle = J.str(content, 'title');
    item.subjectCover = J.str(content, 'image');
    item.content = J.str(content, 'source_content');
    item.quote = J.str(content, 'target_reply_content');
    if (item.quote.length === 0) {
      item.quote = J.str(content, 'root_reply_content');
    }
    const nativeUri: string = J.str(content, 'native_uri');
    item.aid = MessageService.aidOf(nativeUri);
    item.uriRootId = MessageService.uriParam(nativeUri, 'comment_root_id');
    item.uriSubId = MessageService.uriParam(nativeUri, 'comment_secondary_id');
    // 三个 id 决定「点进去定位到哪条评论」：root 是整条楼顶层，source 是你的评论，target 是被回复的那条
    item.rootId = MessageService.idText(J.num(content, 'root_id'));
    item.sourceId = MessageService.idText(J.num(content, 'source_id'));
    item.targetId = MessageService.idText(J.num(content, 'target_id'));
    item.time = kind === MSG_KIND_AT ? J.num(raw, 'at_time') : J.num(raw, 'reply_time');
    if (kind === MSG_KIND_AT) {
      item.action = item.business.length > 0 ? `在${item.business}中 @ 了你` : '@ 了你';
    } else {
      item.count = J.num(raw, 'counts');
      const multi: boolean = J.num(raw, 'is_multi') === 1;
      const where: string = item.business.length > 0 ? item.business : '内容';
      if (multi || item.count > 1) {
        // 「A 等人 在你的评论下回复了 3 条」——不要拼成「你的评论发布了评论」
        item.action = `在你的${where}下回复了 ${item.count > 1 ? item.count : 2} 条`;
        item.userName = `${item.userName} 等人`;
      } else {
        item.action = `回复了你的${where}`;
      }
    }
    return item;
  }

  /** 收到的赞：一次可能带多个用户（users 数组）；section 区分「最新 / 累计」两段 */
  private static mapLike(raw: Record<string, Object>, section: string): MsgItem {
    const item: MsgItem = new MsgItem();
    item.id = J.num(raw, 'id');
    item.kind = MSG_KIND_LIKE;
    item.section = section;
    const users: Array<Object> = J.arr(raw, 'users');
    if (users.length > 0) {
      const first: Record<string, Object> = users[0] as Record<string, Object>;
      item.userMid = J.num(first, 'mid');
      item.userName = J.str(first, 'nickname');
      item.userFace = J.str(first, 'avatar');
    }
    for (let i = 1; i < users.length && i < 4; i++) {
      const face: string = J.str(users[i] as Record<string, Object>, 'avatar');
      if (face.length > 0) {
        item.extraFaces.push(face);
      }
    }
    const content: Record<string, Object> = J.obj(raw, 'item');
    item.business = J.str(content, 'business');
    item.subjectTitle = J.str(content, 'title');
    item.subjectCover = J.str(content, 'image');
    const nativeUri: string = J.str(content, 'native_uri');
    item.aid = MessageService.aidOf(nativeUri);
    item.uriRootId = MessageService.uriParam(nativeUri, 'comment_root_id');
    item.uriSubId = MessageService.uriParam(nativeUri, 'comment_secondary_id');
    item.rootId = MessageService.idText(J.num(content, 'root_id'));
    item.sourceId = MessageService.idText(J.num(content, 'source_id'));
    item.targetId = MessageService.idText(J.num(content, 'target_id'));
    item.count = J.num(raw, 'counts');
    item.time = J.num(raw, 'like_time');
    const where: string = item.business.length > 0 ? `你的${item.business}` : '你的内容';
    item.action = item.count > 1 ? `等 ${item.count} 人赞了${where}` : `赞了${where}`;
    return item;
  }

  /** 系统通知：content 可能是 JSON 字符串（{web: "..."}），取 web 字段 */
  private static mapSys(raw: Record<string, Object>): MsgItem {
    const item: MsgItem = new MsgItem();
    item.id = J.num(raw, 'id');
    item.kind = MSG_KIND_SYS;
    item.cursor = J.num(raw, 'cursor');
    item.subjectTitle = J.str(raw, 'title');
    item.content = MessageService.sysText(J.str(raw, 'content'));
    item.timeText = MessageService.dateText(J.str(raw, 'time_at'));
    return item;
  }

  private static sysText(raw: string): string {
    let text: string = raw;
    if (text.length > 0 && text.charAt(0) === '{') {
      try {
        const parsed: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
        const web: string = J.str(parsed, 'web');
        if (web.length > 0) {
          text = web;
        }
      } catch (err) {
        // 不是 JSON 就按原文用
      }
    }
    // 正文里带 #{显示文案}{"链接"} 的模板语法（网页端渲染成超链接），这里只留显示文案
    text = text.replace(/#\{([^}]*)\}\{"[^"]*"\}/g, '$1');
    text = text.replace(/#\{([^}]*)\}/g, '$1');
    return text;
  }

  /** time_at 形如 "2026-11-28 12:30:00"：只留「月-日 时:分」，当年之前的保留日期 */
  private static dateText(raw: string): string {
    if (raw.length < 16) {
      return raw;
    }
    return `${raw.substring(5, 10)} ${raw.substring(11, 16)}`;
  }

  /**
   * 取 native_uri 查询串里的某个参数。
   *
   * 实际串形如 `bilibili://video/170001?comment_root_id=123&comment_on=1`；
   * 线上偶发丢等号（`comment_root_id123`），所以两种写法都认。
   */
  private static uriParam(nativeUri: string, key: string): string {
    if (nativeUri.length === 0) {
      return '';
    }
    const marker: string = `${key}=`;
    const at: number = nativeUri.indexOf(marker);
    if (at >= 0) {
      return MessageService.digitsAt(nativeUri, at + marker.length);
    }
    const loose: number = nativeUri.indexOf(key);
    if (loose >= 0) {
      return MessageService.digitsAt(nativeUri, loose + key.length);
    }
    return '';
  }

  /** 从 from 开始取连续数字（跳过可能存在的 '=' ） */
  private static digitsAt(text: string, from: number): string {
    let start: number = from;
    while (start < text.length && (text.charAt(start) === '=' || text.charAt(start) === '?')) {
      start++;
    }
    let end: number = start;
    while (end < text.length) {
      const ch: string = text.charAt(end);
      if (ch < '0' || ch > '9') {
        break;
      }
      end++;
    }
    return end > start ? text.substring(start, end) : '';
  }

  /** 数字 id → 字符串（0 当空，避免把「没有」当成 rpid 0 去请求） */
  private static idText(value: number): string {
    return value > 0 ? `${value}` : '';
  }

  /**
   * 从 native_uri 里抠出视频 aid。
   * 形如 bilibili://video/170001、bilibili://video/170001?cid=1；
   * 其它业务（动态 / 专栏 / 番剧）暂不解析，返回 0 由页面提示。
   */
  private static aidOf(nativeUri: string): number {    const marker: string = 'bilibili://video/';
    const at: number = nativeUri.indexOf(marker);
    if (at < 0) {
      return 0;
    }
    let end: number = at + marker.length;
    while (end < nativeUri.length) {
      const ch: string = nativeUri.charAt(end);
      if (ch < '0' || ch > '9') {
        break;
      }
      end++;
    }
    if (end === at + marker.length) {
      return 0;
    }
    const parsed: number = Number(nativeUri.substring(at + marker.length, end));
    return Number.isFinite(parsed) ? parsed : 0;
  }
}
