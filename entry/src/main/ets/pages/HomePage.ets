import {
  BOTTOM_PAD_LG, BOTTOM_PAD_PHONE, CHANNEL_STRIP_HEIGHT, PAGE_PADDING, TAB_BAR_BOTTOM_MARGIN, TAB_BAR_HEIGHT
} from '../common/DesignSpec';
import { pushParamPage } from '../common/AppNav';
import { Channel, ChannelRegistry } from '../model/ChannelRegistry';
import { UserOpenParam, VideoCard, VideoOpenParam, emptyVideoCard } from '../model/BiliModels';
import { RecommendService } from '../services/RecommendService';
import { AppPrefs } from '../services/AppPrefs';
import { LibraryService } from '../services/LibraryService';
import { InteractiveService } from '../services/InteractiveService';
import { BiliHttp } from '../services/BiliHttp';
import { VideoCardView } from '../components/VideoCardView';
import { MenuActionItem, MenuTextRow } from '../components/VideoActionMenu';
import { CardMenuBus, CardMenuSpec } from '../common/CardMenuBus';
import { ListFooter, StateView } from '../components/StateView';
import { PlaceholderPanel } from '../components/PlaceholderPanel';
import { ScrollSignal } from '../common/ScrollSignal';
import { componentUtils, uiMaterial } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';

/** 通道 key：只有推荐通道接入了接口，其余仍为占位 */
const CHANNEL_RECOMMEND: string = 'recommend';
/** 双列时的列间距 */
const CARD_GAP: number = 10;
/** 竖屏混排密度：每 N 条推荐插 1 条竖屏视频 */
const VERTICAL_MIX_STEP: number = 4;
/** 长按菜单的入场 / 出场时长（规格 §四：140ms FastOutSlowIn） */
const MENU_ANIM_MS: number = 140;
/** 长按弹出菜单后，抬手补发的 click 在该窗口内一律丢弃（规格 §5.5：900ms） */
const MENU_GUARD_MS: number = 900;
/** 浮层内浮起卡顶端距内容顶的兜底值（规格 §四：130），测量失败时用 */
const MENU_FALLBACK_TOP: number = 130;
/** 菜单总高估算：浮起卡 ~68 + 间距 16 + 菜单栏（图标行 74 + 6 行 ×48 + 上下内边距），用于夹屏幕 */
const MENU_EST_HEIGHT: number = 620;
/** 减推记录（bvid/aid 串，逗号分隔）：AppStorage 里存一份，本页据此过滤 */
const KEY_REDUCED: string = 'muli_reducedVideos';
/** 预加载提前量（单位：行）：可视区滚到「末尾还有这么多行」时就开始取下一页（V2.1.5） */
const PRELOAD_ROWS: number = 6;

/**
 * 首页（推荐页）＝启动默认页。
 *
 * 顶部 List（分区条）由「我的-设置-播放页-List 分区」控制：
 * - 显示 List（默认开）：关闭后整条不渲染；
 * - 跟随界面移动隐藏（默认开）：上滑时分区条随内容一起收起，下滑/回顶立即出现。
 * 分区内容来自设置里的 4 列勾选网格，最多 16 个，顺序恒按注册表顺序。
 *
 * 信息流卡片布局来自「设置-播放器-推荐页-卡片布局」：1×N / 2×N / 自适应，
 * 2 列及以上使用 VideoCardView 的紧凑模式，按行分组塞进 List 保证翻页与刷新行为不变。
 */
