import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { ChannelRegistry } from '../model/ChannelRegistry';

/**
 * 应用级设置（V2.0.3）：统一持久化到 preferences，并同步到 AppStorage。
 *
 * 为什么走 AppStorage：设置页与首页 / 我的页是不同页面实例，
 * 用 @StorageLink 订阅同一份 key 才能做到「设置里一改，其他页面立刻生效」。
 * 因此约定：**所有可即时生效的设置都以 AppStorage key 为准**，preferences 只负责跨启动留存。
 */
export class AppPrefs {
  private static readonly STORE: string = 'muli_app_prefs';

  /** 设置是否已从磁盘载入（未载入前页面按默认值渲染） */
  static readonly KEY_READY: string = 'muli_prefsReady';
  /** 底部隐藏：开启后上滑收起底部栏，关闭后底部栏常驻 */
  static readonly KEY_BOTTOM_HIDE: string = 'muli_bottomHide';
  /** 默认启动页（下标对应 START_TAB_LABELS） */
  static readonly KEY_START_TAB: string = 'muli_startTab';
  /** 推荐页卡片布局：0 = 1×N，1 = 2×N，2 = 自适应 */
  static readonly KEY_CARD_LAYOUT: string = 'muli_cardLayout';
  /** 顶部分区条是否显示 */
  static readonly KEY_LIST_VISIBLE: string = 'muli_listVisible';
  /** 顶部分区条是否跟随界面移动隐藏 */
  static readonly KEY_LIST_FOLLOW: string = 'muli_listFollow';
  /** 顶部分区选择集（逗号分隔 key 串） */
  static readonly KEY_PARTITIONS: string = 'muli_partitions';
  /** 我的页背景（http 链接或沙箱图片路径） */
  static readonly KEY_MINE_COVER: string = 'muli_mineCover';
  /** 视频卡 UP 主名过长时的处理：0 = 过长隐藏（省略号），1 = 循环滚动 */
  static readonly KEY_AUTHOR_NAME_MODE: string = 'muli_authorNameMode';
  /** 播放区顶部是否沉浸到系统状态栏（默认开启；关闭时顶部加一条增量色块） */
  static readonly KEY_TOP_IMMERSIVE: string = 'muli_playerTopImmersive';
  /** 关闭沉浸时顶部增量条颜色：0 = 黑色，1 = 白色 */
  static readonly KEY_TOP_INSET_COLOR: string = 'muli_playerTopInsetColor';
  /** 下拉刷新是否保存前置内容（默认开；关闭后下拉刷新会先清空当前列表） */
  static readonly KEY_REC_SAVE: string = 'muli_recSaveOnRefresh';
  /** 下拉刷新一次拉多少条：下标对应 REC_COUNT_VALUES */
  static readonly KEY_REC_COUNT: string = 'muli_recRefreshCount';
  /** 竖屏化视频是否在推荐流里混排展示（默认关；开启后卡片在播放量前标「竖屏」） */
  static readonly KEY_SHOW_VERTICAL: string = 'muli_showVertical';
  /** 播放页顶部分区 List 点击是否全量刷新（默认关，实验性） */
  static readonly KEY_LIST_TAP_REFRESH: string = 'muli_listTapRefresh';
  /** 全局显示 IP 属地（默认开；关闭后本人与其他用户主页都不再显示） */
  static readonly KEY_SHOW_IP: string = 'muli_showIpLocation';
  /** 动态页顶部快捷 UP 主入口行数：0 = 1 行，1 = 2 行 */
  static readonly KEY_DYN_QUICK_ROWS: string = 'muli_dynQuickRows';
  /** 推荐流是否过滤直播卡（默认关；开启后 goto=live 的卡片不混入首页推荐） */
  static readonly KEY_REC_HIDE_LIVE: string = 'muli_recHideLive';
  /** 空降助手总开关（默认关；开启后播放页显示空降跳段提示，配置专项进辅助功能页） */
  static readonly KEY_SB_ENABLED: string = 'muli_sbEnabled';
  /** 推荐流来源：0 = 手机端接口，1 = Web 端接口，2 = 桌面端接口（下标对应 REC_FEED_LABELS） */
  static readonly KEY_REC_FEED: string = 'muli_recFeed';

