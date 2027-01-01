import { BOTTOM_PAD_LG, BOTTOM_PAD_PHONE, PAGE_PADDING } from '../common/DesignSpec';
import { pushParamPage } from '../common/AppNav';
import { DynamicCard, DynamicPageData, QuickUp, UserOpenParam, VideoCard, VideoOpenParam } from '../model/BiliModels';
import { AuthService } from '../services/AuthService';
import { AppPrefs } from '../services/AppPrefs';
import { DynamicService } from '../services/DynamicService';
import { DynamicCardView } from '../components/DynamicCardView';
import { DynamicDetailParam } from './DynamicDetailPage';
import { QuickUpCell } from '../components/QuickUpCell';
import { ListFooter, StateView } from '../components/StateView';
import { ScrollSignal } from '../common/ScrollSignal';
import { pasteboard } from '@kit.BasicServicesKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/**
 * 单个 UP 的动态首页缓存（按 mid 分桶）。
 *
 * 以前只有一份 `upItems`，切换 UP 时先把上一份当成新的用 —— 表现就是
 * 「点 B 头像，下方还是 A 的动态，必须下拉刷新一次才对」。按 mid 分开存之后
 * 既修掉这个错乱，来回切换也不用重复请求。
 */
class UpPageCache {
  items: Array<DynamicCard> = [];
  offset: string = '';
  hasMore: boolean = true;

  constructor(items: Array<DynamicCard>, offset: string, hasMore: boolean) {
    this.items = items;
    this.offset = offset;
    this.hasMore = hasMore;
  }
}

/**
 * 动态页（页签二）：关注 UP 主动态流。
 *
 * V2.1.2 改版要点：
 *  1. 顶部新增「快捷 UP 主」行，可左右滑动，一行或两行（设置 → 播放 → 动态 → 快捷入口行数）。
 *     点某个头像即只看该 UP 的动态，再点一次或点首位的「综合」恢复默认混排。
 *  2. 视频动态的封面卡放大，统计数字压进封面底边，操作按钮移到卡外单独一行。
 *
 * V2.1.3 改版要点（快捷入口）：
 *  1. 取消「每行 4 个」的列数上限：横向 Scroll 里可一直往右滑，一次最多拉 40 个 UP 主。
 *  2. 两行模式下「全部」独占第一列，其下方用下一个 UP 头像补齐，不再留空。
 *     每列头像数仍由行数决定（1 行 = 每列 1 个，2 行 = 每列 2 个）。
 *  3. 切换筛选后下方内容立刻跟随：每个 UP 的动态单独缓存（按 mid 分桶）。
 *  4. 切换不再卡：头像单元拆成独立组件，选中态走 @Provide/@Consume，
 *     ForEach 的 key 不再带 activeMid —— 以前点一次头像要销毁重建整行最多 40 个节点。
 *
 * 该接口未登录恒返回 -101，因此未登录时不发请求，直接给登录引导；
 * 登录成功后由 AppStorage 的 loginTick 信号触发重载（登录页在别的路由，无法直接回调）。
 */
@Component
export struct DynamicPage {
  pathStack: NavPathStack | undefined = undefined;
  scroller: Scroller = new Scroller();
  @Prop topInset: number = 96;
  @Prop breakpoint: string = 'sm';
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  @StorageLink(AppPrefs.KEY_DYN_QUICK_ROWS) @Watch('onQuickRowsChanged') quickRowMode: number = 0;
  @State items: Array<DynamicCard> = [];
  @State quickUps: Array<QuickUp> = [];
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  @State needLogin: boolean = false;
  @State hasMore: boolean = true;
  /**
   * 当前只看哪个 UP 的动态；0 表示默认混排。
   *
   * 用 @Provide 而不是 @State：头像单元组件里用 @Consume 直连这个值，
   * 选中态才能在 ForEach 复用旧节点的前提下单独刷新（见 QuickUpCell 注释）。
   */
  @Provide('dynQuickActiveMid') activeMid: number = 0;
  /** 翻页游标（接口给的 data.offset；不能叫 offset，会与 CustomComponent 的同名属性冲突） */
  private nextOffset: string = '';
  /** 混排列表缓存：切到单个 UP 再切回来不必重新请求 */
  private mixedItems: Array<DynamicCard> = [];
  private mixedOffset: string = '';
  private mixedHasMore: boolean = true;
  /** 单个 UP 的列表缓存，按 mid 分开存（混用是「切换后内容不跟随」的根因） */
  private upCache: Map<number, UpPageCache> = new Map();
  /** 快捷头像是否已按当前上限拉过一轮（行数变更时不再重复请求） */
  private quickFetched: boolean = false;
  private quickFetching: boolean = false;

