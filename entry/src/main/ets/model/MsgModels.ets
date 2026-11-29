/**
 * 消息中心数据模型（V2.1.4）。
 *
 * 四类消息在接口上是四条不同的路径（/x/msgfeed/reply、/at、/like、/x/sys-msg/query_notify_list），
 * 字段名也各不相同，但列表行的视觉结构只有四种：有人回复你、有人 @ 你、有人赞你、系统通知。
 * 这里把它们统一收敛成 MsgItem，页面只认「头像 + 谁 + 做了什么 + 正文 + 时间」，
 * 不再为每类各写一套解析与渲染。
 */

/** 四类消息的 kind 常量（与路由参数、缓存 key 共用同一套字符串） */
export const MSG_KIND_REPLY: string = 'reply';
export const MSG_KIND_AT: string = 'at';
export const MSG_KIND_LIKE: string = 'like';
export const MSG_KIND_SYS: string = 'sys';

/** 每类消息的标题（列表页标题栏 / 消息页宫格文案共用） */
export function msgKindTitle(kind: string): string {
  if (kind === MSG_KIND_AT) {
    return '@我的';
  }
  if (kind === MSG_KIND_LIKE) {
    return '收到的赞';
  }
  if (kind === MSG_KIND_SYS) {
    return '系统通知';
  }
  return '回复我的';
}

/** 每类消息的图标（消息页宫格 / 列表页空态共用） */
export function msgKindSymbol(kind: string): Resource {
  if (kind === MSG_KIND_AT) {
    return $r('sys.symbol.at');
  }
  if (kind === MSG_KIND_LIKE) {
    return $r('sys.symbol.hand_thumbsup');
  }
  if (kind === MSG_KIND_SYS) {
    return $r('sys.symbol.gearshape');
  }
  return $r('sys.symbol.message');
}

/** 四类消息的未读数（/x/msgfeed/unread 的 data 四个字段） */
export class MsgUnread {
  reply: number = 0;
  at: number = 0;
  like: number = 0;
  sys: number = 0;

  total(): number {
    return this.reply + this.at + this.like + this.sys;
  }

  /** 取某一类的未读数 */
  of(kind: string): number {
    if (kind === MSG_KIND_AT) {
      return this.at;
    }
    if (kind === MSG_KIND_LIKE) {
      return this.like;
    }
    if (kind === MSG_KIND_SYS) {
      return this.sys;
    }
    return this.reply;
  }

  /** 点进某一类后把它清零（本地先清，重新拉取会覆盖） */
  clear(kind: string): void {
    if (kind === MSG_KIND_AT) {
      this.at = 0;
    } else if (kind === MSG_KIND_LIKE) {
      this.like = 0;
    } else if (kind === MSG_KIND_SYS) {
      this.sys = 0;
    } else {
      this.reply = 0;
    }
  }
}

/** 消息列表里的一条（四类共用） */
export class MsgItem {
  /** 消息 id（删除接口要它；系统通知是数字 id） */
  id: number = 0;
  kind: string = '';
  /** 触发者 */
  userMid: number = 0;
  userName: string = '';
  userFace: string = '';
  /** 点赞消息一次可能多人：第二个及之后的头像，列表里拼成小头像墙 */
  extraFaces: Array<string> = [];
  /** 动作短语，如「回复了你的评论」「赞了你的视频」 */
  action: string = '';
  /** 正文：评论内容 / @ 到的内容 / 系统通知正文 */
  content: string = '';
  /** 被引用的原评论（reply 的 target_reply_content / root_reply_content） */
  quote: string = '';
  /** 消息指向的内容标题（视频标题 / 动态摘要 / 系统通知标题） */
  subjectTitle: string = '';
  /** 消息指向的内容封面（目前只有点赞消息带 image） */
  subjectCover: string = '';
  /** business 原文（"评论" / "动态" / "视频"...） */
  business: string = '';
  /** 内容 id（business_id），动态类跳转用 */
  businessId: number = 0;
  /** 从 native_uri 解析出的视频 aid；0 表示不是视频类内容 */
  aid: number = 0;
  /** 顶层评论 id（接口 item.root_id；为 0 时用 source_id 兜底） */
  rootId: string = '';
  /** 直接回复的评论 id（item.source_id） */
  sourceId: string = '';
  /** 被回复 / 被赞的评论 id（item.target_id） */
  targetId: string = '';
  /** native_uri 里的 comment_root_id（视频 / 动态链接都会带） */
  uriRootId: string = '';
  /** native_uri 里的 comment_secondary_id（点进某条楼中楼时带） */
  uriSubId: string = '';
  /** 时间（秒） */
  time: number = 0;
  /** 系统通知的本条游标（该类翻页用最后一条的 cursor） */
  cursor: number = 0;
  /** 回复条数（is_multi / counts） */
  count: number = 0;
  /** 系统通知的原始时间文本（time_at 是字符串，不再当时间戳解析） */
  timeText: string = '';
  /** 分区标题：收到的赞分「最新 / 累计」两段（接口就是两段返回的），其余类型为空 */
  section: string = '';

  /**
   * 定位用的顶层评论 id。
   *
   * 接口给的三个 id 语义不同：root_id 是整条楼的最顶层（为 0 表示被回复的那条本身就是顶层），
   * source_id 是「你的评论」（别人回复的 / 被赞的那条），target_id 是被回复的评论。
   * 想在评论区一眼看到「我的评论 + 别人的回复」，就应该定位 root（没有则退到 source）。
   */
  locateRpid(): string {
    if (this.rootId.length > 0 && this.rootId !== '0') {
      return this.rootId;
    }
    if (this.uriRootId.length > 0) {
      return this.uriRootId;
    }
    if (this.sourceId.length > 0 && this.sourceId !== '0') {
      return this.sourceId;
    }
    return '';
  }

  /**
   * 备选顶层 rpid（V2.1.5）：主候选查不到时再用它。
   *
   * 典型场景：root_id 为 0、只有 source_id，而 source_id 其实是一条楼中楼回复——
   * 用它查顶层必然失败，这时换 target_id / native_uri 的 root 试一次就能落到位。
   */
  locateAltRpid(): string {
    const primary: string = this.locateRpid();
    const candidates: Array<string> = [this.rootId, this.uriRootId, this.targetId, this.sourceId];
    for (let i = 0; i < candidates.length; i++) {
      const value: string = candidates[i];
      if (value.length > 0 && value !== '0' && value !== primary) {
        return value;
      }
    }
    return '';
  }

  /** 要顺带展开的楼中楼子回复：优先 native_uri 的 secondary，其次 target_id */
  locateSubRpid(): string {
    if (this.uriSubId.length > 0) {
      return this.uriSubId;
    }
    if (this.targetId.length > 0 && this.targetId !== '0' && this.targetId !== this.locateRpid()) {
      return this.targetId;
    }
    return '';
  }
}

/** 一页消息 */
export class MsgFeedPage {
  items: Array<MsgItem> = [];
  /** 下一页游标：id + 时间（系统通知只用到 cursorTime） */
  cursorId: number = 0;
  cursorTime: number = 0;
  hasMore: boolean = false;
}

/** 消息列表页的入栈参数 */
export class MsgOpenParam {
  kind: string = MSG_KIND_REPLY;

  constructor(kind: string) {
    this.kind = kind;
  }
}