  /**
   * 快捷操作三项（V2.1.6），在「我的 - 设置 - 外观 · 通用设置」里。
   *
   * 都是「只在特定场景改变交互」的开关，默认值按最不容易误触的那一档：
   * 长按弹出菜单默认开、简介自动展开默认关（展开会挤走推荐）、简介可复制默认开。
   */
  /** 推荐页长按卡片是否弹出快捷菜单（默认开；关闭后长按不响应，只能点右下角「更多」） */
  static readonly KEY_QUICK_MENU: string = 'muli_quickMenu';
  /** 进横屏播放区时简介是否自动展开（默认关） */
  static readonly KEY_BRIEF_AUTO_EXPAND: string = 'muli_briefAutoExpand';
  /** 简介内容是否可自由选择复制（默认开） */
  static readonly KEY_BRIEF_COPY: string = 'muli_briefCopy';

  /**
   * 画中画四项（V2.1.3）。
   *
   * 「我的 - 设置 - 播放器」与播放区「设置 - 画中画」读写同一批 key，
   * 因此两处永远同步：一处改动，另一处的开关即时跟着变。
   */
  /** 后台画中画总开关：关闭后既不手动进小窗，也不自动进小窗 */
  static readonly KEY_PIP_ENABLED: string = 'muli_pipEnabled';
  /** 回到桌面 / 切换应用时自动进小窗（关闭时只能手动点小窗按钮） */
  static readonly KEY_PIP_AUTO_ENTER: string = 'muli_pipAutoEnter';
  /** 进出画中画都不自动暂停（关闭则进小窗、退小窗时都把视频停住） */
  static readonly KEY_PIP_KEEP_PLAYING: string = 'muli_pipKeepPlaying';
  /** 画中画里显示弹幕（关闭则小窗只有画面） */
  static readonly KEY_PIP_DANMAKU: string = 'muli_pipDanmaku';
  /** 视频自动播放（V2.2.3）：关闭时进入视频后停在首帧，等用户手动点播放 */
  static readonly KEY_AUTO_PLAY: string = 'muli_autoPlay';
  /** 移动网络下允许自动播放（V2.2.3 二次补充）：默认关闭，开启后移动网络也会自动播放 */
  static readonly KEY_MOBILE_AUTO_PLAY: string = 'muli_mobileAutoPlay';
  /** 外观展示：条目入场特效（0 = 关闭，1 = 淡入上浮，2 = 缩放淡入） */
  static readonly KEY_ENTRY_ANIM: string = 'muli_entryAnim';
  /** 外观展示：字体大小（下标对应 FONT_SCALE_VALUES，默认标准） */
  static readonly KEY_FONT_SCALE: string = 'muli_fontScale';
  /** 外观展示：显示年度大会员徽标（仅登录时显示，纯本地装饰，默认关） */
  static readonly KEY_SHOW_ANNUAL_VIP: string = 'muli_showAnnualVip';
  /** 快捷操作：智感握持（默认关；设备不支持时不显示） */
  static readonly KEY_HOLDING_HAND: string = 'muli_holdingHand';
  /** 缓存与存储：仅 Wi-Fi 下载（默认开，V2.2.5 占位） */
  static readonly KEY_CACHE_ONLY_WIFI: string = 'muli_cacheOnlyWifi';
  /** 缓存与存储：默认缓存清晰度（下标对应 PlayerPrefs.QUALITY_LABELS，V2.2.5 占位） */
  static readonly KEY_CACHE_QN: string = 'muli_cacheQn';
  /** 字幕配置（V2.2.6）：字幕总开关，默认关；具体模型配置项下版本增加 */
  static readonly KEY_SUBTITLE_ENABLED: string = 'muli_subtitleEnabled';

  /** 默认启动页候选：与底部栏版块一一对应，番剧暂未建版块 */
  static readonly START_TAB_LABELS: Array<string> = ['首页', '动态', '番剧', '热门', '直播'];
  /** 候选 → 底部栏页签下标，-1 表示该版块尚未建立 */
  private static readonly START_TAB_TO_MAIN: Array<number> = [0, 1, -1, 3, 4];

