import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { VideoCard } from '../model/BiliModels';

const TAG: string = 'MuLiRecProfile';

/**
 * 推荐流个性化档案（V2.2.2）。
 *
 * 只在本地记录，不上传：
 * - seen：最近展示过的稿件（bvid / aid → 时间戳）。推荐流取到候选后先剔除这些稿件，
 *   所以「每次打开软件首页大半重复」的问题不会再出现（7 天内有效，最多保留 800 条）。
 * - tags：看过的视频的标签 / 分区权重（看一次 +1，封顶 20）；点赞、投币、收藏会额外加权。
 *   首页拿推荐流候选后按权重重新排序（有命中偏好的稿件往前排）。
 * - 偏好标签还会作为「搜索结果补流」的输入：服务端 rcmd 池子重复见底时，
 *   按偏好标签调搜索接口补入新稿子，水准上就是按观看习惯推荐。
 *
 * 无任何记录的新用户走原顺序，算法对老用户渐进生效。
 */
export class RecommendProfile {
  private static readonly STORE: string = 'muli_rec_profile';
  private static readonly KEY_SEEN: string = 'seen';
  private static readonly KEY_TAGS: string = 'tags';
  private static readonly SEEN_TTL_MS: number = 7 * 24 * 3600 * 1000;
  private static readonly SEEN_MAX: number = 800;
  private static readonly TAG_MAX_WEIGHT: number = 20;
  private static readonly TAG_KEEP: number = 80;

  private static context: common.UIAbilityContext | null = null;
  private static initPromise: Promise<void> | null = null;
  private static seen: Record<string, number> = {};
  private static tags: Record<string, number> = {};

  /** 应用启动时由 EntryAbility 调用一次；不调用时（预览等）各方法保持可用但内存不落盘 */
  static async init(context: common.UIAbilityContext): Promise<void> {
    RecommendProfile.context = context;
    if (RecommendProfile.initPromise === null) {
      RecommendProfile.initPromise = RecommendProfile.read(context);
    }
    await RecommendProfile.initPromise;
  }

  /** 推荐请求前等待档案读完（首次启动时避免在读到磁盘前就判定「没看过」） */
  static async whenReady(): Promise<void> {
    if (RecommendProfile.initPromise !== null) {
      await RecommendProfile.initPromise;
    }
  }

