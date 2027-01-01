import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { MaterialScope } from '../common/Materials';
import { PAGE_PADDING } from '../common/DesignSpec';
import { shortCount } from '../common/Format';
import { FollowTag, RelationPage, RelationUser, UserOpenParam } from '../model/BiliModels';
import { SpaceService } from '../services/SpaceService';
import { AuthService } from '../services/AuthService';
import { LibraryService } from '../services/LibraryService';
import { StateView } from '../components/StateView';
import { pushParamPage } from '../common/AppNav';

const ROW_AVATAR: number = 46;
const ROW_HEIGHT: number = 72;
const SEARCH_INPUT_ID: string = 'muli_relation_search_input';
const MENU_W: number = 200;
const TAG_ALL: number = 0;
const KIND_FOLLOWING: string = 'following';
const KIND_FANS: string = 'fans';

/** 「全部」那个胶囊：接口不返回，本地补一条（tagid=0 表示不带 tagid 查询） */
function tagAll(): FollowTag {
  return { tagid: TAG_ALL, name: '全部', count: 0 };
}

/**
 * 关注 / 粉丝列表页（V2.1.8 需求 D2）。
 *
 * 从「我的 - 粉丝 / 关注」进来，走通用路由（pushParamPage('relation', RelationOpenParam)），
 * 所以从别人的主页也能复用同一页看他的关注列表。
 *
 * 版式与收藏夹二级页保持一致：
 * - 标题栏透明浮层，右侧「搜索」+「更多」；
 * - 标题栏下面固定一条横排分组 tabs（只有关注列表有分组，粉丝没有）；
 * - 列表是头像 + 昵称 + 签名的行，右侧一个关注 / 已关注按钮。
 *
 * 搜索：这两个接口都没有 keyword 参数，所以只在已经加载出来的行里按昵称 / 签名过滤，
 * 提示里写清是在已加载的列表里找，不假装是全量搜索。
 */
