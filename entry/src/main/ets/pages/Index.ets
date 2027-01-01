import { BreakpointObserver } from '../common/BreakpointObserver';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { NAV_ID, pushParamPage } from '../common/AppNav';
import { CardMenuBus, CardMenuSpec } from '../common/CardMenuBus';
import { VideoActionMenu, MENU_BOX_ID } from '../components/VideoActionMenu';
import {
  TAB_BAR_BOTTOM_MARGIN, TAB_BAR_HEIGHT, TITLE_CTRL_TEXT_SIZE, TITLE_ICON_HIT, TITLE_ICON_SIZE, TITLE_TEXT_SIZE
} from '../common/DesignSpec';
import { HomePage } from './HomePage';
import { DynamicPage } from './DynamicPage';
import { DynamicDetailPage, DynamicDetailParam } from './DynamicDetailPage';
import { HotPage } from './HotPage';
import { LivePage } from './LivePage';
import { PublishPage } from './PublishPage';
import { SearchPage } from './SearchPage';
import { MessagePage } from './MessagePage';
import { MsgFeedPage } from './MsgFeedPage';
import { MineRoutePage } from './MineRoutePage';
import { LoginPage } from './LoginPage';
import { WebLoginPage } from './WebLoginPage';
import { WebLinkPage, WebLinkParam } from './WebLinkPage';
import { ChangeLogPage } from './ChangeLogPage';
import { LibraryPage } from './LibraryPage';
import { FavFolderPage } from './FavFolderPage';
import { FavSearchPage } from './FavSearchPage';
import { RelationPageView } from './RelationPage';
import { AboutPage } from './AboutPage';
import { SettingsPage } from './SettingsPage';
import {
  SECTION_APPEARANCE, SECTION_PLAYER, SECTION_SECTIONS, SECTION_ACCESSIBILITY, SettingsDetailPage
} from './SettingsDetailPage';
import { SettingsAudioPage } from './SettingsAudioPage';
import { SettingsStoragePage } from './SettingsStoragePage';
import { SettingsCommentFilterPage } from './SettingsCommentFilterPage';
import { BlacklistPage } from './BlacklistPage';
import { SponsorBlockPage } from './SponsorBlockPage';
import { UserRoutePage } from './UserRoutePage';
import { UserSearchPage } from './UserSearchPage';
import { SpaceCollectionPage } from './SpaceCollectionPage';
import { VideoPage } from './VideoPage';
import { AuthService } from '../services/AuthService';
import { KEY_MSG_UNREAD, MessageService } from '../services/MessageService';
import { MSG_KIND_REPLY, MsgOpenParam } from '../model/MsgModels';
import { AppPrefs } from '../services/AppPrefs';
import { HoldingHandService } from '../services/HoldingHandService';
import { PiPHost } from '../services/PiPHost';
import { ScrollSignal } from '../common/ScrollSignal';
import { UserOpenParam, UserProfile, UserSearchParam, VideoOpenParam, FavFolderOpenParam,
  RelationOpenParam, SpaceCollectionParam, DynamicCard } from '../model/BiliModels';
import {
  HdsNavigation, HdsNavigationTitleMode, HdsTabs, HdsTabsController, ScrollEffectType, hdsMaterial
} from '@kit.UIDesignKit';
import { LengthMetrics, SymbolGlyphModifier, uiMaterial, window, display, componentUtils } from '@kit.ArkUI';

/**
 * 页签定义。
 * route 非空表示该页签是「入口型页签」：点击后压入二级页，页签自身不承载内容、也不保留选中态。
 */
class MainTab {
  label: string;
  normalIcon: Resource;
  selectedIcon: Resource;
  route: string;

  constructor(label: string, normalIcon: Resource, selectedIcon: Resource, route: string) {
    this.label = label;
    this.normalIcon = normalIcon;
    this.selectedIcon = selectedIcon;
    this.route = route;
  }
}

const HOME_INDEX: number = 0;
/** 浮起菜单入 / 出场时长（ms）：与卡片浮起手势同一节奏，收场不能拖沓 */
const MENU_ANIM_MS: number = 140;

const MAIN_TABS: Array<MainTab> = [
  new MainTab('首页', $r('sys.symbol.house'), $r('sys.symbol.house_fill'), ''),
  new MainTab('动态', $r('sys.symbol.paperplane'), $r('sys.symbol.paperplane_fill'), ''),
  new MainTab('发布', $r('sys.symbol.plus_circle'), $r('sys.symbol.plus_circle_fill'), 'publish'),
  new MainTab('热门', $r('sys.symbol.flame'), $r('sys.symbol.flame_fill'), ''),
  new MainTab('直播', $r('sys.symbol.dot_radiowaves_left_and_right'),
    $r('sys.symbol.dot_radiowaves_left_and_right'), '')
];

