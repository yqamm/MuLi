import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { componentUtils, LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { MaterialScope } from '../common/Materials';
import { PAGE_PADDING, TITLE_BAR_HEIGHT, TITLE_ICON_HIT, TITLE_ICON_SIZE } from '../common/DesignSpec';
import { durationText, pubDateText } from '../common/Format';
import { FavFolder, FavFolderOpenParam, LibraryItem, UserOpenParam, VideoOpenParam } from '../model/BiliModels';
import { LibraryService } from '../services/LibraryService';
import { InteractiveService } from '../services/InteractiveService';
import { BiliHttp } from '../services/BiliHttp';
import { AuthService } from '../services/AuthService';
import { StateView } from '../components/StateView';
import { MenuActionItem, MenuTextRow } from '../components/VideoActionMenu';
import { CardMenuBus, CardMenuSpec } from '../common/CardMenuBus';
import { pushParamPage } from '../common/AppNav';

/** 列表行封面尺寸（16:9） */
const ROW_COVER_W: number = 132;
const ROW_COVER_H: number = 74;
const ROW_HEIGHT: number = 94;
const SWIPE_ACTION_W: number = 68;
/** 浮起菜单整块估算高度（vp）：夹在屏幕内用 */
const MENU_EST_HEIGHT: number = 440;

/** 排序：最近收藏 / 最早收藏 / 播放量从高到低 */
const SORT_RECENT: string = 'recent';
const SORT_OLDEST: string = 'oldest';
const SORT_VIEW: string = 'view';

/**
 * 单个收藏夹（二级路由 name = 'favFolder'，V2.1.8）。
 *
 * 与「我的收藏」一级页的分工：
 * - 一级页只列收藏夹卡片（+ 追番占位），点卡片进到这里；
 * - 本页只放这一个夹的内容，行样式与一级页收藏列表保持一致；
 * - 标题栏右侧两个入口：放大镜 = 跳 favSearch 二级页搜索（V2.2.0 起不再夹内浮层），
 *   more = 系统 Menu 更多菜单（多选 / 排序 / 清空无效 / 编辑收藏夹，排序带二级子菜单）。
 */
@Component
export struct FavFolderPage {
  pathStack: NavPathStack | undefined = undefined;
  /** 入参：夹 id / 标题 / 夹内数量（数量只用来在加载完成前先显示，避免标题闪 0） */
  @Prop folderId: number = 0;
  @Prop folderTitle: string = '';
  @Prop folderCount: number = 0;
  /** 状态栏高度（vp）：ignoreLayoutSafeArea 后列表顶部要让出「状态栏 + 标题栏」这条高度 */
  @Prop statusBarH: number = 32;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State items: Array<LibraryItem> = [];
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  @State noteText: string = '';
  @State hasMore: boolean = false;
  /** 当前排序：见 SORT_* */
  @State sortMode: string = SORT_RECENT;
  /** 夹标题（编辑后即时更新，不必回一级页刷新） */
  @State title: string = '';
  /** 夹内数量（列表加载完成后按条数刷新） */
  @State total: number = 0;
  /** 多选态：标题栏标题变成「已选 N 项」，底部出现操作条 */
  @State selectMode: boolean = false;
  @State selectedKeys: Array<string> = [];
  /** 编辑收藏夹（改名 / 公开性）弹层 */
  @State editVisible: boolean = false;
  @State editTitle: string = '';
  @State editPrivacy: number = 0;
  @State editBusy: boolean = false;
  @State loggedIn: boolean = false;
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  /** 长按浮起菜单：当前挂着的行 key（空 = 没有菜单） */
  private menuKey: string = '';
  private menuTop: number = 130;
  /** 页面可视高度（vp）：算菜单锚点时夹在屏幕内用 */
  @State pageH: number = 0;
  /** 复制 / 移动收藏夹的目标选择弹层 */
  @State pickVisible: boolean = false;
  /** 'copy' | 'move' */
  @State pickMode: string = 'copy';
  @State pickAids: Array<number> = [];
  @State pickFolders: Array<FavFolder> = [];
  @State pickBusy: boolean = false;
  private page: number = 1;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.title = this.folderTitle;
    this.total = this.folderCount;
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

  /** 标题栏文案：多选态优先显示已选数量 */
  private titleText(): string {
    if (this.selectMode) {
      return this.selectedKeys.length > 0 ? `已选 ${this.selectedKeys.length} 项` : '选择视频';
    }
    const name: string = this.title.length > 0 ? this.title : '收藏夹';
    return this.total > 0 ? `${name}（${this.total}）` : name;
  }

  /** 服务端排序参数：最早收藏走 mtime + 本地升序，其余直接交给接口 */
  private serverOrder(): string {
    return this.sortMode === SORT_VIEW ? 'view' : 'mtime';
  }

  // ---------------- 数据 ----------------

  private async loadFirst(): Promise<void> {
    if (this.folderId <= 0) {
      this.errorText = '收藏夹信息不完整';
      return;
    }
    if (!AuthService.isLogin()) {
      this.loggedIn = false;
      this.items = [];
      return;
    }
    this.loggedIn = true;
    this.loading = true;
    this.errorText = '';
    this.noteText = '';
    try {
      if (this.sortMode === SORT_OLDEST) {
        await this.loadOldest();
      } else {
        const page = await LibraryService.favMedias(this.folderId, 1, '', this.serverOrder());
        this.items = page.items;
        this.page = 1;
        this.hasMore = page.hasMore;
      }
    } catch (err) {
      this.items = [];
      this.hasMore = false;
      this.errorText = err instanceof Error ? err.message : '收藏内容加载失败';
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  /**
   * 最早收藏：接口只能按 mtime 倒序给，所以把夹内所有页都拉下来再本地按时间升序排。
   *
   * 收藏夹通常不大（几十到几百条），这里硬封顶 20 页（400 条）：真到封顶时给一行说明，
   * 不假装「整夹已按时间排好」。
   */
  private async loadOldest(): Promise<void> {
    const all: Array<LibraryItem> = [];
    let pn: number = 1;
    let more: boolean = true;
    let capped: boolean = false;
    while (more) {
      if (pn > 20) {
        capped = true;
        break;
      }
      const page = await LibraryService.favMedias(this.folderId, pn, '', 'mtime');
      for (let i = 0; i < page.items.length; i++) {
        all.push(page.items[i]);
      }
      more = page.hasMore;
      pn = pn + 1;
    }
    all.sort((a: LibraryItem, b: LibraryItem) => a.timeTs - b.timeTs);
    this.items = all;
    this.page = 1;
    this.hasMore = false;
    this.noteText = capped
      ? `只排到前 ${all.length} 条（收藏夹条目过多）`
      : `按收藏时间从早到晚排列，共 ${all.length} 条`;
  }

  private async loadMore(): Promise<void> {
    if (this.selectMode || this.sortMode === SORT_OLDEST) {
      return;
    }
    if (!this.hasMore || this.loadingMore || this.loading) {
      return;
    }
    this.loadingMore = true;
    try {
      const page = await LibraryService.favMedias(this.folderId, this.page + 1, '', this.serverOrder());
      this.page = this.page + 1;
      const merged: Array<LibraryItem> = this.items.slice();
      const seen: Set<string> = new Set();
      for (let i = 0; i < merged.length; i++) {
        seen.add(FavFolderPage.keyOf(merged[i]));
      }
      for (let i = 0; i < page.items.length; i++) {
        const key: string = FavFolderPage.keyOf(page.items[i]);
        if (!seen.has(key)) {
          seen.add(key);
          merged.push(page.items[i]);
        }
      }
      this.items = merged;
      this.hasMore = page.hasMore;
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加载更多失败');
    } finally {
      this.loadingMore = false;
    }
  }

  // ---------------- 搜索 ----------------

  private openSearch(): void {
    if (!this.loggedIn) {
      this.toast('登录后才能搜索收藏夹');
      return;
    }
    if (this.pathStack === undefined) {
      return;
    }
    pushParamPage(this.pathStack, 'favSearch',
      new FavFolderOpenParam(this.folderId, this.title, this.total));
  }

  // ---------------- 更多菜单 ----------------

  private async pickSort(mode: string): Promise<void> {
    if (this.sortMode === mode) {
      return;
    }
    this.sortMode = mode;
    this.selectMode = false;
    this.selectedKeys = [];
    this.scroller.scrollEdge(Edge.Top);
    await this.loadFirst();
  }

  private enterSelect(): void {
    if (this.items.length === 0) {
      this.toast('这个收藏夹还没有可选的视频');
      return;
    }
    this.selectMode = true;
    this.selectedKeys = [];
  }

  private exitSelect(): void {
    this.selectMode = false;
    this.selectedKeys = [];
  }

  private toggleSelect(item: LibraryItem): void {
    const key: string = FavFolderPage.keyOf(item);
    const index: number = this.selectedKeys.indexOf(key);
    if (index >= 0) {
      const next: Array<string> = this.selectedKeys.slice();
      next.splice(index, 1);
      this.selectedKeys = next;
      return;
    }
    const next: Array<string> = this.selectedKeys.slice();
    next.push(key);
    this.selectedKeys = next;
  }

  private allSelected(): boolean {
    return this.items.length > 0 && this.selectedKeys.length >= this.items.length;
  }

  private toggleSelectAll(): void {
    if (this.allSelected()) {
      this.selectedKeys = [];
      return;
    }
    const keys: Array<string> = [];
    for (let i = 0; i < this.items.length; i++) {
      keys.push(FavFolderPage.keyOf(this.items[i]));
    }
    this.selectedKeys = keys;
  }

  /** 批量移出收藏夹（网页端多选删除同一个接口） */
  private confirmBatchRemove(): void {
    if (this.selectedKeys.length === 0) {
      return;
    }
    const aids: Array<number> = [];
    for (let i = 0; i < this.items.length; i++) {
      const item: LibraryItem = this.items[i];
      if (this.selectedKeys.indexOf(FavFolderPage.keyOf(item)) >= 0 && item.card.aid > 0) {
        aids.push(item.card.aid);
      }
    }
    if (aids.length === 0) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '移出收藏夹',
      message: `把选中的 ${aids.length} 个视频从这个收藏夹移出？`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '移出',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.batchRemove(aids);
        }
      }
    });
  }

  private async batchRemove(aids: Array<number>): Promise<void> {
    try {
      await LibraryService.batchRemove(this.folderId, aids);
      const kept: Array<LibraryItem> = [];
      const drop: Set<number> = new Set();
      for (let i = 0; i < aids.length; i++) {
        drop.add(aids[i]);
      }
      for (let i = 0; i < this.items.length; i++) {
        if (!drop.has(this.items[i].card.aid)) {
          kept.push(this.items[i]);
        }
      }
      this.items = kept;
      this.total = kept.length > 0 ? kept.length : this.total;
      this.selectMode = false;
      this.selectedKeys = [];
      this.toast(`已移出 ${aids.length} 个视频`);
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '移出失败');
    }
  }

  /** 一键清空失效视频（pilinara 同款，服务端摘掉已删除 / 私密的稿件） */
  private confirmCleanInvalid(): void {
    this.getUIContext().showAlertDialog({
      title: '清空无效内容',
      message: '把这个收藏夹里已失效（被删除 / 转为私密）的视频一次性摘掉？',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清空',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.cleanInvalid();
        }
      }
    });
  }

  private async cleanInvalid(): Promise<void> {
    try {
      await LibraryService.cleanInvalid(this.folderId);
      this.toast('已清空失效内容');
      await this.loadFirst();
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '清空失败');
    }
  }

  private openEdit(): void {
    this.editTitle = this.title;
    this.editPrivacy = 0;
    this.editVisible = true;
  }

  private async saveEdit(): Promise<void> {
    const name: string = this.editTitle.trim();
    if (name.length === 0) {
      this.toast('收藏夹名称不能为空');
      return;
    }
    if (this.editBusy) {
      return;
    }
    this.editBusy = true;
    try {
      await LibraryService.editFolder(this.folderId, name, this.editPrivacy);
      this.title = name;
      this.editVisible = false;
      this.toast('已保存');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '保存失败');
    } finally {
      this.editBusy = false;
    }
  }

  // ---------------- 行操作 ----------------

  private static keyOf(item: LibraryItem): string {
    return item.card.bvid.length > 0 ? item.card.bvid : `${item.card.aid}`;
  }

  private isSelected(item: LibraryItem): boolean {
    return this.selectedKeys.indexOf(FavFolderPage.keyOf(item)) >= 0;
  }

  private openVideo(item: LibraryItem): void {
    if (this.selectMode) {
      this.toggleSelect(item);
      return;
    }
    if (this.pathStack === undefined) {
      this.toast('播放页暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'video',
      new VideoOpenParam(item.card.bvid, item.card.aid, item.card.cid));
  }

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
      console.warn(`MuLiFavFolder share failed: ${String(err)}`);
      this.toast('分享未完成');
    }
  }

  private metaLine(item: LibraryItem): string {
    const author: string = item.card.author.length > 0 ? item.card.author : '未知 UP';
    const when: string = pubDateText(item.timeTs);
    return when.length > 0 ? `${author} · 收藏于 ${when}` : author;
  }

  // ---------------- 长按浮起菜单（V2.2.2） ----------------

  /** 行节点的稳定 id（量锚点位置用） */
  private rowNodeId(item: LibraryItem): string {
    return `muli_fav_row_${FavFolderPage.keyOf(item)}`;
  }

  private windowHeight(): number {
    return this.pageH > 0 ? this.pageH : 800;
  }

  /** 浮起卡顶端：贴着被长按的那一行，并夹在屏幕内 */
  private clampMenuTop(anchorY: number): number {
    const cardTop: number = anchorY > 0 ? anchorY - 8 : 120;
    const bottomLimit: number = this.windowHeight() - MENU_EST_HEIGHT - 12;
    const minTop: number = 12;
    if (bottomLimit <= minTop) {
      return minTop;
    }
    return Math.max(minTop, Math.min(cardTop, bottomLimit));
  }

  private measureRowTop(item: LibraryItem): number {
    try {
      const rect = componentUtils.getRectangleById(this.rowNodeId(item));
      const y: number = this.getUIContext().px2vp(rect.windowOffset.y);
      if (y >= 0) {
        return y;
      }
    } catch (err) {
      console.warn(`MuLiFavFolder measure row failed: ${String(err)}`);
    }
    return -1;
  }

  /** 当前挂着菜单的那一行（被长按的视频） */
  private menuItem(): LibraryItem | null {
    if (this.menuKey.length === 0) {
      return null;
    }
    for (let i = 0; i < this.items.length; i++) {
      if (FavFolderPage.keyOf(this.items[i]) === this.menuKey) {
        return this.items[i];
      }
    }
    return null;
  }

  /** 当前选中的视频（按 selectedKeys 顺序取实际行） */
  private selectedItems(): Array<LibraryItem> {
    const picked: Array<LibraryItem> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (this.selectedKeys.indexOf(FavFolderPage.keyOf(this.items[i])) >= 0) {
        picked.push(this.items[i]);
      }
    }
    return picked;
  }

  private closeMenuSilently(): void {
    if (this.menuKey.length === 0) {
      return;
    }
    this.menuKey = '';
    CardMenuBus.hide();
  }

  /** 长按一行：普通态弹单视频菜单；多选态长按已选中的视频弹批量菜单 */
  private openMenu(item: LibraryItem): void {
    if (this.selectMode) {
      if (!this.isSelected(item)) {
        return;
      }
      const picked: Array<LibraryItem> = this.selectedItems();
      if (picked.length === 0) {
        return;
      }
      this.menuKey = FavFolderPage.keyOf(item);
      this.menuTop = this.clampMenuTop(this.measureRowTop(item));
      CardMenuBus.show(new CardMenuSpec(picked[0].card.title,
        picked.length > 1 ? `已选 ${picked.length} 个视频` : this.menuSubtitle(picked[0]),
        picked[0].card.cover, this.menuTop, this.batchActions(picked), this.batchRows(picked)), () => {
        this.menuKey = '';
      });
      return;
    }
    this.menuKey = FavFolderPage.keyOf(item);
    this.menuTop = this.clampMenuTop(this.measureRowTop(item));
    CardMenuBus.show(new CardMenuSpec(item.card.title.length > 0 ? item.card.title : '已失效的视频',
      this.menuSubtitle(item), item.card.cover, this.menuTop, this.singleActions(item), this.singleRows(item)), () => {
      this.menuKey = '';
    });
  }

  private menuSubtitle(item: LibraryItem): string {
    const author: string = item.card.author.length > 0 ? item.card.author : '未知 UP';
    const when: string = pubDateText(item.timeTs);
    return when.length > 0 ? `${author} · 收藏于 ${when}` : author;
  }

  /** 单视频：上排 分享 / 多选 */
  private singleActions(item: LibraryItem): Array<MenuActionItem> {
    const actions: Array<MenuActionItem> = [];
    actions.push(new MenuActionItem('分享', $r('sys.symbol.share'), () => {
      this.shareItem(item);
    }));
    actions.push(new MenuActionItem('多选', $r('sys.symbol.checkmark_circle'), () => {
      this.enterSelectWith(item);
    }));
    return actions;
  }

  /** 单视频：下排 复制到 / 移动到（无「减推此视频」） */
  private singleRows(item: LibraryItem): Array<MenuTextRow> {
    const rows: Array<MenuTextRow> = [];
    rows.push(new MenuTextRow('视频复制到', $r('sys.symbol.plus_square_on_square'), () => {
      this.openPicker('copy', [item.card.aid]);
    }));
    rows.push(new MenuTextRow('视频移动到', $r('sys.symbol.arrow_right_folder_circle'), () => {
      this.openPicker('move', [item.card.aid]);
    }));
    rows.push(new MenuTextRow('下载封面', $r('sys.symbol.picture'), () => {
      this.saveCover(item);
    }, false, true));
    rows.push(new MenuTextRow('复制BV号', $r('sys.symbol.link'), () => {
      this.copyText(item.card.bvid, 'BV 号已复制');
    }));
    rows.push(new MenuTextRow('访问UP主', $r('sys.symbol.person_crop_circle_fill_1'), () => {
      this.openAuthor(item);
    }, false, true));
    rows.push(new MenuTextRow('举报此视频', $r('sys.symbol.exclamationmark_circle'), () => {
      this.reportVideo(item);
    }));
    rows.push(new MenuTextRow('拉黑此UP主', $r('sys.symbol.lock'), () => {
      this.confirmBlock(item);
    }, true, true));
    return rows;
  }

  /** 多选态长按已选视频：上排 分享 / 多选（退出多选） */
  private batchActions(picked: Array<LibraryItem>): Array<MenuActionItem> {
    const actions: Array<MenuActionItem> = [];
    actions.push(new MenuActionItem('分享', $r('sys.symbol.share'), () => {
      this.shareMany(picked);
    }));
    actions.push(new MenuActionItem('多选', $r('sys.symbol.checkmark_circle'), () => {
      this.exitSelect();
    }));
    return actions;
  }

  /** 多选态长按已选视频：下排 视频复制 / 视频移动 / 视频删除 */
  private batchRows(picked: Array<LibraryItem>): Array<MenuTextRow> {
    const aids: Array<number> = [];
    for (let i = 0; i < picked.length; i++) {
      if (picked[i].card.aid > 0) {
        aids.push(picked[i].card.aid);
      }
    }
    const rows: Array<MenuTextRow> = [];
    rows.push(new MenuTextRow('视频复制', $r('sys.symbol.plus_square_on_square'), () => {
      this.openPicker('copy', aids);
    }));
    rows.push(new MenuTextRow('视频移动', $r('sys.symbol.arrow_right_folder_circle'), () => {
      this.openPicker('move', aids);
    }));
    rows.push(new MenuTextRow('视频删除', $r('sys.symbol.trash'), () => {
      this.confirmBatchRemove();
    }, true, true));
    return rows;
  }

  /** 多选：进入多选态并预选被长按的那条 */
  private enterSelectWith(item: LibraryItem): void {
    this.selectMode = true;
    this.selectedKeys = [FavFolderPage.keyOf(item)];
  }

  // ---------------- 行操作：分享 / 复制 / 封面 / UP 主 / 举报 / 拉黑 ----------------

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

  /** 多选分享：把所有选中视频的标题 + 链接拼成一段文本 */
  private async shareMany(picked: Array<LibraryItem>): Promise<void> {
    const lines: Array<string> = [];
    for (let i = 0; i < picked.length; i++) {
      const card = picked[i].card;
      const url: string = card.bvid.length > 0 ? ` https://www.bilibili.com/video/${card.bvid}` : '';
      lines.push(`${card.title.length > 0 ? card.title : '沐哩视频'}${url}`);
    }
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: `分享 ${picked.length} 个视频`,
        content: lines.join('\n')
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`MuLiFavFolder shareMany failed: ${String(err)}`);
      this.toast('分享未完成');
    }
  }

  private openAuthor(item: LibraryItem): void {
    const mid: number = item.card.authorMid;
    if (mid <= 0) {
      this.toast('UP 主信息缺失');
      return;
    }
    if (this.pathStack === undefined) {
      this.toast('用户主页暂不可用');
      return;
    }
    pushParamPage(this.pathStack, 'user', new UserOpenParam(mid));
  }

  private async saveCover(item: LibraryItem): Promise<void> {
    const cover: string = item.card.cover;
    if (cover.length === 0) {
      this.toast('没有可下载的封面');
      return;
    }
    const tempPath: string = `${this.context().cacheDir}/muli_cover_${Date.now()}.jpg`;
    try {
      const request: http.HttpRequest = http.createHttp();
      try {
        const response: http.HttpResponse = await request.request(cover, {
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
      const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context());
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`muli_cover_${item.card.aid > 0 ? item.card.aid : Date.now()}.jpg`];
      const uris: Array<string> = await viewPicker.save(options);
      if (uris.length === 0) {
        return;
      }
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
      console.warn(`MuLiFavFolder saveCover failed: ${String(err)}`);
      this.toast(err instanceof Error ? err.message : '封面保存失败');
    } finally {
      try {
        if (fileIo.accessSync(tempPath)) {
          fileIo.unlinkSync(tempPath);
        }
      } catch (err) {
        console.warn(`MuLiFavFolder saveCover cleanup skipped: ${String(err)}`);
      }
    }
  }

  private reportVideo(item: LibraryItem): void {
    if (item.card.aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    const url: string = `https://www.bilibili.com/blackboard/report.html?aid=${item.card.aid}`;
    try {
      this.context().openLink(url, { appLinkingOnly: false }).catch((err: Object) => {
        console.warn(`MuLiFavFolder report failed: ${String(err)}`);
        this.toast('打开举报页失败');
      });
    } catch (err) {
      this.toast('打开举报页失败');
    }
  }

  private confirmBlock(item: LibraryItem): void {
    const mid: number = item.card.authorMid;
    if (mid <= 0) {
      this.toast('UP 主信息缺失');
      return;
    }
    const author: string = item.card.author.length > 0 ? item.card.author : `UID ${mid}`;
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
          this.doBlockUser(mid);
        }
      }
    });
  }

  private async doBlockUser(mid: number): Promise<void> {
    try {
      await InteractiveService.blockUser(mid);
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '拉黑失败');
      return;
    }
    const rest: Array<LibraryItem> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].card.authorMid !== mid) {
        rest.push(this.items[i]);
      }
    }
    this.items = rest;
    this.toast('已拉黑');
  }

  // ---------------- 复制到 / 移动到（目标收藏夹选择） ----------------

  private async openPicker(mode: string, aids: Array<number>): Promise<void> {
    const valid: Array<number> = [];
    for (let i = 0; i < aids.length; i++) {
      if (aids[i] > 0) {
        valid.push(aids[i]);
      }
    }
    if (valid.length === 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    this.pickMode = mode;
    this.pickAids = valid;
    this.pickFolders = [];
    this.pickVisible = true;
    try {
      const all: Array<FavFolder> = await LibraryService.folders();
      this.pickFolders = all;
    } catch (err) {
      this.pickVisible = false;
      this.toast(err instanceof Error ? err.message : '获取收藏夹失败');
    }
  }

  /** 目标夹是否可选：复制可到任意夹；移动只能到本夹以外的夹 */
  private pickTargets(): Array<FavFolder> {
    const list: Array<FavFolder> = [];
    for (let i = 0; i < this.pickFolders.length; i++) {
      const folder: FavFolder = this.pickFolders[i];
      if (this.pickMode === 'move' && folder.id === this.folderId) {
        continue;
      }
      list.push(folder);
    }
    return list;
  }

  private pickTitle(): string {
    const count: number = this.pickAids.length;
    const prefix: string = this.pickMode === 'move' ? '移动' : '复制';
    return count > 1 ? `${prefix} ${count} 个视频到` : `${prefix}视频到`;
  }

  private async doPick(target: FavFolder): Promise<void> {
    if (this.pickBusy) {
      return;
    }
    this.pickBusy = true;
    const mode: string = this.pickMode;
    const aids: Array<number> = this.pickAids.slice();
    try {
      if (mode === 'move') {
        // 移动到：一个请求里同时收进目标夹、从本夹移出（与收藏面板「确定」同一条接口）
        for (let i = 0; i < aids.length; i++) {
          await LibraryService.favDealMany(aids[i], [target.id], [this.folderId]);
        }
        const drop: Set<number> = new Set();
        for (let i = 0; i < aids.length; i++) {
          drop.add(aids[i]);
        }
        const kept: Array<LibraryItem> = [];
        for (let i = 0; i < this.items.length; i++) {
          if (!drop.has(this.items[i].card.aid)) {
            kept.push(this.items[i]);
          }
        }
        this.items = kept;
        this.total = kept.length > 0 ? kept.length : this.total;
        this.selectMode = false;
        this.selectedKeys = [];
        this.toast(`已移动到「${target.title}」`);
      } else {
        for (let i = 0; i < aids.length; i++) {
          await LibraryService.favDealMany(aids[i], [target.id], []);
        }
        this.toast(`已复制 ${aids.length} 个视频到「${target.title}」`);
      }
      this.pickVisible = false;
    } catch (err) {
      this.toast(err instanceof Error ? err.message : (mode === 'move' ? '移动失败' : '复制失败'));
    } finally {
      this.pickBusy = false;
    }
  }

  @Builder
  pickSheet() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.pickTitle())
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.pickBusy) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color($r('app.color.text_tertiary'))
        }
      }
      .width('100%')

      if (this.pickFolders.length === 0) {
        Text(this.pickMode === 'move' ? '没有其他收藏夹可移动' : '还没有可选的收藏夹')
          .fontSize(13)
          .fontColor($r('app.color.text_tertiary'))
          .padding({ top: 24, bottom: 24 })
      } else {
        List({ space: 8 }) {
          ForEach(this.pickTargets(), (folder: FavFolder) => {
            ListItem() {
              Row({ space: 10 }) {
                if (folder.cover.length > 0) {
                  Image(folder.cover)
                    .width(72)
                    .height(42)
                    .objectFit(ImageFit.Cover)
                    .borderRadius(8)
                    .alt($r('app.color.bg_field'))
                } else {
                  Row() {
                    SymbolGlyph($r('sys.symbol.folder'))
                      .fontSize(18)
                      .fontColor([$r('app.color.text_tertiary')])
                  }
                  .width(72)
                  .height(42)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor($r('app.color.bg_field'))
                  .borderRadius(8)
                }
                Column({ space: 2 }) {
                  Text(folder.title)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${folder.count} 个视频${folder.contains ? ' · 已收藏' : ''}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .height(62)
              .padding({ left: 10, right: 10 })
              .backgroundColor($r('app.color.bg_field'))
              .borderRadius(14)
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.doPick(folder);
              })
            }
          }, (folder: FavFolder) => `${this.pickMode}_${folder.id}`)
        }
        .width('100%')
        .constraintSize({ maxHeight: 320 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2, top: 20, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
  }

  // ---------------- 视图 ----------------

  @Builder
  itemRow(item: LibraryItem) {
    Row({ space: 10 }) {
      if (this.selectMode) {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(22)
            .height(22)
            .fill(this.isSelected(item) ? $r('app.color.brand_primary') : Color.Transparent)
            .stroke(this.isSelected(item) ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
            .strokeWidth(1.5)
          if (this.isSelected(item)) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(13)
              .fontColor([$r('app.color.text_on_brand')])
          }
        }
        .width(28)
        .height(28)
      }

      Stack({ alignContent: Alignment.Bottom }) {
        Image(item.card.cover)
          .width(ROW_COVER_W)
          .height(ROW_COVER_H)
          .objectFit(ImageFit.Cover)
          .borderRadius(7)
          .alt($r('app.color.bg_field'))
          .draggable(false)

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
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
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

      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(16)
          .fontColor([$r('app.color.text_on_brand')])
        Text('移出')
          .fontSize(12)
          .fontColor($r('app.color.text_on_brand'))
      }
      .width(SWIPE_ACTION_W)
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.danger'))
      .onClick(() => {
        if (item.card.aid > 0) {
          this.batchRemove([item.card.aid]);
        }
      })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  loginBlock() {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
        .fontSize(34)
        .fontColor([$r('app.color.text_tertiary')])
      Text('登录后查看这个收藏夹')
        .fontSize(15)
        .fontColor($r('app.color.text_secondary'))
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
        if (this.pathStack !== undefined) {
          this.pathStack.pushPathByName('login', '');
        }
      })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 3, right: PAGE_PADDING * 3, top: 96, bottom: 60 })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  listBody() {
    List({ scroller: this.scroller }) {
      // 标题栏是透明浮层（HdsNavDestination），列表要自己让出这条高度；
      // ignoreLayoutSafeArea(TOP) 后列表从屏幕顶端开始，这里要补上「状态栏 + 标题栏」整条高度
      ListItem() {
        Row()
          .width('100%')
          .height(this.statusBarH + TITLE_BAR_HEIGHT + 8)
      }

      if (!this.loggedIn) {
        ListItem() {
          this.loginBlock()
        }
      } else if (this.loading && this.items.length === 0) {
        ListItem() {
          StateView({ kind: 'loading', message: '正在加载收藏内容' })
        }
      } else if (this.errorText.length > 0 && this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'error',
            message: this.errorText,
            hint: '下拉或点重试再试一次',
            onRetry: () => {
              this.loadFirst();
            }
          })
        }
      } else if (this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'empty',
            message: '这个收藏夹还是空的',
            hint: '在播放页点「收藏」就能把视频放进来'
          })
        }
      } else {
        ForEach(this.items, (item: LibraryItem) => {
          ListItem() {
            this.itemRow(item)
          }
          .id(this.rowNodeId(item))
          .gesture(LongPressGesture({ repeat: false, duration: 450 }).onAction(() => {
            this.openMenu(item);
          }))
          .swipeAction({
            end: {
              builder: () => {
                this.rowActions(item)
              }
            },
            edgeEffect: SwipeEdgeEffect.Spring
          })
        }, (item: LibraryItem, index: number) => `${index}_${FavFolderPage.keyOf(item)}`)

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

      // 多选态时给底部操作条让位
      ListItem() {
        Row()
          .width('100%')
          .height(this.selectMode ? 108 : 48)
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

  /** 多选态底部操作条：全选 / 移出 */
  @Builder
  selectBar() {
    Row({ space: 10 }) {
      Row({ space: 6 }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(20)
            .height(20)
            .fill(this.allSelected() ? $r('app.color.brand_primary') : Color.Transparent)
            .stroke(this.allSelected() ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
            .strokeWidth(1.5)
          if (this.allSelected()) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(12)
              .fontColor([$r('app.color.text_on_brand')])
          }
        }
        .width(22)
        .height(22)
        Text(this.allSelected() ? '取消全选' : '全选')
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      .height(40)
      .padding({ left: 12, right: 14 })
      .borderRadius(20)
      .backgroundColor($r('app.color.bg_field'))
      .onClick(() => {
        this.toggleSelectAll();
      })

      Blank()

      Text('取消')
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .height(40)
        .padding({ left: 16, right: 16 })
        .borderRadius(20)
        .backgroundColor($r('app.color.bg_field'))
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.exitSelect();
        })

      Text(this.selectedKeys.length > 0 ? `移出（${this.selectedKeys.length}）` : '移出')
        .fontSize(13)
        .fontColor($r('app.color.text_on_brand'))
        .height(40)
        .padding({ left: 16, right: 16 })
        .borderRadius(20)
        .backgroundColor(this.selectedKeys.length > 0 ? $r('app.color.danger') : $r('app.color.text_tertiary'))
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.confirmBatchRemove();
        })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.bg_card'))
    .transition(TransitionEffect.move(TransitionEdge.BOTTOM).combine(TransitionEffect.OPACITY)
      .animation({ duration: 180, curve: Curve.FastOutSlowIn }))
  }

  // ---------------- 标题栏（自绘） ----------------

  @Builder
  titleRow() {
    Row({ space: 8 }) {
      // 返回键
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(TITLE_ICON_SIZE - 3)
          .fontColor([$r('app.color.text_primary')])
      }
      .width(TITLE_ICON_HIT)
      .height(TITLE_ICON_HIT)
      .justifyContent(FlexAlign.Center)
      .borderRadius(TITLE_ICON_HIT / 2)
      .onClick(() => {
        if (this.pathStack !== undefined) {
          this.pathStack.pop();
        }
      })
      .accessibilityText('返回')

      // 标题
      Text(this.titleText())
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      // 搜索这个收藏夹
      Row() {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(TITLE_ICON_SIZE - 3)
          .fontColor([$r('app.color.text_primary')])
      }
      .width(TITLE_ICON_HIT)
      .height(TITLE_ICON_HIT)
      .justifyContent(FlexAlign.Center)
      .borderRadius(TITLE_ICON_HIT / 2)
      .onClick(() => {
        this.openSearch();
      })
      .accessibilityText('搜索这个收藏夹')

      // 更多
      Row() {
        Image($r('app.media.more'))
          .width(TITLE_ICON_SIZE)
          .height(TITLE_ICON_SIZE)
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .fillColor($r('app.color.text_primary'))
      }
      .width(TITLE_ICON_HIT)
      .height(TITLE_ICON_HIT)
      .justifyContent(FlexAlign.Center)
      .borderRadius(TITLE_ICON_HIT / 2)
      .bindMenu(this.moreMenu())
      .accessibilityText('更多')
    }
    .width('100%')
    .height(TITLE_BAR_HEIGHT)
    .padding({ left: 12, right: 12 })
    .alignItems(VerticalAlign.Center)
  }

  // ---------------- 更多菜单（系统 bindMenu，浮在右上角） ----------------

  @Builder
  sortSubMenu() {
    Menu() {
      MenuItem({ content: '最近收藏' })
        .selected(this.sortMode === SORT_RECENT)
        .onClick(() => {
          this.pickSort(SORT_RECENT);
        })
      MenuItem({ content: '最早收藏' })
        .selected(this.sortMode === SORT_OLDEST)
        .onClick(() => {
          this.pickSort(SORT_OLDEST);
        })
      MenuItem({ content: '播放量从高到低' })
        .selected(this.sortMode === SORT_VIEW)
        .onClick(() => {
          this.pickSort(SORT_VIEW);
        })
    }
  }

  @Builder
  moreMenu() {
    Menu() {
      MenuItem({ content: '多选视频' })
        .onClick(() => {
          this.enterSelect();
        })
      MenuItem({ content: '排序视频' })
        .subMenuBuilder(() => {
          this.sortSubMenu();
        })
      MenuItem({ content: '清空无效内容' })
        .onClick(() => {
          this.confirmCleanInvalid();
        })
      MenuItem({ content: '编辑收藏夹' })
        .onClick(() => {
          this.openEdit();
        })
    }
  }

  @Builder
  editSheet() {
    Column({ space: 14 }) {
      Text('编辑收藏夹')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))

      TextInput({ text: this.editTitle, placeholder: '收藏夹名称' })
        .height(44)
        .fontSize(14)
        .backgroundColor($r('app.color.bg_field'))
        .borderRadius(12)
        .maxLength(40)
        .onChange((value: string) => {
          this.editTitle = value;
        })

      Row({ space: 8 }) {
        Text('私密收藏夹')
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.editPrivacy === 1 })
          .selectedColor($r('app.color.brand_primary'))
          .onChange((on: boolean) => {
            this.editPrivacy = on ? 1 : 0;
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
            this.editVisible = false;
          })
        Row() {
          if (this.editBusy) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.text_on_brand'))
          } else {
            Text('保存')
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
          this.saveEdit();
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 2, right: PAGE_PADDING * 2, top: 20, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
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

        if (this.selectMode) {
          Column() {
            Blank()
            this.selectBar()
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .width('100%')
      .height('100%')
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        const h: number = Number(newValue.height);
        if (h > 0) {
          this.pageH = h;
        }
      })
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: '' },
        stackBuilder: () => {
          this.titleRow();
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
    .onBackPressed(() => {
      if (this.menuKey.length > 0) {
        CardMenuBus.dismiss();
        return true;
      }
      if (this.selectMode) {
        this.exitSelect();
        return true;
      }
      return false;
    })
    .hideBackButton(true)
    .bindSheet($$this.editVisible, this.editSheet(), {
      height: 300,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.pickVisible, this.pickSheet(), {
      height: 440,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_card')
    })
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
