import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { pushParamPage } from '../common/AppNav';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { MaterialScope } from '../common/Materials';
import { PAGE_PADDING, TITLE_BAR_HEIGHT } from '../common/DesignSpec';
import { durationText, pubDateText, pubTimeText } from '../common/Format';
import { FavFolder, FavFolderOpenParam, LibraryItem, VideoOpenParam } from '../model/BiliModels';
import { LibraryService } from '../services/LibraryService';
import { HistoryStore } from '../services/HistoryStore';
import { AuthService } from '../services/AuthService';
import { StateView } from '../components/StateView';
import { VideoStats } from '../components/VideoStats';

/** 收藏 / 历史 / 稍后再看 三种列表 */
const KIND_FAV: string = 'fav';
const KIND_HISTORY: string = 'history';
const KIND_TOVIEW: string = 'toview';

/** 列表行封面尺寸（16:9） */
const ROW_COVER_W: number = 132;
const ROW_COVER_H: number = 74;
/** 行高（含上下内边距），左滑动作区要跟它对齐 */
const ROW_HEIGHT: number = 94;
/** 左滑动作区单个按钮的宽度（vp）：两个按钮 = 分享 + 移除 */
const SWIPE_ACTION_W: number = 68;
/** 版块内搜索输入框的组件 id：动态挂载的浮层里 defaultFocus 不生效，只能按 id 申请焦点 */
const SEARCH_INPUT_ID: string = 'muli_library_search_input';

/** 收藏一级页的两个分类：视频收藏夹 / 追番收藏（后者暂未接接口，只做占位） */
const FAV_TAB_VIDEO: string = 'video';
const FAV_TAB_BANGUMI: string = 'bangumi';

/** 收藏夹卡片尺寸（两列） */
const FOLDER_CARD_COVER_H: number = 84;
const FOLDER_CARD_GAP: number = 10;

/**
 * 我的收藏 / 观看历史 / 稍后再看（二级路由 name = 'library'）。
 *
 * 一个页面承载三个列表，靠入参 kind 区分，行样式完全共用：
 * - fav：顶部一排收藏夹胶囊，切换即换夹；内容按 mtime 倒序分页；
 * - history：本机记录（HistoryStore）+ 服务端历史（游标翻页）按时间合并去重，
 *   未登录只显示本机记录，服务端失败也不影响本机部分；
 * - toview：服务端稍后再看，左滑可从列表移除。
 *
 * 三个列表都点行进播放页（aid / bvid / cid 都带上，cid 缺失时播放页自己会补）。
 */