@Component
export struct HomePage {
  pathStack: NavPathStack | undefined = undefined;
  scroller: Scroller = new Scroller();
  @Prop topInset: number = 96;
  @Prop breakpoint: string = 'sm';
  @StorageLink('muli_listVisible') listVisible: boolean = true;
  @StorageLink('muli_listFollow') listFollow: boolean = true;
  @StorageLink('muli_partitions') @Watch('onPartitionsChanged') partitionKeys: string = '';
  @StorageLink('muli_cardLayout') cardLayout: number = 1;
  /** 下拉刷新保存前置内容（默认开） */
  @StorageLink('muli_recSaveOnRefresh') recSave: boolean = true;
  /** 下拉刷新数目下标：0 = 10 条，1 = 20 条 */
  @StorageLink('muli_recRefreshCount') @Watch('onFeedPrefChanged') recCountIndex: number = 0;
  /** 推荐流来源 tick（V2.2.1）：设置里切手机端/Web端后广播，回到首页整页重拉 */
  @StorageLink('muli_recFeedTick') @Watch('onFeedPrefChanged') recFeedTick: number = 0;
  /** 竖屏化视频是否混排展示（默认关） */
  @StorageLink('muli_showVertical') @Watch('onFeedPrefChanged') showVertical: boolean = false;
  /** 推荐流是否过滤直播卡（默认关，V2.1.4） */
  @StorageLink(AppPrefs.KEY_REC_HIDE_LIVE) @Watch('onFeedPrefChanged') hideLiveCard: boolean = false;
  /** 点击顶部分区 List 是否全量刷新（默认关，实验性） */
  @StorageLink('muli_listTapRefresh') listTapRefresh: boolean = false;
  /**
   * 长按 / 点「更多」浮层（V2.1.6，设置-快捷操作，默认开）。
   *
   * 关掉后：长按不再弹菜单（只剩点按进播放页），浮层正开着的要立刻收掉 ——
   * 否则用户关掉开关、回到首页，那个浮层还挂在 Index 根 Stack 上。
   */
  @StorageLink(AppPrefs.KEY_QUICK_MENU) @Watch('onQuickMenuChanged') quickMenu: boolean = true;
  @State channels: Array<Channel> = ChannelRegistry.selected(ChannelRegistry.defaultKeys());
  /** 当前通道 key（不用下标，分区集变化时下标会错位） */
  @State channelKey: string = CHANNEL_RECOMMEND;
  @State stripHidden: boolean = false;
  @State stripMaterialOn: boolean = false;
  @State items: Array<VideoCard> = [];
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  @State hasMore: boolean = true;
  // ---------- 卡片长按 / 更多 操作菜单（V2.1.3；V2.1.6 起改由 Index 根层渲染） ----------
  /** 被操作的那条视频（只在菜单展示期间有效，收场动画结束后置 null） */
  @State menuCard: VideoCard | null = null;
  /**
   * 浮起卡顶端的纵向位置（vp）。
   * 浮层现在挂在 Index 的根 Stack（与窗口同源），所以这里必须是**窗口坐标**，不再是页面内坐标。
   */
  @State menuTop: number = MENU_FALLBACK_TOP;
  /** 菜单打开时刻：拦截长按抬手后补发的 click，避免误进播放页 */
  private menuGuardAt: number = 0;
  /** 页面可视高度（vp），根 Stack 的 onAreaChange 写入，用于把菜单夹在屏幕内 */
  private pageH: number = 0;
  /** 下一次请求使用的 fresh_idx */
  private freshIdx: number = 0;
  /** 续页连续失败次数：偶尔一次网络抖动不该把整条信息流判死（V2.1.5） */
  private moreFailures: number = 0;
  /** 预加载去抖：同一次滑动只触发一次 loadMore */
  private preloadArmed: boolean = true;
  private lastOffset: number = 0;
  private stripMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;
  /** 竖屏混排池（来自热门接口，只放真正的竖屏视频）与它的取用游标 */
  private verticalPool: Array<VideoCard> = [];
  private verticalCursor: number = 0;