  private static async read(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, RecommendProfile.STORE);
      const seenText: string = store.getSync(RecommendProfile.KEY_SEEN, '') as string;
      if (seenText.length > 0) {
        const list: Array<Object> = JSON.parse(seenText) as Array<Object>;
        for (let i = 0; i < list.length; i++) {
          const row: Record<string, Object> = list[i] as Record<string, Object>;
          const key: string = row['k'] as string;
          const ts: number = row['t'] as number;
          if (key !== undefined && key.length > 0 && ts > 0) {
            RecommendProfile.seen[key] = ts;
          }
        }
      }
      const tagsText: string = store.getSync(RecommendProfile.KEY_TAGS, '') as string;
      if (tagsText.length > 0) {
        const raw: Record<string, number> = JSON.parse(tagsText) as Record<string, number>;
        const keys: Array<string> = Object.keys(raw);
        for (let i = 0; i < keys.length; i++) {
          const w: number = raw[keys[i]];
          if (w > 0) {
            RecommendProfile.tags[keys[i]] = Math.min(RecommendProfile.TAG_MAX_WEIGHT, w);
          }
        }
      }
      console.info(`${TAG} loaded seen=${Object.keys(RecommendProfile.seen).length} ` +
        `tags=${Object.keys(RecommendProfile.tags).length}`);
    } catch (err) {
      console.warn(`${TAG} load failed: ${String(err)}`);
    }
  }

  private static async persist(): Promise<void> {
    const context: common.UIAbilityContext | null = RecommendProfile.context;
    if (context === null) {
      return;
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, RecommendProfile.STORE);
      const rows: Array<Record<string, Object>> = [];
      const seenKeys: Array<string> = Object.keys(RecommendProfile.seen);
      for (let i = 0; i < seenKeys.length; i++) {
        const row: Record<string, Object> = { 'k': seenKeys[i], 't': RecommendProfile.seen[seenKeys[i]] };
        rows.push(row);
      }
      store.putSync(RecommendProfile.KEY_SEEN, JSON.stringify(rows));
      store.putSync(RecommendProfile.KEY_TAGS, JSON.stringify(RecommendProfile.tags));
      await store.flush();
    } catch (err) {
      console.warn(`${TAG} persist failed: ${String(err)}`);
    }
  }

  private static cardKey(card: VideoCard): string {
    if (card.bvid.length > 0) {
      return `b:${card.bvid}`;
    }
    return `a:${card.aid}`;
  }

  static isSeen(card: VideoCard): boolean {
    const key: string = RecommendProfile.cardKey(card);
    const ts: number = RecommendProfile.seen[key] ?? 0;
    if (ts <= 0) {
      return false;
    }
    return Date.now() - ts < RecommendProfile.SEEN_TTL_MS;
  }

  static unseen(cards: Array<VideoCard>): Array<VideoCard> {
    const out: Array<VideoCard> = [];
    for (let i = 0; i < cards.length; i++) {
      if (!RecommendProfile.isSeen(cards[i])) {
        out.push(cards[i]);
      }
    }
    return out;
  }

  /** 把真正返回给首页的这批卡片标为「已展示」，并清掉过期 / 超量的旧记录 */
  static markShown(cards: Array<VideoCard>): void {
    const now: number = Date.now();
    for (let i = 0; i < cards.length; i++) {
      RecommendProfile.seen[RecommendProfile.cardKey(cards[i])] = now;
    }
    const keys: Array<string> = Object.keys(RecommendProfile.seen);
    if (keys.length > RecommendProfile.SEEN_MAX) {
      const alive: Array<string> = [];
      for (let i = 0; i < keys.length; i++) {
        if (now - RecommendProfile.seen[keys[i]] < RecommendProfile.SEEN_TTL_MS) {
          alive.push(keys[i]);
        }
      }
      alive.sort((a: string, b: string): number => {
        return (RecommendProfile.seen[b] ?? 0) - (RecommendProfile.seen[a] ?? 0);
      });
      const next: Record<string, number> = {};
      const limit: number = Math.min(alive.length, RecommendProfile.SEEN_MAX);
      for (let i = 0; i < limit; i++) {
        next[alive[i]] = RecommendProfile.seen[alive[i]];
      }
      RecommendProfile.seen = next;
    }
    RecommendProfile.persist();
  }

  private static bump(name: string, weight: number): void {
    const key: string = name.trim();
    if (key.length === 0) {
      return;
    }
    const old: number = RecommendProfile.tags[key] ?? 0;
    RecommendProfile.tags[key] = Math.min(RecommendProfile.TAG_MAX_WEIGHT, old + weight);
  }

  /** 打开视频详情：记录分区权重（标签随 /x/tag/archive/tags 回来后再由 recordTags 补） */
  static recordView(tname: string): void {
    if (tname.length > 0) {
      RecommendProfile.bump(tname, 1);
      RecommendProfile.trimTags();
      RecommendProfile.persist();
    }
  }

  static recordTags(tags: Array<string>): void {
    if (tags.length === 0) {
      return;
    }
    for (let i = 0; i < tags.length; i++) {
      RecommendProfile.bump(tags[i], 1);
    }
    RecommendProfile.trimTags();
    RecommendProfile.persist();
  }

  /** 点赞 / 投币 / 收藏是强偏好：给该稿件标签额外加权（由 VideoPage 调用） */
  static boostTags(tags: Array<string>): void {
    if (tags.length === 0) {
      return;
    }
    for (let i = 0; i < tags.length; i++) {
      RecommendProfile.bump(tags[i], 2);
    }
    RecommendProfile.trimTags();
    RecommendProfile.persist();
  }

  private static trimTags(): void {
    const keys: Array<string> = Object.keys(RecommendProfile.tags);
    if (keys.length <= RecommendProfile.TAG_KEEP) {
      return;
    }
    keys.sort((a: string, b: string): number => {
      return (RecommendProfile.tags[b] ?? 0) - (RecommendProfile.tags[a] ?? 0);
    });
    const next: Record<string, number> = {};
    for (let i = 0; i < RecommendProfile.TAG_KEEP; i++) {
      next[keys[i]] = RecommendProfile.tags[keys[i]];
    }
    RecommendProfile.tags = next;
  }

  /** 权重最高的几个偏好词（供搜索补流使用） */
  static topTags(limit: number): Array<string> {
    const keys: Array<string> = Object.keys(RecommendProfile.tags);
    keys.sort((a: string, b: string): number => {
      return (RecommendProfile.tags[b] ?? 0) - (RecommendProfile.tags[a] ?? 0);
    });
    return keys.slice(0, limit);
  }

  static hasTaste(): boolean {
    return Object.keys(RecommendProfile.tags).length > 0;
  }

  /** 单条候选的偏好相关度：分区命中权重最高，标签次之，标题含偏好词也有加分 */
  static score(card: VideoCard): number {
    let score: number = 0;
    const tname: string = card.tname ?? '';
    if (tname.length > 0) {
      score += (RecommendProfile.tags[tname] ?? 0) * 2;
    }
    const tags: Array<string> = card.tags ?? [];
    for (let i = 0; i < tags.length; i++) {
      score += RecommendProfile.tags[tags[i]] ?? 0;
    }
    const keys: Array<string> = Object.keys(RecommendProfile.tags);
    for (let i = 0; i < keys.length; i++) {
      const key: string = keys[i];
      if (key.length >= 2 && key !== tname && card.title.indexOf(key) >= 0) {
        score += Math.min(RecommendProfile.tags[key], 8) * 0.5;
      }
    }
    return score;
  }

  /** 有偏好时按相关度降序（同分保持原顺序：Array.sort 在 ArkTS 是稳定的）；无偏好原样返回 */
  static rank(cards: Array<VideoCard>): Array<VideoCard> {
    if (!RecommendProfile.hasTaste() || cards.length < 2) {
      return cards;
    }
    const copy: Array<VideoCard> = cards.slice();
    copy.sort((a: VideoCard, b: VideoCard): number => {
      return RecommendProfile.score(b) - RecommendProfile.score(a);
    });
    return copy;
  }
}