@Component
export struct LibraryPage {
  pathStack: NavPathStack | undefined = undefined;
  /** 'fav' | 'history' | 'toview' */
  kind: string = KIND_FAV;
  /** 状态栏高度（vp）：ignoreLayoutSafeArea 后列表顶部要让出「状态栏 + 标题栏」这条高度 */
  @Prop statusBarH: number = 32;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State items: Array<LibraryItem> = [];
  @State folders: Array<FavFolder> = [];
  @State folderId: number = 0;
  /** 收藏一级页的分类：'video'（收藏夹）/ 'bangumi'（追番，占位） */
  @State favTab: string = FAV_TAB_VIDEO;
  /** 收藏夹封面补拉中（folderList 不返 cover，只能按夹逐个拿首图） */
  @State coversLoading: boolean = false;
  /** 新建收藏夹弹层 */
  @State createVisible: boolean = false;
  @State createTitle: string = '';
  @State createPrivacy: number = 0;
  @State createBusy: boolean = false;
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  /** 非阻塞提示：服务端历史拉取失败但本机记录还在时显示在列表底部 */
  @State noteText: string = '';
  @State hasMore: boolean = false;
  @State loggedIn: boolean = false;
  /** 搜索条是否展开（V2.1.4）：右上角放大镜打开，按关键词搜当前版块 */
  @State searchVisible: boolean = false;
  /** 输入框里的关键词（点「搜索」或回车才提交，避免每敲一个字就发请求） */
  @State searchDraft: string = '';
  /** 当前列表是不是搜索结果（决定底部提示与上拉加载是否可用） */
  @State searchActive: boolean = false;
  @State searching: boolean = false;
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  /** 收藏夹分页页码（从 1 开始） */
  private favPage: number = 1;
  /** 历史的下一页游标 */
  private nextMax: number = 0;
  private nextViewAt: number = 0;
  /** 本机记录被用户移除后本次会话内不再显示（服务端历史里可能还有同一条） */
  private hidden: Array<string> = [];
  /** 搜索前的列表与分页状态：结束搜索时原样恢复（不必重新请求） */
  private searchBackup: Array<LibraryItem> = [];
  private searchBackupPage: number = 1;
  private searchBackupMore: boolean = false;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.loggedIn = AuthService.isLogin();
    this.loadFirst();
  }

  private onLoginTick(): void {
    this.loggedIn = AuthService.isLogin();
    this.loadFirst();
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      // 无 UI 上下文时忽略
    }
  }

  private titleText(): string {
    if (this.kind === KIND_HISTORY) {
      return '观看历史';
    }
    if (this.kind === KIND_TOVIEW) {
      return '稍后再看';
    }
    return '我的收藏';
  }

  /** 收藏 / 稍后再看需要登录；历史对本机记录开放 */
  private needLogin(): boolean {
    return this.kind !== KIND_HISTORY && !this.loggedIn;
  }

  // ---------------- 数据 ----------------

  private async loadFirst(): Promise<void> {
    if (this.loading) {
      return;
    }
    // 重新拉列表就退出搜索态：搜到一半下拉刷新，不该还停在那份旧快照上
    this.searchActive = false;
    this.searchBackup = [];
    this.loading = true;
    this.errorText = '';
    this.noteText = '';
    this.hidden = [];
    try {
      if (this.needLogin()) {
        this.items = [];
        this.folders = [];
        return;
      }
      if (this.kind === KIND_FAV) {
        await this.loadFavFirst();
      } else if (this.kind === KIND_TOVIEW) {
        this.items = await LibraryService.toView();
        this.hasMore = false;
      } else {
        await this.loadHistoryFirst();
      }
    } catch (err) {
      this.items = [];
      this.errorText = err instanceof Error ? err.message : '加载失败，请稍后重试';
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private async loadFavFirst(): Promise<void> {
    this.folders = await LibraryService.folders();
    if (this.folders.length === 0) {
      this.items = [];
      this.folderId = 0;
      this.hasMore = false;
      return;
    }
    // 一级页只列收藏夹卡片，不再默认展开第一个夹里的内容
    this.items = [];
    this.hasMore = false;
    this.fillFolderCovers();
  }

  /**
   * 收藏夹封面补拉。
   *
   * list-all 不返 cover，只能按夹各拉一条最新稿件的封面（LibraryService.folderCover 内部带缓存，
   * 二次进入几乎零请求）。故意串行 + 只处理还缺封面的夹，避免一次打十几个请求出去。
   */
  private async fillFolderCovers(): Promise<void> {
    if (this.coversLoading) {
      return;
    }
    this.coversLoading = true;
    try {
      const next: Array<FavFolder> = this.folders.slice();
      for (let i = 0; i < next.length; i++) {
        const folder: FavFolder = next[i];
        if (folder.cover.length > 0 || folder.count <= 0) {
          continue;
        }
        try {
          const cover: string = await LibraryService.folderCover(folder.id, folder.count);
          if (cover.length > 0) {
            const updated: FavFolder = new FavFolder();
            updated.id = folder.id;
            updated.title = folder.title;
            updated.count = folder.count;
            updated.contains = folder.contains;
            updated.cover = cover;
            next[i] = updated;
            // 一张到手就先刷一次，别等全部拉完才出图
            this.folders = next.slice();
          }
        } catch (err) {
          // 单夹封面失败不影响列表
        }
      }
    } finally {
      this.coversLoading = false;
    }
  }

  private async loadHistoryFirst(): Promise<void> {
    await HistoryStore.ensure(this.context());
    const local: Array<LibraryItem> = this.visibleLocal();
    this.items = local;
    this.nextMax = 0;
    this.nextViewAt = 0;
    this.hasMore = false;
    if (!this.loggedIn) {
      return;
    }
    try {
      const page = await LibraryService.history(0, 0);
      this.items = LibraryPage.merge(local, page.items, this.hidden);
      this.nextMax = page.max;
      this.nextViewAt = page.viewAt;
      this.hasMore = page.hasMore;
    } catch (err) {
      const message: string = err instanceof Error ? err.message : '观看历史同步失败';
      // 本机记录已经能看了，这里只做一行说明，不把整页打成错误态
      if (this.items.length > 0) {
        this.noteText = `${message}（当前只显示本机记录）`;
      } else {
        this.errorText = message;
      }
    }
  }

  /** 上拉加载下一页：收藏按页码、历史按游标，稍后再看一次给全量所以没有下一页 */
  private async loadMore(): Promise<void> {
    // 一级收藏页只列收藏夹，没有视频分页
    if (this.kind === KIND_FAV) {
      return;
    }
    // 搜索结果是一次性的全量命中，没有下一页
    if (this.searchActive) {
      return;
    }
    if (!this.hasMore || this.loadingMore || this.loading) {
      return;
    }
    this.loadingMore = true;
    try {
      if (this.kind === KIND_HISTORY) {
        const page = await LibraryService.history(this.nextMax, this.nextViewAt);
        this.items = LibraryPage.merge(this.items, page.items, this.hidden);
        this.nextMax = page.max;
        this.nextViewAt = page.viewAt;
        this.hasMore = page.hasMore;
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加载更多失败');
    } finally {
      this.loadingMore = false;
    }
  }

  /** 进收藏夹二级页（V2.1.8：一级页只列夹，内容都在二级页） */
  private openFolder(folder: FavFolder): void {
    if (this.pathStack === undefined) {
      this.toast('收藏夹暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'favFolder',
      new FavFolderOpenParam(folder.id, folder.title, folder.count));
  }

  /** 一级页的放大镜：复用全站搜索页（用户要求「复用现有搜索页」） */
  private openGlobalSearch(): void {
    if (this.pathStack === undefined) {
      return;
    }
    this.pathStack.pushPathByName('search', '');
  }

  private openCreateFolder(): void {
    if (!this.loggedIn) {
      this.toast('登录后才能新建收藏夹');
      return;
    }
    this.createTitle = '';
    this.createPrivacy = 0;
    this.createVisible = true;
  }

  private async saveCreateFolder(): Promise<void> {
    const name: string = this.createTitle.trim();
    if (name.length === 0) {
      this.toast('收藏夹名称不能为空');
      return;
    }
    if (this.createBusy) {
      return;
    }
    this.createBusy = true;
    try {
      await LibraryService.createFolder(name, this.createPrivacy);
      this.createVisible = false;
      this.toast('收藏夹已创建');
      await this.loadFirst();
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '新建失败');
    } finally {
      this.createBusy = false;
    }
  }

  // ---------------- 版块内搜索（V2.1.4） ----------------

  /** 打开搜索条：从放大镜那一头向左展开，输入框自动聚焦，直接就能打字搜 */
  private openSearch(): void {
    if (this.needLogin()) {
      this.toast('登录后才能搜索这个版块');
      return;
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.FastOutSlowIn }, () => {
      this.searchVisible = true;
    });
    // 浮层是这一帧才建的：等挂载后把焦点送进去，键盘才会随之弹出（defaultFocus 动态浮层里不生效）
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(SEARCH_INPUT_ID);
      } catch (err) {
        // 申请不到焦点也能手点输入框
      }
    }, 80);
  }

  /** 收起搜索条：结束搜索并恢复完整列表（点搜索条以外任意位置也走这里） */
  private closeSearch(): void {
    this.getUIContext().animateTo({ duration: 160, curve: Curve.FastOutSlowIn }, () => {
      this.searchVisible = false;
    });
    this.clearSearch();
  }

  /**
   * 执行搜索。
   *
   * 收藏夹走服务端 keyword（网页端收藏夹搜索用的同一个接口 /x/v3/fav/resource/list），只匹配标题；
   * 观看历史与稍后再看的接口没有搜索参数，就在当前已加载的列表里按标题 / UP 名过滤，
   * 不偷偷把「只搜了已加载部分」说成「全量搜不到」—— 提示里写清是在本机列表里找。
   */
  private async runSearch(): Promise<void> {
    const word: string = this.searchDraft.trim();
    if (word.length === 0) {
      this.clearSearch();
      return;
    }
    if (!this.searchActive) {
      this.searchBackup = this.items.slice();
      this.searchBackupPage = this.favPage;
      this.searchBackupMore = this.hasMore;
    }
    this.searching = true;
    try {
      const lower: string = word.toLowerCase();
      const hits: Array<LibraryItem> = [];
      for (let i = 0; i < this.searchBackup.length; i++) {
        const item: LibraryItem = this.searchBackup[i];
        const title: string = item.card.title.toLowerCase();
        const author: string = item.card.author.toLowerCase();
        if (title.indexOf(lower) >= 0 || author.indexOf(lower) >= 0) {
          hits.push(item);
        }
      }
      this.items = hits;
      this.hasMore = false;
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '搜索失败');
      return;
    } finally {
      this.searching = false;
    }
    this.searchActive = true;
    this.scroller.scrollEdge(Edge.Top);
    this.toast(this.items.length > 0
      ? `找到 ${this.items.length} 条`
      : `没有匹配「${word}」的${this.kind === KIND_FAV ? '收藏' : '记录'}`);
  }

  /** 结束搜索：恢复搜索前的列表与分页状态（不重新请求） */
  private clearSearch(): void {
    this.searchDraft = '';
    if (!this.searchActive) {
      return;
    }
    this.items = this.searchBackup;
    this.favPage = this.searchBackupPage;
    this.hasMore = this.searchBackupMore;
    this.searchActive = false;
    this.scroller.scrollEdge(Edge.Top);
  }

  /**
   * 版块内搜索条（V2.1.4）。
   *
   * 点标题栏的放大镜，从右侧那一头向左铺满一条搜索栏，输入框自动聚焦、直接就能搜；
   * 不再挂「取消」按钮 —— 点搜索条以外的任意位置就是取消（见 build 里的整屏透明层）。
   * 搜索期间标题栏的标题 / 放大镜 / 返回键都收起，这一条自己就是标题栏。
   */
  @Builder
  searchBar() {
    Row({ space: 8 }) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(16)
          .fontColor([$r('app.color.text_tertiary')])
        TextInput({
          placeholder: this.kind === KIND_FAV ? '搜索收藏的视频标题' : '搜索标题或 UP 主',
          text: this.searchDraft
        })
          .id(SEARCH_INPUT_ID)
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .placeholderColor($r('app.color.text_tertiary'))
          .enterKeyType(EnterKeyType.Search)
          .onChange((value: string) => {
            this.searchDraft = value;
          })
          .onSubmit(() => {
            this.runSearch();
          })
      }
      .layoutWeight(1)
      .height(40)
      .padding({ left: 12, right: 12 })
      .backgroundColor($r('app.color.bg_field'))
      .borderRadius(20)
      .alignItems(VerticalAlign.Center)

      Row() {
        if (this.searching) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color($r('app.color.text_on_brand'))
        } else {
          Text('搜索')
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
        }
      }
      .width(56)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.brand_primary'))
      .borderRadius(20)
      .onClick(() => {
        if (!this.searching) {
          this.runSearch();
        }
      })
    }
    .width('100%')
    // 上下各 8vp：整条高度正好等于标题栏（56vp），展开后就长在标题栏的位置上，不额外占地方
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.bg_page'))
    .alignItems(VerticalAlign.Center)
    // 不给整条挂 onClick：默认命中测试本身就挡住下面那层「点其余位置取消」，
    // 从右（放大镜那一头）向左展开
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.OPACITY)
        .animation({ duration: 180, curve: Curve.FastOutSlowIn }),
      TransitionEffect.OPACITY.animation({ duration: 120, curve: Curve.FastOutSlowIn })
    ))
  }

  private openVideo(item: LibraryItem): void {
    if (this.pathStack === undefined) {
      this.toast('播放页暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'video',
      new VideoOpenParam(item.card.bvid, item.card.aid, item.card.cid));
  }

  /** 是否给这一行挂左滑删除：稍后再看都能删；历史只能删本机记录（服务端那条删不了） */
  private canRemove(item: LibraryItem): boolean {
    if (this.kind === KIND_TOVIEW) {
      return true;
    }
    return this.kind === KIND_HISTORY && item.local;
  }

  /** 分享这一条：系统分享面板，文案与播放页一致（标题 + 播放页链接） */
  private async shareItem(item: LibraryItem): Promise<void> {
    try {
      const title: string = item.card.title.length > 0 ? item.card.title : '沐哩视频';
      const bvid: string = item.card.bvid;
      const content: string = bvid.length > 0
        ? `${title} https://www.bilibili.com/video/${bvid}` : title;
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: title,
        content: content
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`MuLiLibrary share failed: ${String(err)}`);
      this.toast('分享未完成');
    }
  }

  /** 稍后再看 / 本机历史：移除 */
  private async removeFromView(item: LibraryItem): Promise<void> {
    try {
      if (this.kind === KIND_TOVIEW) {
        await LibraryService.removeFromView(item.card.aid);
      } else {
        await HistoryStore.remove(this.context(), item.card.bvid);
      }
      const kept: Array<LibraryItem> = [];
      for (let i = 0; i < this.items.length; i++) {
        if (this.items[i].card.bvid !== item.card.bvid) {
          kept.push(this.items[i]);
        }
      }
      this.items = kept;
      if (this.kind === KIND_HISTORY) {
        this.hidden.push(item.card.bvid);
      }
      this.toast(this.kind === KIND_TOVIEW ? '已从稍后再看移除' : '已从本机记录移除');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '移除失败');
    }
  }

  private openLogin(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pushPathByName('login', '');
    }
  }

  private visibleLocal(): Array<LibraryItem> {
    const all: Array<LibraryItem> = HistoryStore.list();
    if (this.hidden.length === 0) {
      return all;
    }
    const result: Array<LibraryItem> = [];
    for (let i = 0; i < all.length; i++) {
      if (this.hidden.indexOf(all[i].card.bvid) < 0) {
        result.push(all[i]);
      }
    }
    return result;
  }

  private static keyOf(item: LibraryItem): string {
    return item.card.bvid.length > 0 ? item.card.bvid : `${item.card.aid}`;
  }

  /** 合并两份列表：按时间倒序、同 bvid 只留一条（先出现的优先，即本机记录优先） */
  private static merge(base: Array<LibraryItem>, extra: Array<LibraryItem>,
    hidden: Array<string>): Array<LibraryItem> {
    const result: Array<LibraryItem> = [];
    const seen: Set<string> = new Set();
    for (let i = 0; i < base.length; i++) {
      const key: string = LibraryPage.keyOf(base[i]);
      if (seen.has(key) || hidden.indexOf(key) >= 0) {
        continue;
      }
      seen.add(key);
      result.push(base[i]);
    }
    for (let i = 0; i < extra.length; i++) {
      const key: string = LibraryPage.keyOf(extra[i]);
      if (seen.has(key) || hidden.indexOf(key) >= 0) {
        continue;
      }
      seen.add(key);
      result.push(extra[i]);
    }
    result.sort((a: LibraryItem, b: LibraryItem) => b.timeTs - a.timeTs);
    return result;
  }

  // ---------------- 行 ----------------

  /** 封面上的进度条：只在看过一段且知道总时长时画 */
  private hasProgress(item: LibraryItem): boolean {
    return item.progress > 0 && item.card.duration > 0;
  }

  private progressPercent(item: LibraryItem): number {
    if (item.card.duration <= 0) {
      return 0;
    }
    const pct: number = Math.floor(item.progress / item.card.duration * 100);
    return Math.max(1, Math.min(100, pct));
  }

  /** 行内第二行：UP 主 + 场景相关的时间 / 播放量 */
  private metaLine(item: LibraryItem): string {
    const author: string = item.card.author.length > 0 ? item.card.author : '未知 UP';
    if (this.kind === KIND_HISTORY) {
      const when: string = pubTimeText(item.timeTs);
      return when.length > 0 ? `${author} · ${when}观看` : author;
    }
    if (this.kind === KIND_TOVIEW) {
      // 播放量改由右侧图标行展示（V2.2.2），这里只留 UP 主
      return author;
    }
    const when: string = pubDateText(item.timeTs);
    return when.length > 0 ? `${author} · 收藏于 ${when}` : author;
  }

  /** 行内第三行：进度（历史 / 稍后再看）或时长（收藏） */
  private subLine(item: LibraryItem): string {
    if (this.kind === KIND_FAV) {
      return item.card.duration > 0 ? `时长 ${durationText(item.card.duration)}` : '';
    }
    if (this.hasProgress(item)) {
      return `看到 ${durationText(item.progress)} / ${durationText(item.card.duration)}`;
    }
    if (item.card.duration > 0) {
      return `时长 ${durationText(item.card.duration)}`;
    }
    return '';
  }

  @Builder
  itemRow(item: LibraryItem) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Bottom }) {
        Image(item.card.cover)
          .width(ROW_COVER_W)
          .height(ROW_COVER_H)
          .objectFit(ImageFit.Cover)
          .borderRadius(7)
          .alt($r('app.color.bg_field'))
          .draggable(false)

        if (this.hasProgress(item)) {
          Row() {
            Row()
              .layoutWeight(this.progressPercent(item))
              .height(2.5)
              .backgroundColor($r('app.color.brand_primary'))
            if (this.progressPercent(item) < 100) {
              Row()
                .layoutWeight(100 - this.progressPercent(item))
                .height(2.5)
            }
          }
          .width('100%')
        }

        // 右下角时长：与卡片列表口径一致
        if (item.card.duration > 0) {
          Row() {
            Blank()
            Text(durationText(item.card.duration))
              .fontSize(10)
              .fontColor($r('app.color.text_on_media'))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.scrim'))
              .borderRadius(3)
          }
          .width('100%')
          .padding({ right: 4, bottom: 4 })
        }
      }
      .width(ROW_COVER_W)
      .height(ROW_COVER_H)
      .clip(true)

      Column({ space: 4 }) {
        Text(item.card.title.length > 0 ? item.card.title : '已失效的视频')
          .width('100%')
          .fontSize(14)
          .lineHeight(19)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Row({ space: 4 }) {
          if (item.card.vertical) {
            Text('竖屏')
              .fontSize(9)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.brand_tint'))
              .borderRadius(3)
          }
          Text(this.metaLine(item))
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.kind === KIND_TOVIEW) {
            VideoStats({
              play: item.card.viewText,
              danmu: item.card.danmuText,
              coin: item.card.coinText ?? '',
              iconSize: 10,
              textSize: 11,
              tint: $r('app.color.text_tertiary'),
              gap: 6
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.subLine(item).length > 0) {
          Text(this.subLine(item))
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(ROW_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.openVideo(item);
    })
  }

  /**
   * 左滑动作区：分享（所有行）+ 移除（只有能删的行）。
   *
   * 动作区整块 hitTestBehavior(Block)，避免点击穿透到下面的 ListItem（以前点了只收起左滑，删不掉）。
   */
  @Builder
  rowActions(item: LibraryItem) {
    Row() {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.share'))
          .fontSize(16)
          .fontColor([$r('app.color.text_secondary')])
        Text('分享')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .width(SWIPE_ACTION_W)
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.bg_field'))
      .onClick(() => {
        this.shareItem(item);
      })

      if (this.canRemove(item)) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([$r('app.color.text_on_brand')])
          Text(this.kind === KIND_TOVIEW ? '移除' : '删除')
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
        }
        .width(SWIPE_ACTION_W)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.danger'))
        .onClick(() => {
          this.removeFromView(item);
        })
      }
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
    // 注意不能用 HitTestMode.Block：它会连子节点的点击一起吞掉（按钮就点不动了），
    // 默认模式即可——动作区浮在 ListItem 之上，子按钮先拿到事件
  }

  // ---------------- 分类标签（视频 / 追番） ----------------

  @Builder
  favTabStrip() {
    Row({ space: 10 }) {
      this.favTabChip('视频', FAV_TAB_VIDEO)
      this.favTabChip('追番', FAV_TAB_BANGUMI)
    }
    .width('100%')
    .height(52)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  favTabChip(label: string, tab: string) {
    Column({ space: 5 }) {
      Text(label)
        .fontSize(15)
        .fontWeight(this.favTab === tab ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.favTab === tab ? $r('app.color.text_primary') : $r('app.color.text_tertiary'))
      Row()
        .width(this.favTab === tab ? 18 : 0)
        .height(3)
        .borderRadius(2)
        .backgroundColor($r('app.color.brand_primary'))
    }
    .height(52)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 4, right: 4 })
    .onClick(() => {
      if (this.favTab !== tab) {
        this.favTab = tab;
      }
    })
  }

  // ---------------- 收藏夹卡片（一级页） ----------------

  @Builder
  folderCard(folder: FavFolder) {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (folder.cover.length > 0) {
          Image(folder.cover)
            .width('100%')
            .height(FOLDER_CARD_COVER_H)
            .objectFit(ImageFit.Cover)
            .draggable(false)
        } else {
          Row() {
            Text(folder.title.length > 0 ? folder.title.substring(0, 1) : '收')
              .fontSize(26)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
          }
          .width('100%')
          .height(FOLDER_CARD_COVER_H)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.brand_tint'))
        }

        // 右下角总数：和 b 站收藏夹卡片一致，压在封面右下
        Row({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.play_square'))
            .fontSize(10)
            .fontColor([$r('app.color.text_on_media')])
          Text(`${folder.count}`)
            .fontSize(10)
            .fontColor($r('app.color.text_on_media'))
        }
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .margin({ right: 6, bottom: 6 })
        .backgroundColor($r('app.color.scrim'))
        .borderRadius(4)
      }
      .width('100%')
      .height(FOLDER_CARD_COVER_H)
      .clip(true)
      .borderRadius({ topLeft: 12, topRight: 12 })

      Text(folder.title.length > 0 ? folder.title : '未命名收藏夹')
        .width('100%')
        .fontSize(13)
        .lineHeight(18)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 9, right: 9, top: 8 })
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(12)
    .clip(true)
    .padding({ bottom: 9 })
    .onClick(() => {
      this.openFolder(folder);
    })
  }

  /**
   * 收藏夹两列网格。
   *
   * 注意别给卡片加右边距：48.5% + 48.5% + 两次 10vp 边距会超过 100%，
   * Flex 就会老老实实折成一列（V2.1.8 踩过）。列间距交给 SpaceBetween。
   */
  @Builder
  folderGrid() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
      ForEach(this.folders, (folder: FavFolder) => {
        Column() {
          this.folderCard(folder)
        }
        .width('48.5%')
        .margin({ bottom: FOLDER_CARD_GAP })
      }, (folder: FavFolder) => `foldercard_${folder.id}_${folder.cover.length > 0 ? 1 : 0}`)
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
  }

  @Builder
  createFolderSheet() {
    Column({ space: 14 }) {
      Text('新建收藏夹')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))

      TextInput({ text: this.createTitle, placeholder: '给收藏夹起个名字' })
        .height(44)
        .fontSize(14)
        .backgroundColor($r('app.color.bg_field'))
        .borderRadius(12)
        .maxLength(40)
        .onChange((value: string) => {
          this.createTitle = value;
        })

      Row({ space: 8 }) {
        Text('私密收藏夹')
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.createPrivacy === 1 })
          .selectedColor($r('app.color.brand_primary'))
          .onChange((on: boolean) => {
            this.createPrivacy = on ? 1 : 0;
          })
      }
      .width('100%')
      .height(44)
      .alignItems(VerticalAlign.Center)

      Row({ space: 10 }) {
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .layoutWeight(1)
          .height(42)
          .textAlign(TextAlign.Center)
          .borderRadius(21)
          .backgroundColor($r('app.color.bg_field'))
          .onClick(() => {
            this.createVisible = false;
          })
        Row() {
          if (this.createBusy) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.text_on_brand'))
          } else {
            Text('创建')
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
          }
        }
        .layoutWeight(1)
        .height(42)
        .justifyContent(FlexAlign.Center)
        .borderRadius(21)
        .backgroundColor($r('app.color.brand_primary'))
        .onClick(() => {
          this.saveCreateFolder();
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2, top: 20, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
  }

  // ---------------- 未登录 ----------------

  @Builder
  loginBlock() {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
        .fontSize(34)
        .fontColor([$r('app.color.text_tertiary')])
      Text(this.kind === KIND_FAV ? '登录后查看我的收藏' : '登录后查看稍后再看')
        .fontSize(15)
        .fontColor($r('app.color.text_secondary'))
      Text('收藏夹与稍后再看都存在账号上，登录即可同步')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .textAlign(TextAlign.Center)
      Row() {
        Text('去登录')
          .fontSize(14)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 26, right: 26, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(18)
      }
      .margin({ top: 4 })
      .onClick(() => {
        this.openLogin();
      })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 3, right: PAGE_PADDING * 3, top: 96, bottom: 60 })
    .alignItems(HorizontalAlign.Center)
  }

  // ---------------- 列表 ----------------

  @Builder
  listBody() {
    List({ scroller: this.scroller }) {
      // 标题栏是透明浮层（HdsNavDestination），列表要自己让出这条高度，否则首条内容顶到状态栏；
      // 搜索栏与标题栏同高同位，展开时不用再额外让地方
      // ignoreLayoutSafeArea(TOP) 后列表从屏幕顶端开始，这里要补上「状态栏 + 标题栏」整条高度
      ListItem() {
        Row()
          .width('100%')
          .height(this.statusBarH + TITLE_BAR_HEIGHT + 8)
      }

      if (this.kind === KIND_FAV) {
        ListItem() {
          this.favTabStrip()
        }

        if (this.needLogin()) {
          ListItem() {
            this.loginBlock()
          }
        } else if (this.favTab === FAV_TAB_BANGUMI) {
          // 追番收藏的接口还没接：明确写「待接入」，不拿视频收藏夹冒充
          ListItem() {
            StateView({
              kind: 'empty',
              message: '追番收藏还没接入',
              hint: '这一版先把视频收藏夹做成二级页，追番随后补上'
            })
          }
        } else if (this.loading && this.folders.length === 0) {
          ListItem() {
            StateView({ kind: 'loading', message: '正在加载收藏夹' })
          }
        } else if (this.errorText.length > 0 && this.folders.length === 0) {
          ListItem() {
            StateView({
              kind: 'error',
              message: this.errorText,
              hint: this.loggedIn ? '下拉或点重试再试一次' : '登录后即可查看',
              onRetry: () => {
                this.loadFirst();
              }
            })
          }
        } else if (this.folders.length === 0) {
          ListItem() {
            StateView({
              kind: 'empty',
              message: '还没有收藏夹',
              hint: '点右上角的加号新建一个，或在播放页点「收藏」'
            })
          }
        } else {
          ListItem() {
            this.folderGrid()
          }

          if (this.noteText.length > 0) {
            ListItem() {
              Text(this.noteText)
                .width('100%')
                .fontSize(11)
                .fontColor($r('app.color.text_tertiary'))
                .textAlign(TextAlign.Center)
                .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2, top: 12 })
            }
          }
        }

        // 收藏一级页到这里就结束了：下面是历史 / 稍后再看共用的行列表
      } else if (this.needLogin()) {
        ListItem() {
          this.loginBlock()
        }
      } else if (this.loading && this.items.length === 0) {
        ListItem() {
          StateView({ kind: 'loading', message: `正在加载${this.titleText()}` })
        }
      } else if (this.errorText.length > 0 && this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'error',
            message: this.errorText,
            hint: this.loggedIn ? '下拉或点重试再试一次' : '登录后即可查看',
            onRetry: () => {
              this.loadFirst();
            }
          })
        }
      } else if (this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'empty',
            message: this.emptyText(),
            hint: this.emptyHint()
          })
        }
      } else {
        ForEach(this.items, (item: LibraryItem) => {
          ListItem() {
            this.itemRow(item)
          }
          .swipeAction({
            end: {
              builder: () => {
                this.rowActions(item)
              }
            },
            // 不给 onAction：整条滑到底就触发动作太容易误触（想看看按钮，结果直接分享/删了）
            edgeEffect: SwipeEdgeEffect.Spring
          })
        }, (item: LibraryItem, index: number) => `${index}_${LibraryPage.keyOf(item)}`)

        if (this.noteText.length > 0) {
          ListItem() {
            Text(this.noteText)
              .width('100%')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .textAlign(TextAlign.Center)
              .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2, top: 16 })
          }
        }

        if (this.loadingMore) {
          ListItem() {
            Row({ space: 8 }) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color($r('app.color.text_tertiary'))
              Text('加载中')
                .fontSize(12)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .height(52)
            .justifyContent(FlexAlign.Center)
          }
        } else if (!this.hasMore && this.items.length >= 8) {
          ListItem() {
            Text('没有更多了')
              .width('100%')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .textAlign(TextAlign.Center)
              .padding({ top: 18 })
          }
        }
      }

      ListItem() {
        Row()
          .width('100%')
          .height(48)
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onReachEnd(() => {
      this.loadMore();
    })
  }

  private emptyText(): string {
    if (this.searchActive) {
      return '没有匹配的内容';
    }
    if (this.kind === KIND_FAV) {
      return '这个收藏夹还是空的';
    }
    if (this.kind === KIND_TOVIEW) {
      return '还没有稍后再看的视频';
    }
    return '还没有观看记录';
  }

  private emptyHint(): string {
    if (this.searchActive) {
      return '换个关键词试试，或结束搜索回到完整列表';
    }
    if (this.kind === KIND_FAV) {
      return '在播放页点「收藏」就能把视频放进来';
    }
    if (this.kind === KIND_TOVIEW) {
      return '在播放页点「再看」即可加入';
    }
    return '播放过的视频会出现在这里';
  }

  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        Refresh({ refreshing: $$this.refreshing }) {
          this.listBody()
        }
        .width('100%')
        .height('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          this.loadFirst();
        })

        // 搜索栏铺在整页之上：点放大镜从右向左展开，点栏外任意位置即取消（不再有「取消」按钮）
        if (this.searchVisible) {
          Stack({ alignContent: Alignment.TopStart }) {
            // 整屏透明层：接住搜索栏以外的所有点击 —— 点一下就退出搜索并恢复完整列表
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.closeSearch();
              })
            this.searchBar()
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.OPACITY.animation({ duration: 120 }))
        }
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        // 搜索态：标题与放大镜一起收起，这一条整条交给搜索栏，看起来就是标题栏向左展开成搜索框
        title: { mainTitle: this.searchVisible ? '' : this.titleText() },
        menu: {
          value: this.searchVisible ? [] : (this.kind === KIND_FAV ? [
            {
              content: {
                icon: $r('sys.symbol.magnifyingglass'),
                label: '搜索',
                action: () => {
                  this.openGlobalSearch();
                }
              }
            },
            {
              content: {
                icon: $r('sys.symbol.plus_circle'),
                label: '新建收藏夹',
                action: () => {
                  this.openCreateFolder();
                }
              }
            }
          ] : [
            {
              content: {
                icon: $r('sys.symbol.magnifyingglass'),
                label: '搜索本版块',
                action: () => {
                  this.openSearch();
                }
              }
            }
          ])
        }
      },
      style: {
        originalStyle: {
          contentStyle: {
            titleStyle: { mainTitleColor: $r('app.color.text_primary') },
            menuStyle: { iconColor: $r('app.color.text_primary') },
            backIconStyle: { iconColor: $r('app.color.text_primary') }
          }
        },
        scrollEffectStyle: {
          contentStyle: {
            titleStyle: { mainTitleColor: $r('app.color.text_primary') },
            menuStyle: { iconColor: $r('app.color.text_primary') },
            backIconStyle: { iconColor: $r('app.color.text_primary') }
          }
        },
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
          blurEffectiveStartOffset: LengthMetrics.vp(0),
          blurEffectiveEndOffset: LengthMetrics.vp(64)
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: this.materialLevel
        }
      }
    })
    // 搜索态隐藏返回键：这一条整条是搜索栏，退出搜索靠点栏外任意位置
    .hideBackButton(this.searchVisible)
    .bindSheet($$this.createVisible, this.createFolderSheet(), {
      height: 300,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_card')
    })
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