  static readonly CARD_LAYOUT_LABELS: Array<string> = ['1×N 单列', '2×N 双列', '自适应'];
  /** 下拉刷新数目候选（与 KEY_REC_COUNT 下标一一对应） */
  static readonly REC_COUNT_VALUES: Array<number> = [10, 20];
  static readonly REC_COUNT_LABELS: Array<string> = ['10 条', '20 条'];

  /** UP 主名过长策略：下标即存储值 */
  static readonly AUTHOR_NAME_LABELS: Array<string> = ['过长隐藏', '循环滚动'];
  /** 关闭顶部沉浸时增量条颜色 */
  static readonly TOP_INSET_LABELS: Array<string> = ['黑色', '白色'];
  /** 动态页快捷 UP 主入口行数候选（下标即存储值） */
  static readonly DYN_QUICK_ROW_LABELS: Array<string> = ['1 行', '2 行'];
  /**
   * 动态页快捷入口单次拉取多少个 UP 主（V2.1.3）。
   *
   * 旧版用「每行 4 个 × 行数」当硬上限，横向最多只能看到 4 / 8 个头像；
   * 现在横向 Scroll 不限制列数，可一直往右滑，这里只约束单次请求量，
   * 避免一次拉取过多头像（行数只决定每列叠几个头像，不再决定列数）。
   */
  static readonly DYN_QUICK_FETCH_LIMIT: number = 40;

  /** 推荐流来源候选（下标即存储值） */
  static readonly REC_FEED_LABELS: Array<string> = ['手机端', 'Web端', '桌面端'];
  /** 条目入场特效候选（下标即存储值） */
  static readonly ENTRY_ANIM_LABELS: Array<string> = ['关闭', '淡入上浮', '缩放淡入'];
  /** 字体大小候选（下标即存储值，默认标准 1.0） */
  static readonly FONT_SCALE_VALUES: Array<number> = [0.9, 1.0, 1.1, 1.25];
  static readonly FONT_SCALE_LABELS: Array<string> = ['小', '标准', '大', '特大'];