  aboutToAppear(): void {
    try {
      this.stripMaterialOn = uiMaterial.isImmersiveMaterialSupported();
      if (this.stripMaterialOn) {
        this.stripMaterial = new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR });
      }
    } catch (err) {
      this.stripMaterialOn = false;
    }
    this.refreshChannels();
    this.loadFirstPage();
  }

  aboutToDisappear(): void {
    // 页面要销毁了：把收场定时器清掉，否则回调会打到已经卸载的组件上
    this.closeMenuSilently();
  }

  /** 分区选择变化：重建通道列表，并把当前通道收敛到仍然存在的项 */
  private onPartitionsChanged(): void {
    this.refreshChannels();
  }

  /** 「推荐页长按悬浮弹窗」开关关掉时，正开着的浮层要立刻收掉（V2.1.6） */
  private onQuickMenuChanged(): void {
    if (!this.quickMenu) {
      this.closeMenuSilently();
    }
  }

  /** 推荐流相关设置变化（条数 / 竖屏混排）：立刻按新设置重拉第一页 */
  private onFeedPrefChanged(): void {
    if (!this.isRecommend()) {
      return;
    }
    this.verticalPool = [];
    this.verticalCursor = 0;
    this.freshIdx = 0;
    this.loadFirstPage();
  }

  private refreshChannels(): void {
    this.channels = ChannelRegistry.selected(this.partitionKeys);
    let exists: boolean = false;
    for (let i = 0; i < this.channels.length; i++) {
      if (this.channels[i].key === this.channelKey) {
        exists = true;
        break;
      }
    }
    if (!exists) {
      this.channelKey = this.channels.length > 0 ? this.channels[0].key : CHANNEL_RECOMMEND;
    }
  }

  private isRecommend(): boolean {
    return this.channelKey === CHANNEL_RECOMMEND;
  }

  private currentChannel(): Channel {
    for (let i = 0; i < this.channels.length; i++) {
      if (this.channels[i].key === this.channelKey) {
        return this.channels[i];
      }
    }
    return ChannelRegistry.at(0);
  }

  /** 拉第一页（下拉刷新与首次进入共用） */
  private async loadFirstPage(keepPrevious: boolean = false): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      await this.ensureVerticalPool();
      const cards: Array<VideoCard> = this.mixVertical(this.visible(await RecommendService.load(1,
        AppPrefs.recCount(this.recCountIndex))));
      if (keepPrevious && this.items.length > 0) {
        // 「下拉刷新保存前置内容」：新内容插到前面，旧内容继续留在下面可翻
        const merged: Array<VideoCard> = cards.slice();
        for (let i = 0; i < this.items.length; i++) {
          const old: VideoCard = this.items[i];
          const key: string = old.bvid.length > 0 ? old.bvid : `${old.aid}`;
          let existed: boolean = false;
          for (let j = 0; j < merged.length; j++) {
            const fresh: string = merged[j].bvid.length > 0 ? merged[j].bvid : `${merged[j].aid}`;
            if (fresh === key) {
              existed = true;
              break;
            }
          }
          if (!existed) {
            merged.push(old);
          }
        }
        this.items = merged;
      } else {
        this.items = cards;
      }
      this.freshIdx = 1;
      this.hasMore = cards.length > 0;
      this.moreFailures = 0;
      this.preloadArmed = true;
    } catch (err) {
      this.errorText = err instanceof Error ? err.message : '加载失败，请稍后重试';
      if (this.items.length === 0) {
        this.items = [];
      }
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  /** 竖屏化视频展示开关：关闭时把竖屏视频从推荐流里滤掉；「减推」过的视频一律滤掉 */
  private visible(cards: Array<VideoCard>): Array<VideoCard> {
    const reduced: Array<string> = this.reducedKeys();
    const result: Array<VideoCard> = [];
    for (let i = 0; i < cards.length; i++) {
      if (!this.showVertical && cards[i].vertical) {
        continue;
      }
      if (reduced.length > 0) {
        const key: string = cards[i].bvid.length > 0 ? cards[i].bvid : `${cards[i].aid}`;
        if (reduced.indexOf(key) >= 0) {
          continue;
        }
      }
      result.push(cards[i]);
    }
    return result;
  }

  /** 竖屏混排池：开关关着就当没有；池子用完了再补一批 */
  private async ensureVerticalPool(): Promise<void> {
    if (!this.showVertical) {
      this.verticalPool = [];
      this.verticalCursor = 0;
      return;
    }
    if (this.verticalCursor < this.verticalPool.length) {
      return;
    }
    try {
      this.verticalPool = await RecommendService.loadVerticalPool();
      this.verticalCursor = 0;
    } catch (err) {
      this.verticalPool = [];
      this.verticalCursor = 0;
    }
  }

  private sameCard(a: VideoCard, b: VideoCard): boolean {
    if (a.bvid.length > 0 && b.bvid.length > 0) {
      return a.bvid === b.bvid;
    }
    return a.aid > 0 && a.aid === b.aid;
  }

  private contains(cards: Array<VideoCard>, card: VideoCard): boolean {
    for (let i = 0; i < cards.length; i++) {
      if (this.sameCard(cards[i], card)) {
        return true;
      }
    }
    return false;
  }

  /**
   * 竖屏混排：每 VERTICAL_MIX_STEP 条正常推荐后面插 1 条竖屏视频（同页去重）。
   * 池子取空就停手，不会为了凑数把同一条重复塞进来。
   */
  private mixVertical(cards: Array<VideoCard>): Array<VideoCard> {
    if (!this.showVertical || this.verticalPool.length === 0) {
      return cards;
    }
    const result: Array<VideoCard> = [];
    for (let i = 0; i < cards.length; i++) {
      result.push(cards[i]);
      if ((i + 1) % VERTICAL_MIX_STEP !== 0) {
        continue;
      }
      while (this.verticalCursor < this.verticalPool.length) {
        const candidate: VideoCard = this.verticalPool[this.verticalCursor];
        this.verticalCursor++;
        if (!this.contains(result, candidate) && !this.contains(cards, candidate)) {
          result.push(candidate);
          break;
        }
      }
    }
    return result;
  }

  /** 取某一页（含竖屏混排与过滤），供首屏与续页共用 */
  private async fetchPage(index: number): Promise<Array<VideoCard>> {
    await this.ensureVerticalPool();
    return this.mixVertical(this.visible(await RecommendService.load(index,
      AppPrefs.recCount(this.recCountIndex))));
  }

  /** 把一页卡片按 bvid 去重后追加到列表尾部，返回真正新增的条数 */
  private appendCards(cards: Array<VideoCard>): number {
    const appended: Array<VideoCard> = this.items.slice();
    const known: Map<string, boolean> = new Map<string, boolean>();
    for (let i = 0; i < appended.length; i++) {
      known.set(appended[i].bvid.length > 0 ? appended[i].bvid : `${appended[i].aid}`, true);
    }
    let fresh: number = 0;
    for (let i = 0; i < cards.length; i++) {
      const key: string = cards[i].bvid.length > 0 ? cards[i].bvid : `${cards[i].aid}`;
      if (known.has(key)) {
        continue;
      }
      known.set(key, true);
      appended.push(cards[i]);
      fresh++;
    }
    if (fresh > 0) {
      this.items = appended;
    }
    return fresh;
  }

  /**
   * 续页（V2.1.5）。
   *
   * 两个变化：
   * 1) 由「滑到底才加载」改成「提前预加载」：见 maybePreload，可视区还剩几行时就开始取；
   * 2) 推荐流翻到底不再停住：整页都被去重（说明 fresh_idx 走完了一轮）就回到第 1 页继续循环，
   *    首页因此可以一直往下滑；只有真的连续拿不到内容才显示「没有更多了」。
   */
  private async loadMore(): Promise<void> {
    if (this.loadingMore || this.loading || !this.hasMore) {
      return;
    }
    this.loadingMore = true;
    try {
      let next: number = this.freshIdx + 1;
      let fresh: number = this.appendCards(await this.fetchPage(next));
      if (fresh === 0 && this.freshIdx > 1) {
        // 这一轮已经翻到底：从头再来一轮，内容按去重逻辑继续往后接
        next = 1;
        fresh = this.appendCards(await this.fetchPage(next));
      }
      if (fresh === 0) {
        this.hasMore = false;
      }
      this.freshIdx = next;
      this.moreFailures = 0;
      console.info(`MuLiHome preload page=${next} total=${this.items.length}`);
    } catch (err) {
      // 单页失败不再直接判死：记一次失败，下次滑到底还能再试
      this.moreFailures++;
      if (this.moreFailures >= 3) {
        this.hasMore = false;
      }
    } finally {
      this.loadingMore = false;
      this.preloadArmed = true;
    }
  }

  /**
   * 预加载触发点。
   *
   * List 的第 0 项是顶部留白，所以可视末行的数据下标是 index - 1。
   * 滚到「末尾还剩 PRELOAD_ROWS 行」时就开始取下一页 —— 用户滑到最后一组时，
   * 下一组已经在路上了，不会再出现「停在那里等手动加载」。
   */
  private maybePreload(lastIndex: number): void {
    if (!this.preloadArmed || this.items.length === 0) {
      return;
    }
    if (this.loadingMore || this.loading || !this.hasMore) {
      return;
    }
    const rows: number = Math.ceil(this.items.length / this.columns());
    if (lastIndex >= rows - PRELOAD_ROWS) {
      this.preloadArmed = false;
      this.loadMore();
    }
  }

  private switchChannel(key: string): void {
    if (key === this.channelKey) {
      // 「点击顶部分区 List 全量刷新」（实验性）：点当前分区即重拉第一页，
      // 关闭时保持原行为（点当前分区不做事，避免误触清空滚动位置）。
      if (this.listTapRefresh && key === CHANNEL_RECOMMEND) {
        this.toast('正在刷新当前分区');
        this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
        this.lastOffset = 0;
        this.loadFirstPage();
      }
      return;
    }
    this.channelKey = key;
    // 切通道视为换列表：菜单里那条视频马上就不在当前列表里了，浮层必须收掉
    this.closeMenuSilently();
    // 切通道视为换列表，滚动位置一并复位
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.lastOffset = 0;
    this.fadeStrip(false);
    if (key === CHANNEL_RECOMMEND && !this.loading) {
      // 全量刷新开关关闭时，已有内容就复用（保持原来的「切回来不重拉」行为）
      if (this.items.length === 0 || this.listTapRefresh) {
        this.loadFirstPage();
      }
    }
  }

  // ---------- 分区条收起 / 展开 ----------

  private fadeStrip(hidden: boolean): void {
    if (this.stripHidden === hidden) {
      return;
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.Friction }, () => {
      this.stripHidden = hidden;
    });
  }

  private onListScroll(): void {
    ScrollSignal.report(this.scroller);
    let offset: number = 0;
    try {
      offset = this.scroller.currentOffset().yOffset;
    } catch (err) {
      return;
    }
    if (!this.listVisible || !this.listFollow) {
      this.fadeStrip(false);
      this.lastOffset = offset;
      return;
    }
    const movingUp: boolean = offset > this.lastOffset;
    this.lastOffset = offset;
    if (offset <= 8) {
      this.fadeStrip(false);
      return;
    }
    if (movingUp && offset > CHANNEL_STRIP_HEIGHT) {
      this.fadeStrip(true);
    } else if (!movingUp) {
      this.fadeStrip(false);
    }
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      // 提示失败不影响主流程
    }
  }

  /** 打开视频二级播放页 */
  private openVideo(item: VideoCard): void {
    if (this.pathStack === undefined) {
      this.toast('播放页暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'video', new VideoOpenParam(item.bvid, item.aid, item.cid));
  }

  // ---------- 卡片长按 / 更多 操作菜单（V2.1.3） ----------

  /** 长按防护：菜单刚弹出后的 900ms 内，抬手补发的 click 一律丢弃（否则会直接进播放页） */
  private isMenuGuardActive(): boolean {
    return this.menuGuardAt > 0 && Date.now() - this.menuGuardAt < MENU_GUARD_MS;
  }

  /** 频道切换 / 页面销毁时把浮层收干净，避免残留一个挂在旧数据上的菜单 */
  private closeMenuSilently(): void {
    if (this.menuCard === null) {
      return;
    }
    this.menuCard = null;
    CardMenuBus.hide();
  }

  /**
   * 打开操作菜单。
   *
   * V2.1.6 起浮层由 `Index` 的根 Stack 渲染（只有那一层才盖得住标题栏与底部页签条），
   * 这里只负责：算好锚点（**窗口坐标**）→ 组装动作与文字行 → 交给 CardMenuBus。
   * 入场动画、收场时序、按实测高度收边都在 Index 侧完成。
   */
  private openMenu(card: VideoCard): void {
    this.menuCard = card;
    this.menuTop = this.clampMenuTop(this.measureCardTop(card));
    this.menuGuardAt = Date.now();
    CardMenuBus.show(new CardMenuSpec(card.title, this.menuSubtitle(), card.cover, this.menuTop,
      this.menuActions(card), this.menuRows(card)), () => {
      // 收场动画走完才清数据：动画期间浮层还要靠它渲染
      this.menuCard = null;
    });
  }

  /** 卡片节点的稳定 id（测量用；bvid 为空时退回 aid） */
  private cardNodeId(card: VideoCard): string {
    return `muli_card_${card.bvid.length > 0 ? card.bvid : card.aid}`;
  }

  /**
   * 卡片顶端在**窗口坐标系**里的 y（vp）；测不到返回 -1，由 clampMenuTop 走兜底。
   *
   * V2.1.6 起浮层挂在 Index 的根 Stack 上，那一层与窗口同源，
   * 所以这里直接用 windowOffset.y，不再减根 Stack 的偏移（之前减一次是给页内浮层用的）。
   */
  private measureCardTop(card: VideoCard): number {
    try {
      const cardRect = componentUtils.getRectangleById(this.cardNodeId(card));
      const cardY: number = this.getUIContext().px2vp(cardRect.windowOffset.y);
      if (cardY >= 0) {
        return cardY;
      }
    } catch (err) {
      console.warn(`MuLiHome measure card failed: ${String(err)}`);
    }
    return -1;
  }

  /** 浮起卡顶端的纵向位置：贴着卡片，但保证整块（估算总高）不越出屏幕上下边 */
  private clampMenuTop(anchorY: number): number {
    const cardTop: number = anchorY > 0 ? anchorY - 8 : MENU_FALLBACK_TOP;
    const bottomLimit: number = this.windowHeight() - MENU_EST_HEIGHT - 12;
    // 上边界让出标题栏 + 分区条（浮起卡不钻到标题栏底下，遮罩已经把它盖住了）
    const headroom: number = this.topInset + (this.listVisible ? CHANNEL_STRIP_HEIGHT : 0);
    const minTop: number = headroom > 0 ? headroom + 8 : 12;
    if (bottomLimit <= minTop) {
      return minTop;
    }
    return Math.max(minTop, Math.min(cardTop, bottomLimit));
  }

  /** 页面可视高度（vp）：由根 Stack 的 onAreaChange 记下来，没测到就用默认值兜底 */
  private pageHeight(): number {
    return this.pageH > 0 ? this.pageH : 800;
  }

  /** 窗口高度（vp）：根 Stack 从标题栏下沿开始，加上 topInset 才是整屏 */
  private windowHeight(): number {
    return this.pageHeight() + Math.max(0, this.topInset);
  }

  /** 关闭菜单：交给 Index 播收场动画，动画结束后它会回调 openMenu 里登记的清理 */
  private closeMenu(): void {
    if (this.menuCard === null) {
      return;
    }
    CardMenuBus.dismiss();
  }

  private menuTarget(): VideoCard {
    return this.menuCard === null ? emptyVideoCard() : this.menuCard;
  }

  /** 浮起卡副标题：「播放量 · UP 主」，两部分都空时返回空串（整行不渲染） */
  private menuSubtitle(): string {
    const card: VideoCard = this.menuTarget();
    if (card.viewText.length > 0 && card.author.length > 0) {
      return `${card.viewText} · ${card.author}`;
    }
    if (card.viewText.length > 0) {
      return card.viewText;
    }
    return card.author;
  }

  private videoUrl(card: VideoCard): string {
    return card.bvid.length > 0 ? `https://www.bilibili.com/video/${card.bvid}` : '';
  }

  /** 上排三个等宽图标项 */
  private menuActions(card: VideoCard): Array<MenuActionItem> {
    const actions: Array<MenuActionItem> = [];
    actions.push(new MenuActionItem('分享', $r('sys.symbol.share'), () => {
      this.shareVideo(card);
    }));
    actions.push(new MenuActionItem('稍后再看', $r('sys.symbol.clock'), () => {
      this.addToView(card);
    }));
    actions.push(new MenuActionItem('缓存', $r('sys.symbol.inbox'), () => {
      // 缓存需要下载器 + 分片合并，本期明确占位
      this.toast('缓存功能待接入');
    }));
    return actions;
  }

  /** 下排文字行：分组靠 MenuTextRow 的 divider 在下一组第一行上方画线 */
  private menuRows(card: VideoCard): Array<MenuTextRow> {
    const rows: Array<MenuTextRow> = [];
    rows.push(new MenuTextRow('下载封面', $r('sys.symbol.picture'), () => {
      this.saveCover(card);
    }));
    rows.push(new MenuTextRow('复制BV号', $r('sys.symbol.link'), () => {
      this.copyText(card.bvid, 'BV 号已复制');
    }));
    rows.push(new MenuTextRow('访问UP主', $r('sys.symbol.person_crop_circle_fill_1'), () => {
      this.openAuthor(card);
    }));
    rows.push(new MenuTextRow('减推此视频', $r('sys.symbol.hand_thumbsdown'), () => {
      this.reduceVideo(card);
    }, false, true));
    rows.push(new MenuTextRow('举报此视频', $r('sys.symbol.exclamationmark_circle'), () => {
      this.reportVideo(card);
    }));
    rows.push(new MenuTextRow('拉黑此UP主', $r('sys.symbol.lock'), () => {
      this.confirmBlock(card);
    }, true, true));
    return rows;
  }

  /** 分享：系统分享面板；调不起来就退化为复制链接 */
  private async shareVideo(card: VideoCard): Promise<void> {
    const title: string = card.title.length > 0 ? card.title : 'bilibili 视频';
    const url: string = this.videoUrl(card);
    const content: string = url.length > 0 ? `${title} ${url}` : title;
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: title,
        content: content
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await controller.show(context, {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`MuLiHome share failed: ${String(err)}`);
      this.copyText(url.length > 0 ? url : title, '链接已复制，可粘贴分享');
    }
  }

  /** 稍后再看 */
  private async addToView(card: VideoCard): Promise<void> {
    try {
      await LibraryService.addToView(card.aid);
      this.toast('已加入稍后再看');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加入稍后再看失败');
    }
  }

  /** 复制文本（BV 号 / 分享兜底共用） */
  private copyText(text: string, okTip: string): void {
    if (text.length === 0) {
      this.toast('没有可复制的内容');
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.toast(okTip);
      }).catch(() => {
        this.toast('复制失败');
      });
    } catch (err) {
      this.toast('复制失败');
    }
  }

  /** 访问 UP 主主页 */
  private openAuthor(card: VideoCard): void {
    if (card.authorMid <= 0) {
      this.toast('UP 主信息缺失');
      return;
    }
    if (this.pathStack === undefined) {
      this.toast('用户主页暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'user', new UserOpenParam(card.authorMid));
  }

  /**
   * 下载封面：http 取字节 → cacheDir 临时文件 → 系统保存面板（免权限）→ 拷到用户选的位置。
   *
   * 任一步失败都只 toast，不抛到界面层；用户取消保存面板视为正常结束（不提示失败）。
   */
  private async saveCover(card: VideoCard): Promise<void> {
    if (card.cover.length === 0) {
      this.toast('没有可下载的封面');
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const tempPath: string = `${context.cacheDir}/muli_cover_${Date.now()}.jpg`;
    try {
      // 1) 取封面字节（b 站图床会校验 Referer，缺了返回 403）
      const request: http.HttpRequest = http.createHttp();
      try {
        const response: http.HttpResponse = await request.request(card.cover, {
          method: http.RequestMethod.GET,
          header: {
            'User-Agent': BiliHttp.UA,
            'Referer': 'https://www.bilibili.com/'
          },
          connectTimeout: 10000,
          readTimeout: 20000,
          expectDataType: http.HttpDataType.ARRAY_BUFFER
        });
        if (response.responseCode !== 200) {
          throw new Error(`封面下载失败（HTTP ${response.responseCode}）`);
        }
        const bytes: ArrayBuffer = response.result as ArrayBuffer;
        if (bytes === undefined || bytes.byteLength === 0) {
          throw new Error('封面内容为空');
        }
        // 2) 落到 cacheDir 临时文件
        const temp: fileIo.File = fileIo.openSync(tempPath,
          fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        try {
          fileIo.writeSync(temp.fd, bytes);
        } finally {
          fileIo.closeSync(temp);
        }
      } finally {
        request.destroy();
      }

      // 3) 系统保存面板：用户选目录 + 文件名，免存储权限
      const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`muli_cover_${card.aid > 0 ? card.aid : Date.now()}.jpg`];
      const uris: Array<string> = await viewPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      // 4) 临时文件 → 目标 uri
      const source: fileIo.File = fileIo.openSync(tempPath, fileIo.OpenMode.READ_ONLY);
      const target: fileIo.File = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.copyFileSync(source.fd, target.fd);
      } finally {
        fileIo.closeSync(source);
        fileIo.closeSync(target);
      }
      this.toast('封面已保存');
    } catch (err) {
      console.warn(`MuLiHome saveCover failed: ${String(err)}`);
      this.toast(err instanceof Error ? err.message : '封面保存失败');
    } finally {
      // 5) 无论成败（含用户取消后提前 return）都清临时文件，避免 cacheDir 越攒越大。
      //    取消时 catch 不会走，所以清理必须放 finally 而不是 catch 里。
      try {
        if (fileIo.accessSync(tempPath)) {
          fileIo.unlinkSync(tempPath);
        }
      } catch (err) {
        console.warn(`MuLiHome saveCover cleanup skipped: ${String(err)}`);
      }
    }
  }

  /** 减推此视频：从当前列表移除，并在 AppStorage 里记下，刷新后也不再出现 */
  private reduceVideo(card: VideoCard): void {
    const key: string = card.bvid.length > 0 ? card.bvid : `${card.aid}`;
    if (key.length > 0) {
      const all: Array<string> = this.reducedKeys();
      if (all.indexOf(key) < 0) {
        all.push(key);
        AppStorage.setOrCreate(KEY_REDUCED, all.join(','));
      }
    }
    const rest: Array<VideoCard> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (!this.sameCard(this.items[i], card)) {
        rest.push(this.items[i]);
      }
    }
    this.items = rest;
    this.toast('已减少这类推荐');
  }

  private reducedKeys(): Array<string> {
    const raw: string = AppStorage.get<string>(KEY_REDUCED) ?? '';
    if (raw.length === 0) {
      return [];
    }
    return raw.split(',');
  }

  /** 举报：拉起系统浏览器打开 b 站举报页 */
  private reportVideo(card: VideoCard): void {
    if (card.aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    const url: string = `https://www.bilibili.com/blackboard/report.html?aid=${card.aid}`;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      context.openLink(url, { appLinkingOnly: false }).catch((err: Object) => {
        console.warn(`MuLiHome report failed: ${String(err)}`);
        this.toast('打开举报页失败');
      });
    } catch (err) {
      this.toast('打开举报页失败');
    }
  }

  /** 拉黑 UP 主：二次确认 → 调接口 → 成功后把该 UP 的卡片全部移除 */
  private confirmBlock(card: VideoCard): void {
    if (card.authorMid <= 0) {
      this.toast('UP 主信息缺失');
      return;
    }
    const author: string = card.author.length > 0 ? card.author : `UID ${card.authorMid}`;
    this.getUIContext().showAlertDialog({
      title: '拉黑此 UP 主',
      message: `拉黑后，${author} 的视频将不再出现在推荐里。`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '拉黑',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.doBlockUser(card);
        }
      }
    });
  }

  private async doBlockUser(card: VideoCard): Promise<void> {
    try {
      await InteractiveService.blockUser(card.authorMid);
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '拉黑失败');
      return;
    }
    const rest: Array<VideoCard> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].authorMid !== card.authorMid) {
        rest.push(this.items[i]);
      }
    }
    this.items = rest;
    this.toast('已拉黑');
  }

  // ---------- 卡片布局 ----------

  /** 当前列数：1×N = 1 列，2×N = 2 列，自适应在宽屏给 4 列、窄屏按 2 列 */
  private columns(): number {
    if (this.cardLayout === 0) {
      return 1;
    }
    if (this.cardLayout === 2) {
      return this.breakpoint === 'lg' ? 4 : 2;
    }
    return 2;
  }

  /** 按列数分组，List 里一行渲染一条 ListItem */
  private rows(): Array<Array<VideoCard>> {
    const cols: number = this.columns();
    const result: Array<Array<VideoCard>> = [];
    for (let i = 0; i < this.items.length; i += cols) {
      const row: Array<VideoCard> = [];
      const end: number = Math.min(i + cols, this.items.length);
      for (let j = i; j < end; j++) {
        row.push(this.items[j]);
      }
      result.push(row);
    }
    return result;
  }

  /** 末行补位：保证最后一行卡片宽度与上面一致，不被 layoutWeight 拉满 */
  private fillers(count: number): Array<number> {
    const result: Array<number> = [];
    for (let i = 0; i < count; i++) {
      result.push(i);
    }
    return result;
  }

  @Builder
  channelChip(item: Channel) {
    Text(item.label)
      .fontSize(15)
      .fontWeight(this.channelKey === item.key ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.channelKey === item.key ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .backgroundColor(this.channelKey === item.key ? $r('app.color.brand_tint') : Color.Transparent)
      .borderRadius(16)
      .onClick(() => {
        this.switchChannel(item.key);
      })
  }

  @Builder
  channelStrip() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.channels, (item: Channel) => {
          this.channelChip(item);
        }, (item: Channel) => item.key)
      }
      .height(CHANNEL_STRIP_HEIGHT)
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .height(CHANNEL_STRIP_HEIGHT)
  }

  /** 顶部留白：让首条内容从分区条下方开始滚动 */
  @Builder
  listHeader() {
    Row()
      .width('100%')
      .height(this.topInset + (this.listVisible ? CHANNEL_STRIP_HEIGHT : 0))
  }

  @Builder
  cardCell(card: VideoCard) {
    Column() {
      VideoCardView({
        card: card,
        compact: this.columns() > 1,
        onCardTap: (item: VideoCard) => {
          // 长按抬起会补发一次 click：菜单刚弹出的 900ms 内一律丢弃，避免误进播放页
          if (this.isMenuGuardActive()) {
            return;
          }
          this.openVideo(item);
        },
        onMoreTap: (item: VideoCard) => {
          if (!this.quickMenu) {
            return;
          }
          this.openMenu(item);
        },
        onCardLongPress: (item: VideoCard) => {
          if (!this.quickMenu) {
            return;
          }
          this.openMenu(item);
        }
      })
    }
    // 测量锚点：菜单根据它把浮起卡贴到这张卡片旁边
    .id(this.cardNodeId(card))
    .layoutWeight(1)
  }

  @Builder
  feedRows() {
    ForEach(this.rows(), (row: Array<VideoCard>, rowIndex: number) => {
      ListItem() {
        Row({ space: CARD_GAP }) {
          ForEach(row, (card: VideoCard, colIndex: number) => {
            this.cardCell(card);
          }, (card: VideoCard, colIndex: number) => `${rowIndex}-${colIndex}-${card.bvid}-${card.aid}`)

          if (row.length < this.columns()) {
            ForEach(this.fillers(this.columns() - row.length), (item: number) => {
              Column().layoutWeight(1)
            }, (item: number) => `fill-${rowIndex}-${item}`)
          }
        }
        .width('100%')
        .padding(this.columns() > 1
          ? { left: PAGE_PADDING, right: PAGE_PADDING }
          : { left: 0, right: 0 })
        .alignItems(VerticalAlign.Top)
      }
    }, (row: Array<VideoCard>, rowIndex: number) =>
    `row-${rowIndex}-${row.length}-${row.length > 0 ? row[0].bvid : ''}`)
  }

  @Builder
  recommendList() {
    List({ scroller: this.scroller }) {
      ListItem() {
        this.listHeader()
      }

      if (this.loading && this.items.length === 0) {
        ListItem() {
          StateView({ kind: 'loading', message: '正在为你推荐' })
        }
      } else if (this.errorText.length > 0 && this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'error',
            message: this.errorText,
            hint: '检查网络后重试，或稍后再来',
            onRetry: () => {
              this.loadFirstPage();
            }
          })
        }
      } else if (this.items.length === 0) {
        ListItem() {
          StateView({ kind: 'empty', message: '暂时没有推荐内容', hint: '下拉刷新试试' })
        }
      } else {
        this.feedRows()

        if (this.loadingMore) {
          ListItem() {
            ListFooter({ text: '正在加载更多' })
          }
        } else if (!this.hasMore) {
          ListItem() {
            ListFooter({ text: '没有更多了', showProgress: false })
          }
        }
      }

      ListItem() {
        Row()
          .width('100%')
          .height(this.breakpoint === 'lg' ? BOTTOM_PAD_LG : BOTTOM_PAD_PHONE)
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onScroll(() => {
      this.onListScroll();
    })
    // 预加载：可视末行进入「末尾倒数 PRELOAD_ROWS 行」就开始取下一页（V2.1.5）
    .onScrollIndex((_start: number, end: number, _center: number) => {
      this.maybePreload(end);
    })
    // 多缓存几屏：预加载回来的内容直接就在渲染池里，滑下去不会先白一下
    .cachedCount(4)
    .onReachEnd(() => {
      this.loadMore();
    })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.isRecommend()) {
        Refresh({ refreshing: $$this.refreshing }) {
          this.recommendList()
        }
        .width('100%')
        .height('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          const keep: boolean = this.recSave && this.items.length > 0;
          this.hasMore = true;
          this.freshIdx = 0;
          this.stripHidden = false;
          // 关闭「保存前置内容」时先清空，刷新期间列表回到空态（与原行为一致）
          if (!keep) {
            this.items = [];
          }
          this.loadFirstPage(keep);
        })
      } else {
        Scroll(this.scroller) {
          Column() {
            this.listHeader()
            PlaceholderPanel({
              title: `${this.currentChannel().label} · 内容区`,
              note: this.currentChannel().note,
              icon: $r('sys.symbol.house'),
              panelHeight: 460
            })
            Row()
              .width('100%')
              .height(this.breakpoint === 'lg' ? BOTTOM_PAD_LG : BOTTOM_PAD_PHONE)
          }
          .width('100%')
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScroll(() => {
          this.onListScroll();
        })
      }

      // 分区条：贴在标题栏下沿，材质与标题栏同源；上滑时整条淡出上移
      if (this.listVisible) {
        Column() {
          this.channelStrip()
        }
        .width('100%')
        .margin({ top: this.topInset })
        .translate({ y: this.stripHidden ? -CHANNEL_STRIP_HEIGHT : 0 })
        .opacity(this.stripHidden ? 0 : 1)
        .backgroundColor(this.stripMaterialOn ? Color.Transparent : $r('app.color.bg_page'))
        .backgroundBlurStyle(this.stripMaterialOn ? BlurStyle.NONE : BlurStyle.COMPONENT_ULTRA_THIN)
        .systemMaterial(this.stripMaterial)
      }

      // 长按 / 更多 浮起菜单已上移到 Index 的根 Stack 渲染（V2.1.6）：
      // 只有那一层能盖住标题栏与底部页签条，页签内容里的浮层做不到。
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, area: Area) => {
      // 记下页面可视高度，菜单据此夹在屏幕内
      const height: number = Number(area.height);
      if (height > 0) {
        this.pageH = height;
      }
    })
  }
}