@Component
export struct RelationPageView {
  pathStack: NavPathStack | undefined = undefined;
  /** 'following' = 关注，'fans' = 粉丝 */
  @Prop kind: string = KIND_FOLLOWING;
  /** 看谁的列表：0 表示自己 */
  @Prop mid: number = 0;
  /** 状态栏高度（vp）：搜索条铺到状态栏下面用 */
  @Prop statusBarH: number = 32;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State users: Array<RelationUser> = [];
  @State tags: Array<FollowTag> = [];
  @State tagId: number = TAG_ALL;
  @State loading: boolean = true;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  @State noteText: string = '';
  @State hasMore: boolean = false;
  @State total: number = 0;
  @State loggedIn: boolean = false;
  @State searchVisible: boolean = false;
  @State searchDraft: string = '';
  @State searchActive: boolean = false;
  @State searching: boolean = false;
  @State menuVisible: boolean = false;
  @State groupVisible: boolean = false;
  @State groupName: string = '';
  @State groupBusy: boolean = false;
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  /** 正在提交关注请求的 mid 集合（防止连点） */
  @State pendingMids: Array<number> = [];
  private page: number = 1;
  private searchBackup: Array<RelationUser> = [];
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

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
  }

  private titleText(): string {
    // 选中某个分组时标题显示分组名，比「关注」更有信息量（V2.1.8 实测后补）
    if (this.isFollowingKind() && this.tagId !== TAG_ALL) {
      const tagName: string = this.tagNameOf(this.tagId);
      if (tagName.length > 0) {
        return this.total > 0 ? `${tagName} · ${shortCount(this.total)}` : tagName;
      }
    }
    if (this.kind === KIND_FANS) {
      return this.total > 0 ? `粉丝 · ${shortCount(this.total)}` : '粉丝';
    }
    return this.total > 0 ? `关注 · ${shortCount(this.total)}` : '关注';
  }

  private tagNameOf(tagId: number): string {
    for (let i = 0; i < this.tags.length; i++) {
      if (this.tags[i].tagid === tagId) {
        return this.tags[i].name;
      }
    }
    return '';
  }

  /** 空列表文案：分组里没人要跟「还没关注任何人」区分开 */
  private emptyMessage(): string {
    if (this.kind === KIND_FANS) {
      return '还没有粉丝';
    }
    if (this.tagId !== TAG_ALL) {
      return '这个分组里还没有人';
    }
    return '还没有关注任何人';
  }

  private emptyHint(): string {
    if (this.kind !== KIND_FANS && this.tagId !== TAG_ALL) {
      // 分组里的人是在 UP 主页「分组」面板里加进去的，这里给个指路文案
      return '进 UP 主主页点「分组」把人加进来';
    }
    return '';
  }

  private isFollowingKind(): boolean {
    return this.kind !== KIND_FANS;
  }

  /** 目标 mid：0 表示看自己的，用本地登录态补上 */
  private targetMid(): number {
    if (this.mid > 0) {
      return this.mid;
    }
    return LibraryService.mid();
  }

  /** 当前 tab 的人数：分组接口不返 total，用它兜住标题里的数字 */
  private tagCountOf(tagId: number): number {
    if (tagId === TAG_ALL) {
      return 0;
    }
    for (let i = 0; i < this.tags.length; i++) {
      if (this.tags[i].tagid === tagId) {
        return this.tags[i].count;
      }
    }
    return 0;
  }

  /** 分组接口不返回 attribute：看自己的关注列表时把整页标记成已关注 */
  private markAllFollowed(): void {
    const next: Array<RelationUser> = [];
    for (let i = 0; i < this.users.length; i++) {
      const user: RelationUser = this.users[i];
      if (!user.followed) {
        user.followed = true;
      }
      next.push(user);
    }
    this.users = next;
  }

  private async loadFirst(): Promise<void> {
    const target: number = this.targetMid();
    if (target <= 0) {
      this.users = [];
      this.loading = false;
      this.errorText = '账号未登录，请先登录';
      return;
    }
    this.loading = this.users.length === 0;
    this.errorText = '';
    this.noteText = '';
    this.page = 1;
    try {
      if (this.isFollowingKind()) {
        const tags: Array<FollowTag> = [tagAll()];
        try {
          const raw: Array<FollowTag> = await SpaceService.followTags();
          for (let i = 0; i < raw.length; i++) {
            // 接口自己会带一条 tagid=0 的「全部」，上面的 tagAll() 已经补过了，跳过免得重复
            if (raw[i].tagid !== TAG_ALL && raw[i].name.length > 0) {
              tags.push(raw[i]);
            }
          }
        } catch (err) {
          // 分组拉不到不影响看列表，全部 tab 兜着用
        }
        this.tags = tags;
        const pageData: RelationPage = await SpaceService.followings(target, this.tagId, 1);
        this.users = pageData.items;
        // 分组接口（/x/relation/tag）不返回 total，退回分组自带的人数，
        // 否则标题会掉成光秃秃的「关注」（V2.1.8 修）
        this.total = pageData.total > 0 ? pageData.total : this.tagCountOf(this.tagId);
        // 分组接口也不返回 attribute，看自己的关注列表时列表里的人必然是已关注，
        // 不补一下右侧会全显示成「关注」按钮（V2.1.8 修）
        if (SpaceService.isSelf(target)) {
          this.markAllFollowed();
        }
        this.hasMore = pageData.hasMore;
      } else {
        this.tags = [];
        this.tagId = TAG_ALL;
        const pageData: RelationPage = await SpaceService.followers(target, 1);
        this.users = pageData.items;
        this.total = pageData.total;
        this.hasMore = pageData.hasMore;
      }
      if (this.isFollowingKind() && this.total === 0 && this.users.length === 0) {
        // 空态文案交给 emptyMessage()，这里不再重复写 noteText
        this.noteText = '';
      }
    } catch (err) {
      this.errorText = err instanceof Error ? err.message : '列表加载失败';
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private async loadMore(): Promise<void> {
    if (!this.hasMore || this.loadingMore || this.loading || this.searchActive) {
      return;
    }
    const target: number = this.targetMid();
    if (target <= 0) {
      return;
    }
    this.loadingMore = true;
    try {
      const next: number = this.page + 1;
      const pageData: RelationPage = this.isFollowingKind()
        ? await SpaceService.followings(target, this.tagId, next)
        : await SpaceService.followers(target, next);
      const seen: Array<number> = [];
      for (let i = 0; i < this.users.length; i++) {
        seen.push(this.users[i].mid);
      }
      const merged: Array<RelationUser> = this.users.slice();
      for (let i = 0; i < pageData.items.length; i++) {
        const user: RelationUser = pageData.items[i];
        if (seen.indexOf(user.mid) < 0) {
          seen.push(user.mid);
          merged.push(user);
        }
      }
      this.users = merged;
      this.page = next;
      this.hasMore = pageData.hasMore;
      if (this.isFollowingKind() && this.tagId !== TAG_ALL && SpaceService.isSelf(target)) {
        this.markAllFollowed();
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加载更多失败');
    } finally {
      this.loadingMore = false;
    }
  }

  private async pickTag(tagId: number): Promise<void> {
    if (this.tagId === tagId) {
      return;
    }
    this.tagId = tagId;
    this.users = [];
    this.searchActive = false;
    this.hasMore = false;
    this.scroller.scrollEdge(Edge.Top);
    await this.loadFirst();
  }

  private openSearch(): void {
    if (this.searchVisible) {
      return;
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.FastOutSlowIn }, () => {
      this.searchVisible = true;
    });
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(SEARCH_INPUT_ID);
      } catch (err) {
        // 聚焦失败不影响手动点输入框
      }
    }, 80);
  }

  private closeSearch(): void {
    this.getUIContext().animateTo({ duration: 160, curve: Curve.FastOutSlowIn }, () => {
      this.searchVisible = false;
    });
    this.clearSearch();
  }

  private async runSearch(): Promise<void> {
    const word: string = this.searchDraft.trim();
    if (word.length === 0) {
      this.clearSearch();
      return;
    }
    if (!this.searchActive) {
      this.searchBackup = this.users.slice();
      this.searchBackupMore = this.hasMore;
    }
    this.searching = true;
    const lower: string = word.toLowerCase();
    const hits: Array<RelationUser> = [];
    for (let i = 0; i < this.searchBackup.length; i++) {
      const user: RelationUser = this.searchBackup[i];
      if (user.name.toLowerCase().indexOf(lower) >= 0 ||
        user.sign.toLowerCase().indexOf(lower) >= 0) {
        hits.push(user);
      }
    }
    this.users = hits;
    this.hasMore = false;
    this.searching = false;
    this.searchActive = true;
    this.scroller.scrollEdge(Edge.Top);
    this.toast(hits.length > 0 ? `在已加载的列表里找到 ${hits.length} 位`
      : `已加载的列表里没有匹配「${word}」的用户`);
  }

  private clearSearch(): void {
    this.searchDraft = '';
    if (!this.searchActive) {
      return;
    }
    this.users = this.searchBackup;
    this.hasMore = this.searchBackupMore;
    this.searchActive = false;
    this.scroller.scrollEdge(Edge.Top);
  }

  private openMenu(): void {
    if (this.menuVisible) {
      return;
    }
    this.getUIContext().animateTo({ duration: 140, curve: Curve.FastOutSlowIn }, () => {
      this.menuVisible = true;
    });
  }

  private closeMenu(): void {
    if (!this.menuVisible) {
      return;
    }
    this.getUIContext().animateTo({ duration: 140, curve: Curve.FastOutSlowIn }, () => {
      this.menuVisible = false;
    });
  }

  private openGroupSheet(): void {
    this.closeMenu();
    this.groupName = '';
    this.groupVisible = true;
  }

  private async saveGroup(): Promise<void> {
    const name: string = this.groupName.trim();
    if (name.length === 0) {
      this.toast('分组名称不能为空');
      return;
    }
    if (this.groupBusy) {
      return;
    }
    this.groupBusy = true;
    try {
      const tagId: number = await SpaceService.createTag(name);
      this.groupVisible = false;
      this.toast(`已新建分组「${name}」`);
      if (tagId > 0) {
        const tags: Array<FollowTag> = this.tags.slice();
        tags.push({ tagid: tagId, name: name, count: 0 });
        this.tags = tags;
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '新建分组失败');
    } finally {
      this.groupBusy = false;
    }
  }

  private isPending(mid: number): boolean {
    return this.pendingMids.indexOf(mid) >= 0;
  }

  /** 关注 / 取消关注：先乐观翻转让位，失败再回滚 */
  private async toggleFollow(user: RelationUser): Promise<void> {
    if (!this.loggedIn) {
      this.toast('请先登录后再关注');
      return;
    }
    if (user.mid <= 0 || this.isPending(user.mid)) {
      return;
    }
    const next: boolean = !user.followed;
    const pending: Array<number> = this.pendingMids.slice();
    pending.push(user.mid);
    this.pendingMids = pending;
    const users: Array<RelationUser> = this.users.slice();
    for (let i = 0; i < users.length; i++) {
      if (users[i].mid === user.mid) {
        users[i].followed = next;
      }
    }
    this.users = users;
    try {
      await SpaceService.setFollow(user.mid, next);
      this.toast(next ? '已关注' : '已取消关注');
    } catch (err) {
      const back: Array<RelationUser> = this.users.slice();
      for (let i = 0; i < back.length; i++) {
        if (back[i].mid === user.mid) {
          back[i].followed = !next;
        }
      }
      this.users = back;
      this.toast(err instanceof Error ? err.message : '操作失败');
    } finally {
      const rest: Array<number> = [];
      for (let i = 0; i < this.pendingMids.length; i++) {
        if (this.pendingMids[i] !== user.mid) {
          rest.push(this.pendingMids[i]);
        }
      }
      this.pendingMids = rest;
    }
  }

  private openUser(user: RelationUser): void {
    if (this.pathStack === undefined || user.mid <= 0) {
      return;
    }
    pushParamPage(this.pathStack, 'user', new UserOpenParam(user.mid));
  }

  private openLogin(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pushPathByName('login', '');
    }
  }

  private subLine(user: RelationUser): string {
    if (user.sign.length > 0) {
      return user.sign;
    }
    return user.follower > 0 ? `${shortCount(user.follower)} 粉丝` : '';
  }

  // ---------------- 搜索条 ----------------

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(16)
          .fontColor([$r('app.color.text_tertiary')])
        TextInput({ placeholder: '在已加载的列表里搜昵称', text: this.searchDraft })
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
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.bg_page'))
    .alignItems(VerticalAlign.Center)
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.OPACITY)
        .animation({ duration: 180, curve: Curve.FastOutSlowIn }),
      TransitionEffect.OPACITY.animation({ duration: 120, curve: Curve.FastOutSlowIn })
    ))
  }

  // ---------------- 分组 tabs ----------------

  @Builder
  tagChip(chip: FollowTag) {
    Row() {
      Text(chip.name)
        .fontSize(13)
        .fontWeight(this.tagId === chip.tagid ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.tagId === chip.tagid
          ? $r('app.color.brand_primary') : $r('app.color.text_secondary'))
        .maxLines(1)
    }
    .height(32)
    .padding({ left: 14, right: 14 })
    .backgroundColor(this.tagId === chip.tagid ? $r('app.color.brand_tint') : $r('app.color.bg_field'))
    .borderRadius(16)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.pickTag(chip.tagid);
    })
  }

  @Builder
  tagStrip() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.tags, (chip: FollowTag) => {
          this.tagChip(chip);
        }, (chip: FollowTag) => `tag_${chip.tagid}_${this.tagId === chip.tagid ? 1 : 0}`)
      }
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .height(48)
    .align(Alignment.Start)
  }

  // ---------------- 行 ----------------

  @Builder
  userRow(user: RelationUser) {
    Row({ space: 10 }) {
      Image(user.face.length > 0 ? user.face : $r('app.media.app_logo'))
        .width(ROW_AVATAR)
        .height(ROW_AVATAR)
        .borderRadius(ROW_AVATAR / 2)
        .objectFit(ImageFit.Cover)
        .alt($r('app.color.bg_field'))
        .draggable(false)

      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(user.name)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (user.official.length > 0) {
            Text(user.official)
              .fontSize(9)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.brand_tint'))
              .borderRadius(3)
              .maxLines(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.subLine(user).length > 0) {
          Text(this.subLine(user))
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row() {
        if (this.isPending(user.mid)) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(user.followed ? $r('app.color.text_tertiary') : $r('app.color.text_on_brand'))
        } else {
          Text(user.followed ? '已关注' : '关注')
            .fontSize(12)
            .fontColor(user.followed ? $r('app.color.text_secondary') : $r('app.color.text_on_brand'))
        }
      }
      .height(30)
      .padding({ left: 14, right: 14 })
      .backgroundColor(user.followed ? $r('app.color.bg_field') : $r('app.color.brand_primary'))
      .borderRadius(15)
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        this.toggleFollow(user);
      })
    }
    .width('100%')
    .height(ROW_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.openUser(user);
    })
  }

  // ---------------- 列表 ----------------

  @Builder
  loginBlock() {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
        .fontSize(34)
        .fontColor([$r('app.color.text_tertiary')])
      Text(this.kind === KIND_FANS ? '登录后查看粉丝' : '登录后查看关注')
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
        this.openLogin();
      })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 3, right: PAGE_PADDING * 3, top: 96, bottom: 60 })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  listBody() {
    List({ scroller: this.scroller }) {
      ForEach(this.users, (user: RelationUser) => {
        ListItem() {
          this.userRow(user)
        }
      }, (user: RelationUser, index: number) => `${index}_${user.mid}_${user.followed ? 1 : 0}`)

      if (this.noteText.length > 0) {
        ListItem() {
          Text(this.noteText)
            .width('100%')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .padding({ top: 40 })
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
      } else if (!this.hasMore && this.users.length >= 8) {
        ListItem() {
          Text('没有更多了')
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .padding({ top: 18 })
        }
      }

      // 底部手势条让位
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

  // ---------------- 更多菜单 ----------------

  @Builder
  menuRow(label: string, tap: () => void) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
        .maxLines(1)
    }
    .width('100%')
    .height(44)
    .padding({ left: 14, right: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      tap();
    })
  }

  @Builder
  menuDivider() {
    Divider()
      .color($r('app.color.divider'))
      .strokeWidth(0.5)
      .margin({ left: 12, right: 12 })
  }

  @Builder
  menuCard() {
    Column() {
      this.menuRow('新建分组', () => {
        this.openGroupSheet();
      })
      this.menuDivider()
      this.menuRow('黑名单', () => {
        this.closeMenu();
        this.toast('黑名单：待接入');
      })
    }
    .width(MENU_W)
    .padding({ top: 6, bottom: 6 })
    .margin({ top: 60, right: 12 })
    .backgroundColor($r('app.color.menu_card'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .borderRadius(16)
    .shadow({ radius: 28, color: $r('app.color.menu_shadow'), offsetY: 10 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }))
      .animation({ duration: 140, curve: Curve.FastOutSlowIn }))
  }

  @Builder
  groupSheet() {
    Column({ space: 14 }) {
      Text('新建分组')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))

      TextInput({ text: this.groupName, placeholder: '分组名称，例如「常看的 UP」' })
        .height(44)
        .fontSize(14)
        .backgroundColor($r('app.color.bg_field'))
        .borderRadius(12)
        .maxLength(20)
        .onChange((value: string) => {
          this.groupName = value;
        })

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
            this.groupVisible = false;
          })
        Row() {
          if (this.groupBusy) {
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
          this.saveGroup();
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
        Column() {
          // 标题栏是透明浮层（HdsNavDestination），内容自己让出这条高度
          Row()
            .width('100%')
            .height(64)

          if (this.isFollowingKind() && this.tags.length > 1) {
            this.tagStrip()
          }

          if (!this.loggedIn) {
            this.loginBlock()
          } else if (this.loading && this.users.length === 0) {
            StateView({ kind: 'loading', message: this.kind === KIND_FANS ? '正在加载粉丝' : '正在加载关注' })
          } else if (this.errorText.length > 0 && this.users.length === 0) {
            StateView({
              kind: 'error',
              message: this.errorText,
              hint: '下拉或点重试再试一次',
              onRetry: () => {
                this.loadFirst();
              }
            })
          } else if (this.users.length === 0) {
            StateView({
              kind: 'empty',
              message: this.searchActive ? '没有匹配的用户' : this.emptyMessage(),
              hint: this.searchActive ? '换个关键词试试' : this.emptyHint()
            })
          } else {
            this.listBody()
          }
        }
        .width('100%')
        .height('100%')

        if (this.searchVisible) {
          Stack({ alignContent: Alignment.TopStart }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.closeSearch();
              })
            Column() {
              Row()
                .width('100%')
                .height(this.statusBarH)
              this.searchBar()
            }
            .width('100%')
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.OPACITY.animation({ duration: 120 }))
        }

        if (this.menuVisible) {
          Stack({ alignContent: Alignment.TopEnd }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor($r('app.color.menu_veil'))
              .onClick(() => {
                this.closeMenu();
              })
            this.menuCard()
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.OPACITY.animation({ duration: 140 }))
        }
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: this.searchVisible ? '' : this.titleText() },
        menu: {
          value: this.searchVisible ? [] : [
            {
              content: {
                icon: $r('sys.symbol.magnifyingglass'),
                label: '搜索',
                action: () => {
                  this.openSearch();
                }
              }
            },
            {
              content: {
                icon: $r('app.media.mlist'),
                label: '更多',
                action: () => {
                  this.openMenu();
                }
              }
            }
          ]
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
      if (this.searchVisible) {
        this.closeSearch();
        return true;
      }
      if (this.menuVisible) {
        this.closeMenu();
        return true;
      }
      return false;
    })
    .hideBackButton(this.searchVisible)
    .bindSheet($$this.groupVisible, this.groupSheet(), {
      height: 260,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_card')
    })
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
  }
}