  /** 启动时把磁盘设置灌进 AppStorage（默认值先写，磁盘值覆盖） */
  static async load(context: common.UIAbilityContext): Promise<void> {
    AppPrefs.publishDefaults();
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, AppPrefs.STORE);
      AppStorage.setOrCreate(AppPrefs.KEY_BOTTOM_HIDE, store.getSync('bottom_hide', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_START_TAB, store.getSync('start_tab', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_CARD_LAYOUT, store.getSync('card_layout', 1) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_LIST_VISIBLE, store.getSync('list_visible', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_LIST_FOLLOW, store.getSync('list_follow', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_PARTITIONS,
        store.getSync('partitions', ChannelRegistry.defaultKeys()) as string);
      AppStorage.setOrCreate(AppPrefs.KEY_MINE_COVER, store.getSync('mine_cover', '') as string);
      AppStorage.setOrCreate(AppPrefs.KEY_AUTHOR_NAME_MODE, store.getSync('author_name_mode', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_TOP_IMMERSIVE, store.getSync('player_top_immersive', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_TOP_INSET_COLOR, store.getSync('player_top_inset_color', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_REC_SAVE, store.getSync('rec_save_on_refresh', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_REC_COUNT, store.getSync('rec_refresh_count', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_SHOW_VERTICAL, store.getSync('show_vertical', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_LIST_TAP_REFRESH, store.getSync('list_tap_refresh', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_SHOW_IP, store.getSync('show_ip_location', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_DYN_QUICK_ROWS, store.getSync('dyn_quick_rows', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_REC_HIDE_LIVE, store.getSync('rec_hide_live', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_QUICK_MENU, store.getSync('quick_menu', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_BRIEF_AUTO_EXPAND,
        store.getSync('brief_auto_expand', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_BRIEF_COPY, store.getSync('brief_copy', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_PIP_ENABLED, store.getSync('pip_enabled', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_PIP_AUTO_ENTER, store.getSync('pip_auto_enter', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_PIP_KEEP_PLAYING, store.getSync('pip_keep_playing', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_PIP_DANMAKU, store.getSync('pip_danmaku', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_SB_ENABLED, store.getSync('sb_enabled', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_REC_FEED, store.getSync('rec_feed', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_AUTO_PLAY, store.getSync('auto_play', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_MOBILE_AUTO_PLAY, store.getSync('mobile_auto_play', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_ENTRY_ANIM, store.getSync('entry_anim', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_FONT_SCALE, store.getSync('font_scale', 1) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_SHOW_ANNUAL_VIP, store.getSync('show_annual_vip', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_HOLDING_HAND, store.getSync('holding_hand', false) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_CACHE_ONLY_WIFI, store.getSync('cache_only_wifi', true) as boolean);
      AppStorage.setOrCreate(AppPrefs.KEY_CACHE_QN, store.getSync('cache_qn', 0) as number);
      AppStorage.setOrCreate(AppPrefs.KEY_SUBTITLE_ENABLED, store.getSync('subtitle_enabled', false) as boolean);
    } catch (err) {
      console.warn(`MuLiAppPrefs load failed: ${String(err)}`);
    }
    AppStorage.setOrCreate(AppPrefs.KEY_READY, true);
  }

  /** 默认值：保证首帧就有合法值，页面不必判空 */
  static publishDefaults(): void {
    AppStorage.setOrCreate(AppPrefs.KEY_BOTTOM_HIDE, true);
    AppStorage.setOrCreate(AppPrefs.KEY_START_TAB, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_CARD_LAYOUT, 1);
    AppStorage.setOrCreate(AppPrefs.KEY_LIST_VISIBLE, true);
    AppStorage.setOrCreate(AppPrefs.KEY_LIST_FOLLOW, true);
    AppStorage.setOrCreate(AppPrefs.KEY_PARTITIONS, ChannelRegistry.defaultKeys());
    AppStorage.setOrCreate(AppPrefs.KEY_MINE_COVER, '');
    AppStorage.setOrCreate(AppPrefs.KEY_AUTHOR_NAME_MODE, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_TOP_IMMERSIVE, true);
    AppStorage.setOrCreate(AppPrefs.KEY_TOP_INSET_COLOR, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_REC_SAVE, true);
    AppStorage.setOrCreate(AppPrefs.KEY_REC_COUNT, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_SHOW_VERTICAL, false);
    AppStorage.setOrCreate(AppPrefs.KEY_LIST_TAP_REFRESH, false);
    AppStorage.setOrCreate(AppPrefs.KEY_SHOW_IP, true);
    AppStorage.setOrCreate(AppPrefs.KEY_DYN_QUICK_ROWS, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_REC_HIDE_LIVE, false);
    AppStorage.setOrCreate(AppPrefs.KEY_QUICK_MENU, true);
    AppStorage.setOrCreate(AppPrefs.KEY_BRIEF_AUTO_EXPAND, false);
    AppStorage.setOrCreate(AppPrefs.KEY_BRIEF_COPY, true);
    AppStorage.setOrCreate(AppPrefs.KEY_PIP_ENABLED, true);
    AppStorage.setOrCreate(AppPrefs.KEY_PIP_AUTO_ENTER, false);
    AppStorage.setOrCreate(AppPrefs.KEY_PIP_KEEP_PLAYING, true);
    AppStorage.setOrCreate(AppPrefs.KEY_PIP_DANMAKU, false);
    AppStorage.setOrCreate(AppPrefs.KEY_SB_ENABLED, false);
    AppStorage.setOrCreate(AppPrefs.KEY_REC_FEED, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_AUTO_PLAY, false);
    AppStorage.setOrCreate(AppPrefs.KEY_MOBILE_AUTO_PLAY, false);
    AppStorage.setOrCreate(AppPrefs.KEY_ENTRY_ANIM, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_FONT_SCALE, 1);
    AppStorage.setOrCreate(AppPrefs.KEY_SHOW_ANNUAL_VIP, false);
    AppStorage.setOrCreate(AppPrefs.KEY_HOLDING_HAND, false);
    AppStorage.setOrCreate(AppPrefs.KEY_CACHE_ONLY_WIFI, true);
    AppStorage.setOrCreate(AppPrefs.KEY_CACHE_QN, 0);
    AppStorage.setOrCreate(AppPrefs.KEY_SUBTITLE_ENABLED, false);
  }

  /** 字体大小下标 → 系统字体缩放比例（越界回退标准） */
  static fontScaleValue(index: number): number {
    if (index < 0 || index >= AppPrefs.FONT_SCALE_VALUES.length) {
      return 1;
    }
    return AppPrefs.FONT_SCALE_VALUES[index];
  }

  static async save(context: common.UIAbilityContext, key: string, value: number | boolean | string): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, AppPrefs.STORE);
      store.putSync(AppPrefs.diskKey(key), value);
      await store.flush();
    } catch (err) {
      console.warn(`MuLiAppPrefs save ${key} failed: ${String(err)}`);
    }
  }

  /** AppStorage key → 磁盘字段名 */
  private static diskKey(key: string): string {
    switch (key) {
      case AppPrefs.KEY_BOTTOM_HIDE:
        return 'bottom_hide';
      case AppPrefs.KEY_START_TAB:
        return 'start_tab';
      case AppPrefs.KEY_CARD_LAYOUT:
        return 'card_layout';
      case AppPrefs.KEY_LIST_VISIBLE:
        return 'list_visible';
      case AppPrefs.KEY_LIST_FOLLOW:
        return 'list_follow';
      case AppPrefs.KEY_PARTITIONS:
        return 'partitions';
      case AppPrefs.KEY_MINE_COVER:
        return 'mine_cover';
      case AppPrefs.KEY_AUTHOR_NAME_MODE:
        return 'author_name_mode';
      case AppPrefs.KEY_TOP_IMMERSIVE:
        return 'player_top_immersive';
      case AppPrefs.KEY_TOP_INSET_COLOR:
        return 'player_top_inset_color';
      case AppPrefs.KEY_REC_SAVE:
        return 'rec_save_on_refresh';
      case AppPrefs.KEY_REC_COUNT:
        return 'rec_refresh_count';
      case AppPrefs.KEY_SHOW_VERTICAL:
        return 'show_vertical';
      case AppPrefs.KEY_LIST_TAP_REFRESH:
        return 'list_tap_refresh';
      case AppPrefs.KEY_SHOW_IP:
        return 'show_ip_location';
      case AppPrefs.KEY_DYN_QUICK_ROWS:
        return 'dyn_quick_rows';
      case AppPrefs.KEY_REC_HIDE_LIVE:
        return 'rec_hide_live';
      case AppPrefs.KEY_QUICK_MENU:
        return 'quick_menu';
      case AppPrefs.KEY_BRIEF_AUTO_EXPAND:
        return 'brief_auto_expand';
      case AppPrefs.KEY_BRIEF_COPY:
        return 'brief_copy';
      case AppPrefs.KEY_PIP_ENABLED:
        return 'pip_enabled';
      case AppPrefs.KEY_PIP_AUTO_ENTER:
        return 'pip_auto_enter';
      case AppPrefs.KEY_PIP_KEEP_PLAYING:
        return 'pip_keep_playing';
      case AppPrefs.KEY_PIP_DANMAKU:
        return 'pip_danmaku';
      case AppPrefs.KEY_SB_ENABLED:
        return 'sb_enabled';
      case AppPrefs.KEY_REC_FEED:
        return 'rec_feed';
      case AppPrefs.KEY_AUTO_PLAY:
        return 'auto_play';
      case AppPrefs.KEY_MOBILE_AUTO_PLAY:
        return 'mobile_auto_play';
      case AppPrefs.KEY_ENTRY_ANIM:
        return 'entry_anim';
      case AppPrefs.KEY_FONT_SCALE:
        return 'font_scale';
      case AppPrefs.KEY_SHOW_ANNUAL_VIP:
        return 'show_annual_vip';
      case AppPrefs.KEY_HOLDING_HAND:
        return 'holding_hand';
      case AppPrefs.KEY_CACHE_ONLY_WIFI:
        return 'cache_only_wifi';
      case AppPrefs.KEY_CACHE_QN:
        return 'cache_qn';
      case AppPrefs.KEY_SUBTITLE_ENABLED:
        return 'subtitle_enabled';
      default:
        return key;
    }
  }

  /** 默认启动页 → 底部栏页签下标；番剧未建版块时回退首页 */
  static mainTabOfStart(startIndex: number): number {
    if (startIndex < 0 || startIndex >= AppPrefs.START_TAB_TO_MAIN.length) {
      return 0;
    }
    const mainIndex: number = AppPrefs.START_TAB_TO_MAIN[startIndex];
    return mainIndex < 0 ? 0 : mainIndex;
  }

  /** 该启动项是否已建立对应版块（番剧当前未建） */
  static startTabAvailable(startIndex: number): boolean {
    if (startIndex < 0 || startIndex >= AppPrefs.START_TAB_TO_MAIN.length) {
      return false;
    }
    return AppPrefs.START_TAB_TO_MAIN[startIndex] >= 0;
  }

  static startTabLabel(startIndex: number): string {
    if (startIndex < 0 || startIndex >= AppPrefs.START_TAB_LABELS.length) {
      return AppPrefs.START_TAB_LABELS[0];
    }
    return AppPrefs.START_TAB_LABELS[startIndex];
  }

  static cardLayoutLabel(layout: number): string {
    if (layout < 0 || layout >= AppPrefs.CARD_LAYOUT_LABELS.length) {
      return AppPrefs.CARD_LAYOUT_LABELS[1];
    }
    return AppPrefs.CARD_LAYOUT_LABELS[layout];
  }

  static authorNameLabel(mode: number): string {
    if (mode < 0 || mode >= AppPrefs.AUTHOR_NAME_LABELS.length) {
      return AppPrefs.AUTHOR_NAME_LABELS[0];
    }
    return AppPrefs.AUTHOR_NAME_LABELS[mode];
  }

  static topInsetLabel(index: number): string {
    if (index < 0 || index >= AppPrefs.TOP_INSET_LABELS.length) {
      return AppPrefs.TOP_INSET_LABELS[0];
    }
    return AppPrefs.TOP_INSET_LABELS[index];
  }

  /** 下拉刷新数目：下标 → 条数（越界按 10 条） */
  static recCount(index: number): number {
    if (index < 0 || index >= AppPrefs.REC_COUNT_VALUES.length) {
      return AppPrefs.REC_COUNT_VALUES[0];
    }
    return AppPrefs.REC_COUNT_VALUES[index];
  }

  static recCountLabel(index: number): string {
    if (index < 0 || index >= AppPrefs.REC_COUNT_LABELS.length) {
      return AppPrefs.REC_COUNT_LABELS[0];
    }
    return AppPrefs.REC_COUNT_LABELS[index];
  }

  /** 动态页快捷入口行数：0 = 1 行，1 = 2 行 */
  static dynQuickRowLabel(index: number): string {
    if (index < 0 || index >= AppPrefs.DYN_QUICK_ROW_LABELS.length) {
      return AppPrefs.DYN_QUICK_ROW_LABELS[0];
    }
    return AppPrefs.DYN_QUICK_ROW_LABELS[index];
  }

  /** 推荐流来源标签：0 = 手机端，1 = Web端（越界按手机端） */
  static recFeedLabel(index: number): string {
    if (index < 0 || index >= AppPrefs.REC_FEED_LABELS.length) {
      return AppPrefs.REC_FEED_LABELS[0];
    }
    return AppPrefs.REC_FEED_LABELS[index];
  }

  /**
   * 动态页快捷入口单次拉取上限。
   *
   * V2.1.3 起横向列数不再受限（可一直右滑），容量概念只剩「一次拉多少」，
   * 因此不再与行数相乘；原 dynQuickCapacity(index) 已移除，改由本函数提供上限。
   */
  static dynQuickFetchLimit(): number {
    return AppPrefs.DYN_QUICK_FETCH_LIMIT;
  }
}