  aboutToAppear(): void {
    this.loadFirstPage();
  }

  private onLoginTick(): void {
    this.resetAll();
    this.loadFirstPage();
  }

  private onQuickRowsChanged(): void {
    // 行数变多时尽量用现有动态补足头像，避免空位
    this.ensureQuickUps();
  }

  private resetAll(): void {
    this.items = [];
    this.nextOffset = '';
    this.hasMore = true;
    this.activeMid = 0;
    this.mixedItems = [];
    this.mixedOffset = '';
    this.mixedHasMore = true;
    this.upCache.clear();
    this.quickFetched = false;
  }

  /** 快捷头像单次拉取上限（行数只决定每列叠几个，不再决定列数） */
  private fetchLimit(): number {
    return AppPrefs.dynQuickFetchLimit();
  }

  private rows(): number {
    return this.quickRowMode === 1 ? 2 : 1;
  }

  private async loadFirstPage(): Promise<void> {
    if (this.loading) {
      return;
    }
    if (!AuthService.isLogin()) {
      this.needLogin = true;
      this.items = [];
      this.quickUps = [];
      this.refreshing = false;
      return;
    }
    this.needLogin = false;
    this.loading = true;
    this.errorText = '';
    try {
      const page: DynamicPageData = await DynamicService.loadPage('');
      this.items = page.cards;
      this.nextOffset = page.offset;
      this.hasMore = page.hasMore;
      this.mixedItems = page.cards;
      this.mixedOffset = page.offset;
      this.mixedHasMore = page.hasMore;
      await this.loadQuickUps(page.cards);
    } catch (err) {
      const message: string = err instanceof Error ? err.message : '加载失败，请稍后重试';
      if (message.indexOf('未登录') >= 0) {
        this.needLogin = true;
      } else {
        this.errorText = message;
      }
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  /** 快捷 UP 行：优先 /dynamic/uplist，不足上限的部分用已加载动态里的作者去重补足 */
  private async loadQuickUps(cards: Array<DynamicCard>): Promise<void> {
    if (this.quickFetching) {
      return;
    }
    this.quickFetching = true;
    try {
      const want: number = this.fetchLimit();
      const ups: Array<QuickUp> = await DynamicService.quickUps(want);
      if (ups.length < want) {
        const fallback: Array<QuickUp> = DynamicService.quickUpsFromCards(cards, want);
        for (let i = 0; i < fallback.length && ups.length < want; i++) {
          let exists: boolean = false;
          for (let j = 0; j < ups.length; j++) {
            if (ups[j].mid === fallback[i].mid) {
              exists = true;
              break;
            }
          }
          if (!exists) {
            ups.push(fallback[i]);
          }
        }
      }
      this.quickUps = ups;
      this.quickFetched = true;
    } finally {
      this.quickFetching = false;
    }
  }

  private ensureQuickUps(): void {
    if (this.needLogin || this.quickFetched || this.quickFetching) {
      return;
    }
    this.loadQuickUps(this.mixedItems);
  }

  private async loadMore(): Promise<void> {
    if (this.loadingMore || this.loading || !this.hasMore || this.needLogin || this.nextOffset.length === 0) {
      return;
    }
    this.loadingMore = true;
    const filtering: boolean = this.activeMid > 0;
    try {
      const page: DynamicPageData = filtering
        ? await DynamicService.loadSpacePage(this.activeMid, this.nextOffset)
        : await DynamicService.loadPage(this.nextOffset);
      const appended: Array<DynamicCard> = this.appendUnique(this.items, page.cards);
      this.items = appended;
      if (page.offset.length > 0) {
        this.nextOffset = page.offset;
      }
      this.hasMore = page.hasMore && page.cards.length > 0;
      if (filtering) {
        this.saveUpCache(this.activeMid, appended, this.nextOffset, this.hasMore);
      } else {
        this.mixedItems = appended;
        this.mixedOffset = this.nextOffset;
        this.mixedHasMore = this.hasMore;
        // 翻页后可能出现新作者：uplist 给不满上限时继续补足快捷头像
        this.mergeQuickUpsFromCards();
      }
    } catch (err) {
      this.hasMore = false;
    } finally {
      this.loadingMore = false;
    }
  }

  /** 用已加载动态里的作者补足快捷头像（不改动已有顺序，只追加缺的） */
  private mergeQuickUpsFromCards(): void {
    const want: number = this.fetchLimit();
    if (this.quickUps.length >= want) {
      return;
    }
    const fallback: Array<QuickUp> = DynamicService.quickUpsFromCards(this.items, want);
    const next: Array<QuickUp> = this.quickUps.slice();
    for (let i = 0; i < fallback.length && next.length < want; i++) {
      let exists: boolean = false;
      for (let j = 0; j < next.length; j++) {
        if (next[j].mid === fallback[i].mid) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        next.push(fallback[i]);
      }
    }
    if (next.length > this.quickUps.length) {
      this.quickUps = next;
    }
  }

  private appendUnique(base: Array<DynamicCard>, more: Array<DynamicCard>): Array<DynamicCard> {
    const appended: Array<DynamicCard> = base.slice();
    for (let i = 0; i < more.length; i++) {
      let duplicated: boolean = false;
      for (let j = 0; j < appended.length; j++) {
        if (appended[j].id === more[i].id) {
          duplicated = true;
          break;
        }
      }
      if (!duplicated) {
        appended.push(more[i]);
      }
    }
    return appended;
  }

  /** 点快捷头像：只看该 UP；再点一次恢复混排 */
  private async pickUp(mid: number): Promise<void> {
    const target: number = this.activeMid === mid ? 0 : mid;
    if (target === this.activeMid) {
      return;
    }
    // 先把当前列表存回它自己的缓存槽，切回来才能秒开
    this.stashCurrent();
    this.activeMid = target;
    if (target === 0) {
      if (this.mixedItems.length > 0) {
        this.items = this.mixedItems;
        this.nextOffset = this.mixedOffset;
        this.hasMore = this.mixedHasMore;
        this.errorText = '';
        this.scrollToTopSoon();
        return;
      }
      this.items = [];
      this.nextOffset = '';
      this.hasMore = true;
      await this.loadFirstPage();
      this.scrollToTopSoon();
      return;
    }
    // 关键：缓存按 mid 取，不能拿「上一个看过的 UP」的列表顶上
    const cached: UpPageCache | undefined = this.upCache.get(target);
    if (cached !== undefined && cached.items.length > 0) {
      this.items = cached.items;
      this.nextOffset = cached.offset;
      this.hasMore = cached.hasMore;
      this.errorText = '';
      this.scrollToTopSoon();
      return;
    }
    await this.loadFiltered(target);
    this.scrollToTopSoon();
  }

  /** 把当前列表存回它所属的缓存槽（混排 / 某个 UP） */
  private stashCurrent(): void {
    // 空列表 / 出错时不覆盖缓存：下拉失败一次不该把本来正常的缓存清空
    if (this.items.length === 0) {
      return;
    }
    if (this.activeMid === 0) {
      this.mixedItems = this.items;
      this.mixedOffset = this.nextOffset;
      this.mixedHasMore = this.hasMore;
      return;
    }
    this.saveUpCache(this.activeMid, this.items, this.nextOffset, this.hasMore);
  }

  private saveUpCache(mid: number, items: Array<DynamicCard>, offset: string, hasMore: boolean): void {
    if (mid <= 0) {
      return;
    }
    this.upCache.set(mid, new UpPageCache(items, offset, hasMore));
  }

  /**
   * 切完筛选把列表带回顶部。
   *
   * 延后一拍再滚：状态刚改完时 List 还在用旧内容量高度，立刻滚会被下一次布局吃掉，
   * 表现就是「头像选中了，下方看着还停在原来的位置」。
   */
  private scrollToTopSoon(): void {
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Top);
    }, 30);
  }

  private async loadFiltered(mid: number): Promise<void> {
    this.items = [];
    this.nextOffset = '';
    this.hasMore = true;
    this.loading = true;
    this.errorText = '';
    try {
      const page: DynamicPageData = await DynamicService.loadSpacePage(mid, '');
      // 不管用户有没有切走，结果都先存进它自己的槽
      this.saveUpCache(mid, page.cards, page.offset, page.hasMore);
      if (this.activeMid !== mid) {
        return;
      }
      this.items = page.cards;
      this.nextOffset = page.offset;
      this.hasMore = page.hasMore;
    } catch (err) {
      if (this.activeMid === mid) {
        this.errorText = err instanceof Error ? err.message : '加载该 UP 的动态失败';
      }
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private openLogin(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pushPathByName('login', '');
    }
  }

  private openUser(mid: number): void {
    if (this.pathStack !== undefined && mid > 0) {
      pushParamPage(this.pathStack, 'user', new UserOpenParam(mid));
    }
  }

  private openVideo(video: VideoCard, focusComment: boolean): void {
    if (this.pathStack === undefined) {
      return;
    }
    const param: VideoOpenParam = new VideoOpenParam(video.bvid, video.aid, video.cid);
    param.focusComment = focusComment;
    pushParamPage(this.pathStack, 'video', param);
  }

  /** 点赞：先乐观更新，失败回滚并提示（未登录直接引导登录） */
  private async toggleLike(card: DynamicCard): Promise<void> {
    if (!AuthService.isLogin()) {
      this.toast('请先登录后再点赞');
      return;
    }
    const next: boolean = !card.liked;
    this.setLiked(card.id, next);
    try {
      await DynamicService.setLike(card.id, next);
    } catch (err) {
      this.setLiked(card.id, !next);
      this.toast(err instanceof Error ? err.message : '点赞失败');
    }
  }

  /** 就地更新点赞态。ForEach 的键里带了点赞态，因此改完必须换数组引用触发重建 */
  private setLiked(id: string, liked: boolean): void {
    const next: Array<DynamicCard> = this.items.slice();
    for (let i = 0; i < next.length; i++) {
      if (next[i].id === id) {
        next[i].liked = liked;
        break;
      }
    }
    this.items = next;
    if (this.activeMid === 0) {
      this.mixedItems = next;
    } else {
      this.saveUpCache(this.activeMid, next, this.nextOffset, this.hasMore);
    }
  }

  private onComment(card: DynamicCard): void {
    if (card.kind === 'video' && card.video !== null) {
      this.openVideo(card.video as VideoCard, true);
      return;
    }
    this.toast('这条动态还没有接入评论区');
  }

  private onForward(card: DynamicCard): void {
    // 个人动态发布页尚未接入，先占位说明，避免误以为没响应
    this.toast('转发到我的动态：发布页尚未接入，先占位');
  }

  private onShare(card: DynamicCard): void {
    if (card.kind === 'video' && card.video !== null) {
      const video: VideoCard = card.video as VideoCard;
      const title: string = video.title.length > 0 ? video.title : `${card.authorName}的投稿`;
      const url: string = video.bvid.length > 0 ? `https://www.bilibili.com/video/${video.bvid}` : '';
      this.share(title, url);
      return;
    }
    this.share(`${card.authorName}的动态`, `https://t.bilibili.com/${card.id}`);
  }

  /** 优先系统分享面板；面板调不起来时退化为「复制链接」，保证按钮总有反馈 */
  private async share(title: string, url: string): Promise<void> {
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
      console.warn(`MuLiDynamic share failed: ${String(err)}`);
      this.copyLink(url.length > 0 ? url : title);
    }
  }

  private copyLink(text: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.toast('链接已复制，可粘贴分享');
      }).catch(() => {
        this.toast('复制失败，请手动分享');
      });
    } catch (err) {
      this.toast('复制失败，请手动分享');
    }
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      // 提示失败不影响主流程
    }
  }

  private activeUpName(): string {
    for (let i = 0; i < this.quickUps.length; i++) {
      if (this.quickUps[i].mid === this.activeMid) {
        return this.quickUps[i].name;
      }
    }
    return '';
  }

  @Builder
  loginGuide() {
    Column({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
        .fontSize(44)
        .fontColor([$r('app.color.text_tertiary')])
      Text('登录后查看动态')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text('关注的人发布了什么，登录沐哩即可同步')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .textAlign(TextAlign.Center)
        .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2 })
      Row() {
        Text('扫码登录')
          .fontSize(14)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 26, right: 26, top: 9, bottom: 9 })
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(19)
      }
      .margin({ top: 6 })
      .onClick(() => {
        this.openLogin();
      })
    }
    .width('100%')
    .padding({ top: 90, bottom: 80 })
    .justifyContent(FlexAlign.Center)
  }

  /** 首位「综合」入口：恢复默认混排（头像本体在 QuickUpCell 里，mid 传 0） */
  @Builder
  mixedCell() {
    QuickUpCell({
      mid: 0,
      name: '综合',
      face: '',
      hasUpdate: false,
      onPick: () => {
        this.pickUp(0);
      }
    })
  }

  /** 单个 UP 头像（头像本体在 QuickUpCell，这里只负责绑回调） */
  @Builder
  upCell(up: QuickUp) {
    QuickUpCell({
      mid: up.mid,
      name: up.name,
      face: up.face,
      hasUpdate: up.hasUpdate,
      onPick: () => {
        this.pickUp(up.mid);
      },
      onOpen: () => {
        this.openUser(up.mid);
      }
    })
  }

  /**
   * 快捷 UP 主行：横向滚动，列数不设上限，可一直向右滑。
   *
   * 1 行：全部 | UP#0 | UP#1 | …
   * 2 行：第一列 = 全部(上) + UP#0(下)，之后每列两个 UP（UP#1/UP#2、UP#3/UP#4 …），
   *       「全部」下方不再留空。
   * 「左右滑动」始终只沿水平方向，每列头像数由行数决定。
   */
  @Builder
  quickStrip() {
    Scroll() {
      Row({ space: 12 }) {
        if (this.rows() === 2) {
          // 两行：全部独占第一列，下格用下一个 UP 补齐
          Column({ space: 10 }) {
            this.mixedCell()
            if (this.quickUps.length > 0) {
              this.upCell(this.quickUps[0])
            }
          }
          .alignItems(HorizontalAlign.Center)
        } else {
          this.mixedCell()
        }

        // 按列分组：每列 rows() 个头像（两行模式已从 UP#0 之后分组）
        ForEach(this.quickColumns(), (column: Array<QuickUp>) => {
          Column({ space: 10 }) {
            ForEach(column, (up: QuickUp) => {
              this.upCell(up)
            }, (up: QuickUp) => `q-${up.mid}-${up.hasUpdate ? 1 : 0}`)
          }
          .alignItems(HorizontalAlign.Center)
        }, (column: Array<QuickUp>, index: number) => this.columnKey(column, index))
      }
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 8, bottom: 8 })
      .alignItems(VerticalAlign.Top)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
  }

  /**
   * 列的稳定键：列下标 + 行数 + 选中态 + 该列首个头像。
   *
   * 键里带上数据与选中态，数据变化或切换过滤时整列重建，避免 ForEach 复用旧节点
   * 导致选中边框 / 头像不刷新。
   */
  private columnKey(column: Array<QuickUp>, index: number): string {
    // 只跟数据走：不再带 activeMid。选中态由 QuickUpCell 里的 @Consume 直接刷新，
    // 带上来就会「点一次头像 → 整行 40 个节点全部重建」，那正是切换卡顿的来源。
    let signature: string = '';
    for (let i = 0; i < column.length; i++) {
      signature += `${column[i].mid}${column[i].hasUpdate ? 'u' : ''}_`;
    }
    return `c-${index}-${this.rows()}-${signature}`;
  }

  /**
   * 把 quickUps 按列切分（每列 rows() 个），不再受列数上限约束。
   *
   * 两行模式下「全部」占了第一列的上格，所以从 quickUps[1] 开始两两分组
   * （quickUps[0] 已画在「全部」下方）。
   */
  private quickColumns(): Array<Array<QuickUp>> {
    const columns: Array<Array<QuickUp>> = [];
    const perColumn: number = this.rows();
    const total: number = this.quickUps.length;
    const start: number = perColumn === 2 ? 1 : 0;
    for (let i = start; i < total; i += perColumn) {
      const column: Array<QuickUp> = [];
      for (let j = 0; j < perColumn && i + j < total; j++) {
        column.push(this.quickUps[i + j]);
      }
      columns.push(column);
    }
    return columns;
  }

  /** 只看某个 UP 时，在列表上方给一条可撤销的说明 */
  @Builder
  filterBar() {
    Row({ space: 6 }) {
      Text(`只看 ${this.activeUpName().length > 0 ? this.activeUpName() : '该 UP'}`)
        .fontSize(12)
        .fontColor($r('app.color.brand_primary'))
      Blank()
      Text('恢复综合')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize(11)
        .fontColor([$r('app.color.text_secondary')])
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 2, bottom: 8 })
    .onClick(() => {
      this.pickUp(0);
    })
  }

  @Builder
  dynamicList() {
    List({ scroller: this.scroller }) {
      ListItem() {
        Row()
          .width('100%')
          .height(this.topInset)
      }

      if (this.needLogin) {
        ListItem() {
          this.loginGuide()
        }
      } else {
        if (this.quickUps.length > 0) {
          ListItem() {
            this.quickStrip()
          }
        }

        if (this.activeMid > 0) {
          ListItem() {
            this.filterBar()
          }
        }

        if (this.loading && this.items.length === 0) {
          ListItem() {
            StateView({ kind: 'loading', message: '正在加载动态' })
          }
        } else if (this.errorText.length > 0 && this.items.length === 0) {
          ListItem() {
            StateView({
              kind: 'error',
              message: this.errorText,
              hint: '动态接口偶发限流，稍后重试',
              onRetry: () => {
                if (this.activeMid > 0) {
                  this.loadFiltered(this.activeMid);
                } else {
                  this.loadFirstPage();
                }
              }
            })
          }
        } else if (this.items.length === 0) {
          ListItem() {
            StateView({
              kind: 'empty',
              message: this.activeMid > 0 ? 'TA 还没有发布动态' : '关注的 UP 还没有新动态',
              hint: '去首页逛逛，关注更多人'
            })
          }
        }

        if (this.items.length > 0) {
          ForEach(this.items, (card: DynamicCard) => {
            ListItem() {
              // 左右留白由这里统一提供：卡片自身已是 width('100%')，
              // 若卡片再加左右 margin 会溢出被裁（右半边不可见）。
              Column() {
                DynamicCardView({
                  card: card,
                  onCardTap: (item: DynamicCard) => {
                    if (item.kind === 'video' && item.video !== null) {
                      this.openVideo(item.video as VideoCard, false);
                      return;
                    }
                    // V2.2.6：图文 / 文字动态进详情页（套评论区图文查看器）
                    if (this.pathStack !== undefined) {
                      pushParamPage(this.pathStack, 'dynamicDetail', new DynamicDetailParam(item));
                    }
                  },
                  onAuthorTap: (mid: number) => {
                    this.openUser(mid);
                  },
                  onLike: (item: DynamicCard) => {
                    this.toggleLike(item);
                  },
                  onComment: (item: DynamicCard) => {
                    this.onComment(item);
                  },
                  onForward: (item: DynamicCard) => {
                    this.onForward(item);
                  },
                  onShare: (item: DynamicCard) => {
                    this.onShare(item);
                  }
                })
              }
              .width('100%')
              .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
            }
          }, (card: DynamicCard) => `${card.id}_${card.liked ? 1 : 0}`)

          if (this.loadingMore) {
            ListItem() {
              ListFooter({ text: '正在加载更多' })
            }
          } else if (!this.hasMore) {
            ListItem() {
              ListFooter({ text: '没有更多动态了', showProgress: false })
            }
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
      ScrollSignal.report(this.scroller);
    })
    .onReachEnd(() => {
      this.loadMore();
    })
  }

  build() {
    Refresh({ refreshing: $$this.refreshing }) {
      this.dynamicList()
    }
    .width('100%')
    .height('100%')
    .onRefreshing(() => {
      this.refreshing = true;
      if (this.activeMid > 0) {
        // 重拉当前这个 UP：先扔掉它的缓存，避免又拿回旧列表
        this.upCache.delete(this.activeMid);
        this.loadFiltered(this.activeMid);
      } else {
        this.mixedItems = [];
        this.mixedOffset = '';
        this.mixedHasMore = true;
        this.nextOffset = '';
        this.hasMore = true;
        this.loadFirstPage();
      }
    })
  }
}