/**
 * 全应用唯一入口页：HdsNavigation 承载路由栈，HdsTabs 承载五大模块。
 * 标题栏由 Index 统一绘制（标题 / 搜索 / 消息 / 头像），页签内容不含标题栏。
 */
@Entry
@Component
struct Index {
  @StorageLink('mainTab') @Watch('onMainTabChanged') currentTab: number = HOME_INDEX;
  @State breakpoint: string = 'sm';
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State materialType: hdsMaterial.MaterialType = hdsMaterial.MaterialType.ADAPTIVE;
  @State statusBarH: number = 39;
  @State topInset: number = 95;
  /** 整窗高度（vp）：长按浮层要盖到状态栏与屏幕最底，安全区内的 100% 不够（V2.1.7） */
  @State winH: number = 800;
  @State scrollersBound: Array<Scroller> = [];
  @State chipMaterialOn: boolean = false;
  @State avatarFace: string = '';
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  /** 四类消息未读总数：标题栏消息图标上的小红点读它（MessageService 拉取后写入） */
  @StorageLink(KEY_MSG_UNREAD) msgUnreadTotal: number = 0;
  /** 滚动收起信号（由各页签 List 经 ScrollSignal 写入） */
  @StorageLink('muli_barHidden') @Watch('onBarSignal') barSignal: boolean = false;
  /** 设置里的「底部隐藏」开关 */
  @StorageLink('muli_bottomHide') @Watch('onBottomHidePref') bottomHide: boolean = true;
  /** 设置里的「字体大小」（V2.2.4 补充）：变化时立即应用系统字体缩放 */
  @StorageLink(AppPrefs.KEY_FONT_SCALE) @Watch('onFontScalePref') fontScale: number = 1;
  @State barHidden: boolean = false;
  private pathStack: NavPathStack = new NavPathStack();
  private tabsController: HdsTabsController = new HdsTabsController();
  private scrollers: Array<Scroller> = [
    new Scroller(), new Scroller(), new Scroller(), new Scroller(), new Scroller()
  ];
  private chipMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;
  private bpObserver: BreakpointObserver | undefined = undefined;
  /** 最近一次真实页签（入口型页签点击后回退到它） */
  private lastRealTab: number = HOME_INDEX;
  /** 入口型页签拦截期间的选中态回写保护 */
  private intercepting: boolean = false;
  /**
   * 卡片长按浮起菜单（V2.1.6）。
   *
   * 挂在**根 Stack**（整个窗口的最上层）：只有这样整页磨砂才能连标题栏、底部页签条一起盖住 ——
   * 页签内容里的浮层永远盖不到 HdsNavigation 的标题栏和 HdsTabs 的页签条。
   */
  @State menuSpec: CardMenuSpec | null = null;
  @State menuOn: boolean = false;
  /** 入场 / 收场时序的定时器（-1 表示空闲） */
  private menuTimer: number = -1;
  /** 首页返回确认弹窗是否已弹出（防止连按返回重复弹） */
  private exitDialogShowing: boolean = false;
  aboutToAppear(): void {
    CardMenuBus.bind((spec: CardMenuSpec | null, on: boolean) => {
      this.applyMenu(spec, on);
    });
    // P0-4：小窗托管方点「还原」时，由导航宿主按 bvid 压回一个新的播放页
    PiPHost.setRestoreNavigator((param: VideoOpenParam) => {
      pushParamPage(this.pathStack, 'video', param);
    });
    this.materialLevel = MaterialScope.detectLevel();
    this.materialType = MaterialScope.detectType();
    this.lastRealTab = this.currentTab;
    this.rebindScrollable();
    try {
      this.chipMaterialOn = uiMaterial.isImmersiveMaterialSupported();
      if (this.chipMaterialOn) {
        this.chipMaterial = new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR });
      }
    } catch (err) {
      this.chipMaterialOn = false;
      this.chipMaterial = undefined;
    }
    this.bpObserver = new BreakpointObserver(this.getUIContext().getMediaQuery(), (breakpoint: string) => {
      this.breakpoint = breakpoint;
      // 折叠 / 旋转 / 分屏后状态栏高度与整窗高度都可能变，浮层要重新对齐
      this.syncAvoidArea();
    });
    this.bpObserver.register();
    this.syncAvoidArea();
    this.refreshAvatar();
    this.refreshMsgUnread();
    // 应用设置（底部隐藏 / 默认启动页等）先灌进 AppStorage，再按默认启动页切页
    AppPrefs.load(this.getUIContext().getHostContext() as common.UIAbilityContext).then(() => {
      ScrollSignal.enabled = this.bottomHide;
      this.applyStartTab();
      this.applyFontScale();
      HoldingHandService.sync();
    }).catch(() => {
      // 设置读取失败按默认值启动
    });
  }

  /** 字体大小设置变化：立即应用（设置页改动无需重启） */
  private onFontScalePref(): void {
    this.applyFontScale();
  }

  /** 把「字体大小」下标换算成系统字体缩放比例并应用到本应用 */
  private applyFontScale(): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.getApplicationContext().setFontSizeScale(AppPrefs.fontScaleValue(this.fontScale));
    } catch (err) {
      console.warn(`MuLiFontScale apply failed: ${String(err)}`);
    }
  }

  /** 按「默认启动页」设置切到对应页签；版块未建立时回退首页 */
  private applyStartTab(): void {
    const startIndex: number = AppStorage.get<number>(AppPrefs.KEY_START_TAB) ?? 0;
    const mainIndex: number = AppPrefs.mainTabOfStart(startIndex);
    this.currentTab = mainIndex;
    this.lastRealTab = mainIndex;
    setTimeout(() => {
      try {
        this.tabsController.changeIndex(mainIndex);
      } catch (err) {
        // lg 布局下控制器可能不可用，忽略
      }
    }, 30);
  }

  private onBarSignal(): void {
    const target: boolean = this.barSignal && this.bottomHide;
    if (target === this.barHidden) {
      return;
    }
    this.barHidden = target;
  }

  private onBottomHidePref(): void {
    ScrollSignal.enabled = this.bottomHide;
    if (!this.bottomHide) {
      this.barHidden = false;
    }
  }

  private onLoginTick(): void {
    this.refreshAvatar();
    this.refreshMsgUnread();
  }

  /**
   * 拉一次消息未读总数，决定标题栏消息图标上是否挂小红点。
   * 未登录直接清空；失败静默（红点不是关键路径，不能因此打断启动）。
   */
  private refreshMsgUnread(): void {
    if (!AuthService.isLogin()) {
      MessageService.publishBadge(0);
      return;
    }
    MessageService.loadUnread().catch((err: Error) => {
      console.warn(`MuLiMessage badge failed: ${String(err)}`);
    });
  }

  /** 标题栏头像：未登录显示占位图标，已登录显示真实头像 */
  private refreshAvatar(): void {
    const profile: UserProfile = AuthService.current();
    if (profile.isLogin && profile.face.length > 0) {
      this.avatarFace = profile.face;
      return;
    }
    if (AuthService.isLogin()) {
      AuthService.loadProfile().then((loaded: UserProfile) => {
        if (loaded.isLogin && loaded.face.length > 0) {
          this.avatarFace = loaded.face;
        }
      }).catch(() => {
        // 资料加载失败时保持占位图标
      });
      return;
    }
    this.avatarFace = '';
  }

  aboutToDisappear(): void {
    CardMenuBus.unbind();
    PiPHost.setRestoreNavigator(null);
    if (this.bpObserver !== undefined) {
      this.bpObserver.unregister();
      this.bpObserver = undefined;
    }
  }

  /**
   * 首页返回手势拦截（V2.2.0）：只处理「路由栈已空、当前就在首页」的情况。
   *
   * @Entry 页面（Index）作为 Navigation 的宿主，二级页返回由 NavDestination 自身的
   * onBackPressed 消费、NavPathStack 弹栈；只有栈空、回到首页再按返回时才会走到这里。
   * 返回 true 就地消费返回手势，弹系统确认框；取消留在首页，确认 terminateSelf 退出。
   */
  onBackPress(): boolean {
    if (this.pathStack.size() > 0) {
      // 还有二级页在栈上：交给 NavDestination / NavPathStack 处理
      return false;
    }
    this.showExitDialog();
    return true;
  }

  /** 弹「确认退出」系统弹窗，确认后销毁应用 */
  private showExitDialog(): void {
    if (this.exitDialogShowing) {
      return;
    }
    this.exitDialogShowing = true;
    const ctx = this.getUIContext();
    ctx.showAlertDialog({
      title: '退出沐哩',
      message: '确定要退出应用吗？',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
          this.exitDialogShowing = false;
        }
      },
      secondaryButton: {
        value: '退出',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.exitDialogShowing = false;
          const host = ctx.getHostContext() as common.UIAbilityContext;
          host.terminateSelf().catch(() => {
            // 退出失败时兜底：再次走系统回收
          });
        }
      },
      onWillDismiss: () => {
        this.exitDialogShowing = false;
      }
    });
  }

  /**
   * 菜单渲染状态的唯一入口：挂载 → 下一帧量高度 → 拉起入场。
   *
   * 入场 / 收场的补间不靠 animateTo，而是 VideoActionMenu 根节点上的 `.animation({ duration: 140 })`：
   * 菜单挂在 Index 这棵树里，发起页的 animateTo 不一定管得到，
   * 属性级动画只认「本组件属性变了」，跨不跨树都稳。
   */
  private applyMenu(spec: CardMenuSpec | null, on: boolean): void {
    if (spec === null) {
      this.clearMenuTimer();
      this.menuSpec = null;
      this.menuOn = false;
      return;
    }
    if (this.menuSpec === null) {
      // 首次挂载：先以透明态渲染一帧，再量真实高度、拉起（否则首帧就是终态，看不到动画）
      this.clearMenuTimer();
      this.menuSpec = spec;
      this.menuOn = false;
      this.menuTimer = setTimeout(() => {
        this.menuTimer = -1;
        this.fitMenuTop();
        this.menuOn = true;
      }, 32);
      return;
    }
    this.menuSpec = spec;
    if (on) {
      this.menuOn = true;
      return;
    }
    // 收场：等属性动画走完再真正卸载
    this.menuOn = false;
    this.clearMenuTimer();
    this.menuTimer = setTimeout(() => {
      this.menuTimer = -1;
      CardMenuBus.hide();
    }, MENU_ANIM_MS + 40);
  }

  private clearMenuTimer(): void {
    if (this.menuTimer !== -1) {
      clearTimeout(this.menuTimer);
      this.menuTimer = -1;
    }
  }

  /** 按菜单实测高度把顶端收进屏幕：下沿让开底部页签条，上沿不让进状态栏 */
  private fitMenuTop(): void {
    const spec: CardMenuSpec | null = this.menuSpec;
    if (spec === null) {
      return;
    }
    try {
      const rect = componentUtils.getRectangleById(MENU_BOX_ID);
      const height: number = this.getUIContext().px2vp(rect.size.height);
      if (height <= 0) {
        return;
      }
      const winHeight: number = this.getUIContext().px2vp(display.getDefaultDisplaySync().height);
      const bottomInset: number = this.breakpoint === 'lg' ? 12 : TAB_BAR_HEIGHT + TAB_BAR_BOTTOM_MARGIN;
      const maxTop: number = winHeight - height - bottomInset;
      if (spec.top > maxTop) {
        spec.top = Math.max(this.statusBarH + 12, maxTop);
      }
    } catch (err) {
      console.warn(`MuLiIndex measure menu failed: ${String(err)}`);
    }
  }

  /** 读取系统避让区，换算标题栏所需的顶部留白 */
  private syncAvoidArea(): void {
    const ctx = this.getUIContext().getHostContext();
    window.getLastWindow(ctx).then((win: window.Window) => {
      const area: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const sb: number = Math.round(this.getUIContext().px2vp(area.topRect.height));
      this.statusBarH = sb;
      AppStorage.setOrCreate('muli_statusBarH', sb);
      this.topInset = sb + 56;
      this.winH = Math.round(this.getUIContext().px2vp(win.getWindowProperties().windowRect.height));
    }).catch(() => {
      // 取不到避让区时保留默认值，标题栏为固定高度
    });
  }

  /** 页签切换后重新绑定可滚动容器，保证标题栏滚动效果对新页签生效 */
  private rebindScrollable(): void {
    this.scrollersBound = this.scrollers.slice();
  }

  private onMainTabChanged(): void {
    if (this.currentTab < 0 || this.currentTab >= MAIN_TABS.length) {
      return;
    }
    if (MAIN_TABS[this.currentTab].route.length > 0) {
      return;
    }
    this.lastRealTab = this.currentTab;
    try {
      this.tabsController.changeIndex(this.currentTab);
    } catch (err) {
      // lg 布局下 TabsController 可能不可用，忽略
    }
  }

  private tabBarStyle(tab: MainTab): BottomTabBarStyle {
    return new BottomTabBarStyle({
      normal: new SymbolGlyphModifier(tab.normalIcon).fontColor([$r('app.color.text_tertiary')]),
      selected: new SymbolGlyphModifier(tab.selectedIcon).fontColor([$r('app.color.brand_primary')])
    }, tab.label)
      .labelStyle({
        selectedColor: $r('app.color.brand_primary'),
        unselectedColor: $r('app.color.text_tertiary')
      });
  }

  private openSearch(): void {
    this.pathStack.pushPathByName('search', '');
  }

  private openMessage(): void {
    this.pathStack.pushPathByName('message', '');
  }

  private openMine(): void {
    this.pathStack.pushPathByName('mine', '');
  }

  /** 把路由参数统一收敛成 VideoOpenParam（兼容未传参的情况） */
  private videoParamOf(param: Object): VideoOpenParam {
    if (param instanceof VideoOpenParam) {
      return param as VideoOpenParam;
    }
    return new VideoOpenParam('', 0, 0);
  }

  /** 路由参数 → 动态卡片（V2.2.6 动态详情页）：DynamicDetailParam 直传，其余给空 */
  private dynamicDetailCardOf(param: Object): DynamicCard | null {
    if (param instanceof DynamicDetailParam) {
      return (param as DynamicDetailParam).card;
    }
    return null;
  }

  /** 通用网页二级页参数：WebLinkParam 直传，字符串当 url，其余给空参数 */
  private webLinkParamOf(param: Object): WebLinkParam {
    if (param instanceof WebLinkParam) {
      return param as WebLinkParam;
    }
    if (typeof param === 'string') {
      const p: WebLinkParam = new WebLinkParam();
      p.url = param as string;
      return p;
    }
    return new WebLinkParam();
  }

  /** 合集 / 系列视频列表页参数：SpaceCollectionParam 直传，其余给空参数 */
  private spaceCollectionParamOf(param: Object): SpaceCollectionParam {
    if (param instanceof SpaceCollectionParam) {
      return param as SpaceCollectionParam;
    }
    return new SpaceCollectionParam(0, 'season', 0, '');
  }

  /** 我的收藏 / 观看历史 / 稍后再看：参数是 kind 字符串，兜底给收藏 */
  private libraryKindOf(param: Object): string {
    if (param === 'history') {
      return 'history';
    }
    if (param === 'toview') {
      return 'toview';
    }
    return 'fav';
  }

  /** 收藏夹二级页参数兜底 */
  private favFolderIdOf(param: Object): number {
    if (param instanceof FavFolderOpenParam) {
      return (param as FavFolderOpenParam).id;
    }
    if (typeof param === 'number') {
      return param as number;
    }
    return 0;
  }

  private favFolderTitleOf(param: Object): string {
    if (param instanceof FavFolderOpenParam) {
      return (param as FavFolderOpenParam).title;
    }
    return '';
  }

  private favFolderCountOf(param: Object): number {
    if (param instanceof FavFolderOpenParam) {
      return (param as FavFolderOpenParam).count;
    }
    return 0;
  }

  /** 关注页参数：'fans' = 粉丝，其余当关注 */
  private relationKindOf(param: Object): string {
    if (param instanceof RelationOpenParam) {
      return (param as RelationOpenParam).kind;
    }
    if (param === 'fans') {
      return 'fans';
    }
    return 'following';
  }

  /** 路由参数 → 消息种类：MsgOpenParam 直传，或字符串兜底 */
  private msgKindOf(param: Object): string {
    if (param instanceof MsgOpenParam) {
      return (param as MsgOpenParam).kind;
    }
    if (typeof param === 'string' && (param as string).length > 0) {
      return param as string;
    }
    return MSG_KIND_REPLY;
  }

  @Builder
  titleIconButton(icon: Resource, label: string, action: () => void, badge: number = 0) {
    Row() {
      /**
       * 未读消息用系统「标记（Badge）」显示数字，而不是只点一颗红点：
       * 参考官方「信息展示 - 标记」组件，count 超过 maxCount 时自动显示 99+，
       * count <= 0 时组件本身不显示角标（无需外层判断）。
       */
      Badge({
        count: badge,
        position: BadgePosition.RightTop,
        maxCount: 99,
        style: {
          badgeSize: 16,
          fontSize: 10,
          badgeColor: $r('app.color.danger'),
          color: $r('app.color.text_on_brand'),
          borderColor: this.chipMaterialOn ? $r('app.color.bg_page') : $r('app.color.title_chip_bg'),
          borderWidth: 1
        }
      }) {
        SymbolGlyph(icon)
          .fontSize(TITLE_ICON_SIZE)
          .fontColor([$r('app.color.text_primary')])
      }
    }
    .width(TITLE_ICON_HIT)
    .height(TITLE_ICON_HIT)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.chipMaterialOn ? Color.Transparent : $r('app.color.title_chip_bg'))
    .backgroundBlurStyle(this.chipMaterialOn ? BlurStyle.NONE : BlurStyle.COMPONENT_ULTRA_THIN)
    .systemMaterial(this.chipMaterial)
    .borderRadius(20)
    .onClick(() => {
      action();
    })
    .accessibilityText(label)
  }

  @Builder
  searchEntry() {
    Row({ space: 6 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(16)
        .fontColor([$r('app.color.text_tertiary')])
      Text('搜索你感兴趣的内容')
        .fontSize(TITLE_CTRL_TEXT_SIZE - 1)
        .fontColor($r('app.color.text_tertiary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .height(36)
    .padding({ left: 12, right: 12 })
    .borderRadius(18)
    .backgroundColor(this.chipMaterialOn ? Color.Transparent : $r('app.color.bg_field'))
    .backgroundBlurStyle(this.chipMaterialOn ? BlurStyle.NONE : BlurStyle.COMPONENT_ULTRA_THIN)
    .systemMaterial(this.chipMaterial)
    .layoutWeight(1)
    .onClick(() => {
      this.openSearch();
    })
    .accessibilityText('搜索')
  }

  @Builder
  avatarEntry() {
    Row() {
      Stack() {
        if (this.avatarFace.length > 0) {
          Image(this.avatarFace)
            .width(32)
            .height(32)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
        } else {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
            .fontSize(22)
            .fontColor([$r('app.color.text_secondary')])
        }
      }
      .width(32)
      .height(32)
      .borderRadius(16)
      .backgroundColor($r('app.color.bg_field'))
      .clip(true)
    }
    .width(TITLE_ICON_HIT)
    .height(TITLE_ICON_HIT)
    .justifyContent(FlexAlign.Center)
    // 与右侧消息 / 搜索图标同款圆形包裹：热区、圆角、底色、材质全部一致，
    // 这样左头像与右图标在标题栏里左右对称、视觉体量相等。
    .backgroundColor(this.chipMaterialOn ? Color.Transparent : $r('app.color.title_chip_bg'))
    .backgroundBlurStyle(this.chipMaterialOn ? BlurStyle.NONE : BlurStyle.COMPONENT_ULTRA_THIN)
    .systemMaterial(this.chipMaterial)
    .borderRadius(TITLE_ICON_HIT / 2)
    .onClick(() => {
      this.openMine();
    })
    .accessibilityText('我的')
  }

  @Builder
  titleBarContent() {
    // 左右两侧留白与间距必须恒等，搜索条才会真的居中：
    // 左 = padding 8 + 头像 40 + 间距 8，右 = 间距 8 + 消息 40 + padding 8。
    // 曾经给搜索条单独加 margin 补距离，结果它被推偏了 3vp，这回把间距统一交给 space。
    Row({ space: 8 }) {
      this.avatarEntry()
      if (this.currentTab === HOME_INDEX) {
        this.searchEntry()
      } else {
        Text(MAIN_TABS[this.currentTab].label)
          .fontSize(TITLE_TEXT_SIZE)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: 2, right: 8 })
        Blank()
        this.titleIconButton($r('sys.symbol.magnifyingglass'), '搜索', () => {
          this.openSearch();
        })
      }
      this.titleIconButton($r('sys.symbol.bell'), '消息', () => {
        this.openMessage();
      }, this.msgUnreadTotal)
    }
    .width('100%')
    .height(TITLE_ICON_HIT)
    .padding({ left: 8, right: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  tabContents() {
    TabContent() {
      HomePage({
        pathStack: this.pathStack,
        scroller: this.scrollers[0],
        topInset: this.topInset,
        breakpoint: this.breakpoint
      })
    }
    .tabBar(this.tabBarStyle(MAIN_TABS[0]))

    TabContent() {
      DynamicPage({
        pathStack: this.pathStack,
        scroller: this.scrollers[1],
        topInset: this.topInset,
        breakpoint: this.breakpoint
      })
    }
    .tabBar(this.tabBarStyle(MAIN_TABS[1]))

    TabContent() {
      // 入口型页签：内容恒为空，点击即压入二级发布页
      Column()
        .width('100%')
        .height('100%')
    }
    .tabBar(this.tabBarStyle(MAIN_TABS[2]))

    TabContent() {
      HotPage({
        pathStack: this.pathStack,
        scroller: this.scrollers[3],
        topInset: this.topInset,
        breakpoint: this.breakpoint
      })
    }
    .tabBar(this.tabBarStyle(MAIN_TABS[3]))

    TabContent() {
      LivePage({
        scroller: this.scrollers[4],
        topInset: this.topInset,
        breakpoint: this.breakpoint
      })
    }
    .tabBar(this.tabBarStyle(MAIN_TABS[4]))
  }

  @Builder
  pageMap(name: string, param: Object) {
    if (name === 'search') {
      SearchPage({
        pathStack: this.pathStack,
        topInset: this.topInset,
        statusBarH: this.statusBarH,
        initialKeyword: this.keywordOf(param)
      })
    } else if (name === 'message') {
      MessagePage({ pathStack: this.pathStack })
    } else if (name === 'msgfeed') {
      MsgFeedPage({ pathStack: this.pathStack, kind: this.msgKindOf(param) })
    } else if (name === 'mine') {
      MineRoutePage({ pathStack: this.pathStack, topInset: this.topInset, statusBarH: this.statusBarH })
    } else if (name === 'publish') {
      PublishPage({ pathStack: this.pathStack })
    } else if (name === 'login') {
      LoginPage({ pathStack: this.pathStack })
    } else if (name === 'weblogin') {
      WebLoginPage({ pathStack: this.pathStack, mode: param === 'reset' ? 'reset' : '' })
    } else if (name === 'changelog') {
      ChangeLogPage({ pathStack: this.pathStack })
    } else if (name === 'library') {
      LibraryPage({ pathStack: this.pathStack, kind: this.libraryKindOf(param), statusBarH: this.statusBarH })
    } else if (name === 'favFolder') {
      FavFolderPage({
        pathStack: this.pathStack,
        folderId: this.favFolderIdOf(param),
        folderTitle: this.favFolderTitleOf(param),
        folderCount: this.favFolderCountOf(param),
        statusBarH: this.statusBarH
      })
    } else if (name === 'favSearch') {
      FavSearchPage({
        pathStack: this.pathStack,
        folderId: this.favFolderIdOf(param),
        folderTitle: this.favFolderTitleOf(param),
        folderCount: this.favFolderCountOf(param),
        statusBarH: this.statusBarH
      })
    } else if (name === 'relation') {
      RelationPageView({
        pathStack: this.pathStack,
        mid: this.midOf(param),
        kind: this.relationKindOf(param),
        statusBarH: this.statusBarH
      })
    } else if (name === 'about') {
      AboutPage({ pathStack: this.pathStack })
    } else if (name === 'video') {
      VideoPage({ pathStack: this.pathStack, videoParam: this.videoParamOf(param) })
    } else if (name === 'dynamicDetail') {
      DynamicDetailPage({ pathStack: this.pathStack, card: this.dynamicDetailCardOf(param) })
    } else if (name === 'settings') {
      SettingsPage({ pathStack: this.pathStack })
    } else if (name === 'settings_appearance') {
      SettingsDetailPage({ pathStack: this.pathStack, section: SECTION_APPEARANCE })
    } else if (name === 'settings_player') {
      SettingsDetailPage({ pathStack: this.pathStack, section: SECTION_PLAYER })
    } else if (name === 'settings_sections') {
      SettingsDetailPage({ pathStack: this.pathStack, section: SECTION_SECTIONS })
    } else if (name === 'settings_accessibility') {
      SettingsDetailPage({ pathStack: this.pathStack, section: SECTION_ACCESSIBILITY })
    } else if (name === 'settings_audio') {
      SettingsAudioPage({ pathStack: this.pathStack })
    } else if (name === 'settings_storage') {
      SettingsStoragePage({ pathStack: this.pathStack })
    } else if (name === 'settings_comment_filter') {
      SettingsCommentFilterPage({ pathStack: this.pathStack })
    } else if (name === 'settings_blacklist') {
      BlacklistPage({ pathStack: this.pathStack })
    } else if (name === 'settings_sponsorblock') {
      SponsorBlockPage({ pathStack: this.pathStack })
    } else if (name === 'user') {
      UserRoutePage({
        pathStack: this.pathStack, mid: this.midOf(param), topInset: this.topInset, statusBarH: this.statusBarH
      })
    } else if (name === 'userSearch') {
      UserSearchPage({
        pathStack: this.pathStack,
        mid: this.midOf(param),
        userName: this.userSearchNameOf(param),
        statusBarH: this.statusBarH
      })
    } else if (name === 'spaceCollection') {
      SpaceCollectionPage({
        pathStack: this.pathStack,
        param: this.spaceCollectionParamOf(param),
        statusBarH: this.statusBarH
      })
    } else if (name === 'webLink') {
      WebLinkPage({
        pathStack: this.pathStack,
        param: this.webLinkParamOf(param),
        statusBarH: this.statusBarH
      })
    }
  }

  /** 路由参数 → 搜索预置关键词：字符串直传，其余忽略 */
  private keywordOf(param: Object): string {
    if (typeof param === 'string') {
      return param as string;
    }
    return '';
  }

  /** 路由参数 → mid：UserOpenParam 直传，或 number/string 兜底 */
  private midOf(param: Object): number {
    if (param instanceof UserOpenParam) {
      return param.mid;
    }
    if (param instanceof UserSearchParam) {
      return param.mid;
    }
    if (typeof param === 'number') {
      return param as number;
    }
    if (typeof param === 'string') {
      const value: number = Number(param);
      return Number.isFinite(value) ? value : 0;
    }
    return 0;
  }

  /** 路由参数 → UP 主昵称（二级搜索页提示文案用） */
  private userSearchNameOf(param: Object): string {
    if (param instanceof UserSearchParam) {
      return param.name;
    }
    return '';
  }

  build() {
    Stack() {
      HdsNavigation(this.pathStack) {
        if (this.breakpoint === 'lg') {
          // 平板 / 横屏：页签条立到侧边
          HdsTabs({ controller: this.tabsController }) {
            this.tabContents()
          }
          .vertical(true)
          .barFloatingStyle({
            systemMaterialEffect: {
              materialType: this.materialType,
              materialLevel: this.materialLevel
            }
          })
        } else {
          HdsTabs({ controller: this.tabsController }) {
            this.tabContents()
          }
          .barOverlap(true)
          .vertical(false)
          .barPosition(BarPosition.End)
          // 底部隐藏开启时，上滑把页签条高度收到 0；关闭时恒为常驻高度
          .barHeight(this.barHidden ? 0 : TAB_BAR_HEIGHT)
          .animation({ duration: 180, curve: Curve.Friction })
          .barFloatingStyle({
            barBottomMargin: TAB_BAR_BOTTOM_MARGIN,
            systemMaterialEffect: {
              materialType: this.materialType,
              materialLevel: this.materialLevel
            }
          })
          .onChange((index: number) => {
            this.handleTabChange(index);
          })
        }
      }
      .titleBar({
        content: {
          title: { mainTitle: '' },
          stackBuilder: () => {
            this.titleBarContent();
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
            materialType: this.materialType,
            materialLevel: this.materialLevel
          }
        },
        avoidLayoutSafeArea: true,
        enableComponentSafeArea: false
      })
      .bindToScrollable(this.scrollersBound)
      .id(NAV_ID)
      .hideBackButton(true)
      .titleMode(HdsNavigationTitleMode.MINI)
      .mode(NavigationMode.Stack)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .navDestination(this.pageMap)
      .backgroundColor($r('app.color.bg_page'))

      /**
       * 卡片长按浮起菜单：排在 HdsNavigation **之后**，于是盖住标题栏与底部页签条。
       * 全屏模糊 + 压暗由组件内部的根 Stack 负责，这里只决定「什么时候挂」。
       */
      if (this.menuSpec !== null) {
        this.menuLayer()
      }
    }
    .alignContent(Alignment.TopStart)
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  /** 浮起菜单这一层：数据来自发起页（HomePage），点任意项或空白都回到发起页收场 */
  @Builder
  menuLayer() {
    if (this.menuSpec !== null) {
      // 根 Stack 的布局盒是「状态栏下沿 → 底部避让区上沿」；expandSafeArea 只放大背景绘制区，
      // height('100%') 的子树（遮罩 / 模糊节点）仍按安全区排，上下两条因此一直是窗口底色。
      // 这里把这一层的布局盒显式撑成整窗，再上移 statusBarH 对齐窗口原点（topOffset 本就是窗口坐标）。
      Stack() {
        VideoActionMenu({
          title: this.menuSpec.title,
          subtitle: this.menuSpec.subtitle,
          cover: this.menuSpec.cover,
          topOffset: this.menuSpec.top,
          menuOn: this.menuOn,
          actions: this.menuSpec.actions,
          rows: this.menuSpec.rows,
          onDismiss: () => {
            CardMenuBus.dismiss();
          }
        })
      }
      .width('100%')
      .height(this.winH)
      .offset({ y: -this.statusBarH })
    }
  }

  /** 页签切换总入口：入口型页签压二级页并回退选中态，其余正常切页 */
  private handleTabChange(index: number): void {
    if (this.intercepting) {
      return;
    }
    if (index < 0 || index >= MAIN_TABS.length) {
      return;
    }
    const route: string = MAIN_TABS[index].route;
    if (route.length > 0) {
      const backIndex: number = this.lastRealTab;
      this.intercepting = true;
      this.pathStack.pushPathByName(route, '');
      this.currentTab = backIndex;
      try {
        this.tabsController.changeIndex(backIndex);
      } catch (err) {
        // 忽略：lg 布局下控制器不生效
      }
      setTimeout(() => {
        this.intercepting = false;
      }, 60);
      return;
    }
    this.lastRealTab = index;
    this.currentTab = index;
    ScrollSignal.reset();
    this.rebindScrollable();
  }
}
