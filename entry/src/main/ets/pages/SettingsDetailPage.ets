import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { Channel, ChannelRegistry } from '../model/ChannelRegistry';
import { AppPrefs } from '../services/AppPrefs';
import { HoldingHandService } from '../services/HoldingHandService';
import { PlayerPrefs } from '../services/PlayerPrefs';

const ROW_HEIGHT: number = 52;
/** 分区网格每行块数（n*4 块状显示） */
const PARTITION_COLUMNS: number = 4;
const PARTITION_CELL_HEIGHT: number = 44;
const PARTITION_GAP: number = 8;

/** 二级页分区标识：与路由名一一对应（settings_appearance / settings_player / settings_sections / settings_accessibility） */
export const SECTION_APPEARANCE: string = 'appearance';
export const SECTION_PLAYER: string = 'player';
/** 版块设置（V2.2.1）：推荐版块 + 动态版块 + 播放页 List 分区合并到一页 */
export const SECTION_SECTIONS: string = 'sections';
/** 辅助功能分区（V2.2.1）：空降助手、视频推荐流来源 */
export const SECTION_ACCESSIBILITY: string = 'accessibility';

/** 空降助手可选类别（V2.2.1）：key 对齐 SponsorCategory，label 为中文展示名 */
export class SponsorCategoryOption {
  key: string = '';
  label: string = '';
  desc: string = '';

  constructor(key: string, label: string, desc: string) {
    this.key = key;
    this.label = label;
    this.desc = desc;
  }
}

const SPONSOR_CATEGORIES: Array<SponsorCategoryOption> = [
  new SponsorCategoryOption('sponsor', '赞助广告', 'UP 主恰饭推广片段'),
  new SponsorCategoryOption('selfpromo', '自我推广', 'UP 主推销自己的周边 / 频道 / 会员'),
  new SponsorCategoryOption('exclusive_access', '三方推广', '付费会员制 / 仅粉丝可见内容'),
  new SponsorCategoryOption('interaction', '互动求三连', '求点赞投币关注等互动片段'),
  new SponsorCategoryOption('poi_highlight', '精彩看点', '视频最值得看的片段（跳到该处）'),
  new SponsorCategoryOption('intro', '开场', '与正片无关的开场动画 / 片头'),
  new SponsorCategoryOption('outro', '结尾', '片尾致谢 / 制作名单'),
  new SponsorCategoryOption('preview', '回顾 / 预告', '前情回顾或下集预告片段'),
  new SponsorCategoryOption('filler', '填充', '不影响理解的闲聊 / 无关片段'),
  new SponsorCategoryOption('music_offtopic', '音乐无关', '非正曲的音乐片段'),
];

/**
 * 设置二级细则页（V2.0.5）。
 *
 * 一级页（SettingsPage）只放三条总览卡片，细则统一进到这里，避免一级页越堆越长。
 * 同一个组件按 section 渲染三套内容，路由上仍是「一个二级页 = 一个 NavPathStack name」，
 * 与全站其它二级页同一套架构（HdsNavDestination + 沉浸标题栏 + 条式分组）。
 *
 * 分组：
 * - appearance：底部隐藏 / 默认启动页 / UP 主过长名称 / 播放区顶部沉浸 / 增量颜色
 * - player：播放质量 · 播放行为 · 过滤词 · 推荐版块 · 动态版块（即时生效）
 * - playpage：显示 List、跟随界面移动隐藏、显示分区（4 列块状勾选）
 *
 * 所有改动即时写入 AppStorage（其他页面 @StorageLink 订阅）并落盘 preferences。
 */
@Component
export struct SettingsDetailPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  /** 分区：appearance / player / playpage */
  @Prop section: string = SECTION_APPEARANCE;
  @StorageLink('muli_bottomHide') bottomHide: boolean = true;
  @StorageLink('muli_startTab') startTab: number = 0;
  @StorageLink('muli_cardLayout') cardLayout: number = 1;
  @StorageLink('muli_listVisible') listVisible: boolean = true;
  @StorageLink('muli_listFollow') listFollow: boolean = true;
  @StorageLink('muli_partitions') partitions: string = '';
  @StorageLink(AppPrefs.KEY_AUTHOR_NAME_MODE) authorNameMode: number = 0;
  @StorageLink(AppPrefs.KEY_TOP_IMMERSIVE) topImmersive: boolean = true;
  @StorageLink(AppPrefs.KEY_TOP_INSET_COLOR) topInsetColor: number = 0;
  @StorageLink(AppPrefs.KEY_REC_SAVE) recSave: boolean = true;
  @StorageLink(AppPrefs.KEY_REC_COUNT) recCountIndex: number = 0;
  @StorageLink(AppPrefs.KEY_SHOW_VERTICAL) showVertical: boolean = false;
  @StorageLink(AppPrefs.KEY_LIST_TAP_REFRESH) listTapRefresh: boolean = false;
  /** 全局显示 IP 属地（V2.1.2，默认开） */
  @StorageLink(AppPrefs.KEY_SHOW_IP) showIpLocation: boolean = true;
  /** 动态页快捷入口行数（V2.1.2）：0 = 1 行，1 = 2 行 */
  @StorageLink(AppPrefs.KEY_DYN_QUICK_ROWS) dynQuickRows: number = 0;
  /** 推荐流过滤直播卡（V2.1.4，默认关） */
  @StorageLink(AppPrefs.KEY_REC_HIDE_LIVE) recHideLive: boolean = false;
  /** 画中画四开关（V2.1.3 补充）：与播放区「设置 - 画中画」共享同一批 key，任一处改另一处即时同步 */
  @StorageLink(AppPrefs.KEY_PIP_ENABLED) pipEnabled: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_AUTO_ENTER) pipAutoEnter: boolean = false;
  @StorageLink(AppPrefs.KEY_PIP_KEEP_PLAYING) pipKeepPlaying: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_DANMAKU) pipDanmaku: boolean = false;
  /** 空降助手总开关（V2.2.1，默认关） */
  @StorageLink(AppPrefs.KEY_SB_ENABLED) sbEnabled: boolean = false;
  /** 视频自动播放（V2.2.3）：与播放页设置面板、竖屏模式设置面板共用同一开关 */
  @StorageLink(AppPrefs.KEY_AUTO_PLAY) autoPlay: boolean = false;
  /** 空降助手配置展开态（V2.2.1）：点「去配置」展开分类开关卡（V2.2.4 起改为跳转独立页） */
  @State sbConfigOpen: boolean = false;
  /** 画质与解码偏好（V2.2.4 补充 P2-2），与 PlayerPrefs 同步 */
  @State wifiQuality: number = 0;
  @State cellQuality: number = 0;
  @State liveQuality: number = 0;
  @State noLogin1080: boolean = true;
  @State autoDownQuality: boolean = true;
  @State smoothMode: boolean = false;
  /** 空降助手启用分类（V2.2.1）：逗号分隔串，镜像 PlayerPrefs.sbCategories */
  @State sbCategories: string = 'sponsor,selfpromo,interaction';
  /** 视频推荐流来源（V2.2.1）：0 = 手机端，1 = Web端 */
  @StorageLink(AppPrefs.KEY_REC_FEED) recFeed: number = 0;
  /** 字幕总开关（V2.2.6）：默认关；具体配置项下版本增加 */
  @StorageLink(AppPrefs.KEY_SUBTITLE_ENABLED) subtitleEnabled: boolean = false;
  /** 移动网络下允许自动播放（V2.2.3 二次补充）：默认关闭 */
  @StorageLink(AppPrefs.KEY_MOBILE_AUTO_PLAY) mobileAutoPlay: boolean = false;
  /** 快捷操作三项（V2.1.6）：长按菜单 / 简介自动展开 / 简介可复制 */
  @StorageLink(AppPrefs.KEY_QUICK_MENU) quickMenu: boolean = true;
  @StorageLink(AppPrefs.KEY_BRIEF_AUTO_EXPAND) briefAutoExpand: boolean = false;
  @StorageLink(AppPrefs.KEY_BRIEF_COPY) briefCopy: boolean = true;
  /** 外观展示（V2.2.4 补充）：条目入场特效 / 字体大小 / 年度大会员徽标 */
  @StorageLink(AppPrefs.KEY_ENTRY_ANIM) entryAnim: number = 0;
  @StorageLink(AppPrefs.KEY_FONT_SCALE) fontScaleIndex: number = 1;
  @StorageLink(AppPrefs.KEY_SHOW_ANNUAL_VIP) showAnnualVip: boolean = false;
  /** 智感握持（V2.2.4 补充）：默认关；设备不支持时不显示该项 */
  @StorageLink(AppPrefs.KEY_HOLDING_HAND) holdingHand: boolean = false;
  @State holdingHandSupported: boolean = false;
  /** 播放器偏好（与播放页共用同一个 preferences store，两边改一处即同步） */
  @State quality: number = 0;
  /** 全屏模式锁定图标位置（V2.2.3 补充）：0 左侧 / 1 右侧 */
  @State lockPos: number = 0;
  @State filterRecommend: string = '';
  @State filterDanmaku: string = '';
  /** 过滤词编辑浮层：recommend / danmaku */
  @State filterDialogVisible: boolean = false;
  @State filterKey: string = '';
  @State filterDraft: string = '';
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  private scroller: Scroller = new Scroller();
  /** 播放器偏好实例：与播放页共用同一个 preferences store */
  private prefs: PlayerPrefs = new PlayerPrefs();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.holdingHandSupported = HoldingHandService.isSupported();
    PlayerPrefs.load(this.context()).then((prefs: PlayerPrefs) => {
      this.prefs = prefs;
      this.quality = prefs.quality;
      this.lockPos = prefs.lockPos;
      this.filterRecommend = prefs.filterRecommend;
      this.filterDanmaku = prefs.filterDanmaku;
      this.sbCategories = prefs.sbCategories;
      this.wifiQuality = prefs.wifiQuality;
      this.cellQuality = prefs.cellQuality;
      this.liveQuality = prefs.liveQuality;
      this.noLogin1080 = prefs.noLogin1080;
      this.autoDownQuality = prefs.autoDownQuality;
      this.smoothMode = prefs.smoothMode;
    }).catch(() => {
      // 读取失败按默认档位渲染
    });
  }

  /** 写播放器偏好：与播放页设置面板同一套字段与磁盘 key */
  private async savePlayer(key: string, value: number | string | boolean): Promise<void> {
    await this.prefs.save(this.context(), key, value);
    AppStorage.setOrCreate('muli_playerPrefsTick', (AppStorage.get<number>('muli_playerPrefsTick') ?? 0) + 1);
  }

  /** 空降分类是否已启用（V2.2.1） */
  private sbCategoryOn(key: string): boolean {
    return PlayerPrefs.sbCategoryList(this.sbCategories).indexOf(key) >= 0;
  }

  /** 切换空降分类：写回 PlayerPrefs 并广播 tick，播放页据此重拉片段 */
  private toggleSbCategory(key: string): void {
    const list: Array<string> = PlayerPrefs.sbCategoryList(this.sbCategories);
    const idx: number = list.indexOf(key);
    if (idx >= 0) {
      list.splice(idx, 1);
    } else {
      list.push(key);
    }
    this.sbCategories = list.join(',');
    this.savePlayer('sbCategories', this.sbCategories);
    AppStorage.setOrCreate('muli_sbTick', (AppStorage.get<number>('muli_sbTick') ?? 0) + 1);
  }

  /** 空降分类开关行（V2.2.1）：名称 + 小字说明 + 右侧开关 */
  @Builder
  sbCategoryRow(cat: SponsorCategoryOption) {
    Row() {
      Column() {
        Text(cat.label)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Text(cat.desc)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.sbCategoryOn(cat.key) })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((on: boolean) => {
          const already: boolean = this.sbCategoryOn(cat.key);
          if (on !== already) {
            this.toggleSbCategory(cat.key);
          }
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14 })
    .height(ROW_HEIGHT)
    .alignItems(VerticalAlign.Center)
  }

  /** 打开过滤词编辑浮层 */
  private openFilterEditor(key: string): void {
    this.filterKey = key;
    this.filterDraft = key === 'recommend' ? this.filterRecommend : this.filterDanmaku;
    this.filterDialogVisible = true;
  }

  /** 保存过滤词（中文逗号分隔，原样存，解析交给 PlayerPrefs.keywords） */
  private applyFilterEditor(): void {
    const text: string = this.filterDraft.trim();
    if (this.filterKey === 'recommend') {
      this.filterRecommend = text;
      this.prefs.filterRecommend = text;
      this.savePlayer('filterRecommend', text);
    } else {
      this.filterDanmaku = text;
      this.prefs.filterDanmaku = text;
      this.savePlayer('filterDanmaku', text);
    }
    this.filterDialogVisible = false;
    const count: number = PlayerPrefs.keywords(text).length;
    this.toast(count > 0 ? `已保存 ${count} 个过滤词` : '过滤词已清空');
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
    } catch (err) {
      // 提示失败不影响设置本身
    }
  }

  private toggle(key: string, value: boolean): void {
    // 先写 AppStorage（@StorageLink 订阅者即时刷新），再落盘
    AppStorage.setOrCreate(key, value);
    AppPrefs.save(this.context(), key, value);
    if (key === AppPrefs.KEY_HOLDING_HAND) {
      HoldingHandService.sync();
    }
  }

  private pickNumber(key: string, value: number): void {
    AppStorage.setOrCreate(key, value);
    AppPrefs.save(this.context(), key, value);
  }

  /** 分区勾选：至少保留一个，结果按注册表顺序归一后存储 */
  private togglePartition(key: string): void {
    const picked: Array<string> = ChannelRegistry.splitKeys(this.partitions);
    const index: number = picked.indexOf(key);
    if (index >= 0) {
      if (picked.length <= 1) {
        this.toast('至少保留一个分区');
        return;
      }
      picked.splice(index, 1);
    } else {
      picked.push(key);
    }
    const ordered: Array<string> = [];
    for (let i = 0; i < ChannelRegistry.HOME_CHANNELS.length; i++) {
      const channel: Channel = ChannelRegistry.HOME_CHANNELS[i];
      if (picked.indexOf(channel.key) >= 0) {
        ordered.push(channel.key);
      }
    }
    this.partitions = ordered.join(',');
    AppPrefs.save(this.context(), AppPrefs.KEY_PARTITIONS, this.partitions);
  }

  private partitionRows(): number {
    return Math.ceil(ChannelRegistry.count() / PARTITION_COLUMNS);
  }

  /** 二级页标题：按分区取 */
  private pageTitle(): string {
    if (this.section === SECTION_PLAYER) {
      return '播放设置';
    }
    if (this.section === SECTION_SECTIONS) {
      return '版块设置';
    }
    if (this.section === SECTION_ACCESSIBILITY) {
      return '辅助功能';
    }
    return '通用设置';
  }

  // ---------- 通用行 ----------

  @Builder
  sectionLabel(text: string) {
    Text(text)
      .width('100%')
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_tertiary'))
      .padding({ left: PAGE_PADDING + 4, top: 18, bottom: 6 })
  }

  @Builder
  rowDivider(isLast: boolean) {
    if (!isLast) {
      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)
        .margin({ left: 14 })
    }
  }

  @Builder
  toggleRow(title: string, hint: string, key: string, checked: boolean, isLast: boolean) {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Toggle({ type: ToggleType.Switch, isOn: checked })
          .selectedColor($r('app.color.brand_primary'))
          .onChange((value: boolean) => {
            this.toggle(key, value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /**
   * 下拉选项：交给系统 Menu 渲染（鸿蒙原生菜单样式），不再就地展开。
   * MenuItem 的 selected 会给选中项打系统勾选标记。
   */
  @Builder
  optionMenu(key: string, options: Array<string>, currentLabel: string) {
    Menu() {
      ForEach(options, (label: string, index: number) => {
        MenuItem({ content: label })
          .selected(label === currentLabel)
          .onClick(() => {
            this.onPick(key, index);
          })
      }, (label: string, index: number) => `${key}_${index}`)
    }
  }

  @Builder
  menuRow(title: string, hint: string, key: string, currentLabel: string,
    options: Array<string>, isLast: boolean) {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(currentLabel)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu(key, options, currentLabel), {
        placement: Placement.BottomRight
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  @Builder
  navRow(title: string, hint: string, isLast: boolean) {
    Column() {
      Row({ space: 6 }) {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.toast(`${title}：详细设置在播放页「设置」中调整`);
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /**
   * 播放质量行。
   *
   * 必须写成专用 Builder、在内部直接读 @State quality：
   * @Builder 的「值传参」不具备响应式，把档位文字当参数传进来，改完档位那一行不会刷新。
   */
  @Builder
  qualityRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('播放质量')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('档位与播放页设置同步；未登录时服务端可能回落到 720P')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(PlayerPrefs.QUALITY_LABELS[this.qualityIndex()])
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu('quality', PlayerPrefs.QUALITY_LABELS,
        PlayerPrefs.QUALITY_LABELS[this.qualityIndex()]), {
        placement: Placement.BottomRight
      })

      this.rowDivider(false)
    }
    .width('100%')
  }

  /** 全屏模式锁定位置行（V2.2.3 补充）：默认左侧 */
  @Builder
  lockPosRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('全屏模式锁定位置')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('全屏播放时锁定图标显示在左侧或右侧')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(PlayerPrefs.LOCK_POS_LABELS[Math.max(0, Math.min(PlayerPrefs.LOCK_POS_LABELS.length - 1, this.lockPos))])
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu('lockPos', PlayerPrefs.LOCK_POS_LABELS,
        PlayerPrefs.LOCK_POS_LABELS[Math.max(0, Math.min(PlayerPrefs.LOCK_POS_LABELS.length - 1, this.lockPos))]), {
        placement: Placement.BottomRight
      })

      this.rowDivider(false)
    }
    .width('100%')
  }

  /** 下拉刷新数目行：同上，内部读 @State，改完立刻刷新 */
  @Builder
  recCountRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('下拉刷新数目')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('每次下拉刷新拉取多少条')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(AppPrefs.recCountLabel(this.recCountIndex))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu(AppPrefs.KEY_REC_COUNT, AppPrefs.REC_COUNT_LABELS,
        AppPrefs.recCountLabel(this.recCountIndex)), {
        placement: Placement.BottomRight
      })

      this.rowDivider(false)
    }
    .width('100%')
  }

  /** 过滤词当前值：Builder 内部读取，保证保存后立刻回显 */
  private rowValue(key: string): string {
    return key === 'recommend' ? this.filterSummary(this.filterRecommend)
      : this.filterSummary(this.filterDanmaku);
  }

  /** 文本输入型设置行：右侧显示当前值摘要，点击打开编辑浮层 */
  @Builder
  textRow(title: string, hint: string, key: string, isLast: boolean) {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.rowValue(key).length > 0 ? this.rowValue(key) : '未设置')
          .fontSize(12)
          .fontColor(this.rowValue(key).length > 0
            ? $r('app.color.text_secondary') : $r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '42%' })

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.openFilterEditor(key);
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /** 跳转二级设置子页面（V2.2.4 补充 P1-5 / P1-7 / P1-8） */
  private openRoute(route: string): void {
    if (this.pathStack === undefined) {
      this.toast('页面栈未就绪');
      return;
    }
    this.pathStack.pushPathByName(route, '');
  }

  /** 画质项：按 key 读对应的 @State，保证 Builder 内部是响应式读取 */
  private qualityValue(key: string): number {
    if (key === 'wifiQuality') {
      return this.wifiQuality;
    }
    if (key === 'cellQuality') {
      return this.cellQuality;
    }
    return this.liveQuality;
  }

  private qualityOptions(key: string): Array<string> {
    return key === 'liveQuality' ? PlayerPrefs.LIVE_QUALITY_LABELS : PlayerPrefs.QUALITY_LABELS;
  }

  private qualityLabel(key: string): string {
    const options: Array<string> = this.qualityOptions(key);
    const index: number = key === 'liveQuality'
      ? PlayerPrefs.LIVE_QUALITIES.indexOf(this.qualityValue(key))
      : PlayerPrefs.QUALITIES.indexOf(this.qualityValue(key));
    return options[Math.max(0, Math.min(options.length - 1, index))];
  }

  private playerBool(key: string): boolean {
    if (key === 'noLogin1080') {
      return this.noLogin1080;
    }
    if (key === 'autoDownQuality') {
      return this.autoDownQuality;
    }
    return this.smoothMode;
  }

  private onPlayerToggle(key: string, value: boolean): void {
    if (key === 'noLogin1080') {
      this.noLogin1080 = value;
      this.prefs.noLogin1080 = value;
    } else if (key === 'autoDownQuality') {
      this.autoDownQuality = value;
      this.prefs.autoDownQuality = value;
    } else {
      this.smoothMode = value;
      this.prefs.smoothMode = value;
    }
    this.savePlayer(key, value);
  }

  /** 画质下拉行（V2.2.4 补充 P2-2）：Wi-Fi / 流量 / 直播默认分辨率 */
  @Builder
  qualityMenuRow(title: string, hint: string, key: string, isLast: boolean) {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.qualityLabel(key))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu(key, this.qualityOptions(key), this.qualityLabel(key)), {
        placement: Placement.BottomRight
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /** 播放器布尔偏好行（V2.2.4 补充 P2-2） */
  @Builder
  prefsToggleRow(title: string, hint: string, key: string, isLast: boolean) {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Toggle({ type: ToggleType.Switch, isOn: this.playerBool(key) })
          .selectedColor($r('app.color.brand_primary'))
          .onChange((value: boolean) => {
            if (value !== this.playerBool(key)) {
              this.onPlayerToggle(key, value);
            }
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /** 只读信息行（V2.2.4 补充 P2-2：B站定向流量支持） */
  @Builder
  infoRow(title: string, hint: string, value: string, isLast: boolean) {
    Column() {
      Row({ space: 4 }) {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(value)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  /** 跳转型设置行（V2.2.4 补充 P1-5 / P1-7 / P1-8） */
  @Builder
  routeRow(title: string, hint: string, route: string, isLast: boolean) {
    Column() {
      Row({ space: 6 }) {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(2)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.openRoute(route);
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  private onPick(key: string, index: number): void {
    if (key === 'quality') {
      this.quality = PlayerPrefs.QUALITIES[index];
      this.prefs.quality = this.quality;
      this.savePlayer('quality', this.quality);
      return;
    }
    if (key === 'wifiQuality') {
      this.wifiQuality = PlayerPrefs.QUALITIES[index];
      this.prefs.wifiQuality = this.wifiQuality;
      this.savePlayer('wifiQuality', this.wifiQuality);
      return;
    }
    if (key === 'cellQuality') {
      this.cellQuality = PlayerPrefs.QUALITIES[index];
      this.prefs.cellQuality = this.cellQuality;
      this.savePlayer('cellQuality', this.cellQuality);
      return;
    }
    if (key === 'liveQuality') {
      this.liveQuality = PlayerPrefs.LIVE_QUALITIES[index];
      this.prefs.liveQuality = this.liveQuality;
      this.savePlayer('liveQuality', this.liveQuality);
      return;
    }
    if (key === 'lockPos') {
      this.lockPos = index;
      this.prefs.lockPos = index;
      this.savePlayer('lockPos', index);
      return;
    }
    if (key === AppPrefs.KEY_REC_COUNT) {
      this.recCountIndex = index;
      this.pickNumber(AppPrefs.KEY_REC_COUNT, index);
      return;
    }
    if (key === AppPrefs.KEY_START_TAB) {
      this.startTab = index;
      this.pickNumber(AppPrefs.KEY_START_TAB, index);
      if (!AppPrefs.startTabAvailable(index)) {
        this.toast(`${AppPrefs.startTabLabel(index)}版块待建设，启动后进入首页`);
      }
      return;
    }
    if (key === AppPrefs.KEY_CARD_LAYOUT) {
      this.cardLayout = index;
      this.pickNumber(AppPrefs.KEY_CARD_LAYOUT, index);
      return;
    }
    if (key === AppPrefs.KEY_AUTHOR_NAME_MODE) {
      this.authorNameMode = index;
      this.pickNumber(AppPrefs.KEY_AUTHOR_NAME_MODE, index);
      return;
    }
    if (key === AppPrefs.KEY_TOP_INSET_COLOR) {
      this.topInsetColor = index;
      this.pickNumber(AppPrefs.KEY_TOP_INSET_COLOR, index);
      return;
    }
    if (key === AppPrefs.KEY_DYN_QUICK_ROWS) {
      this.dynQuickRows = index;
      this.pickNumber(AppPrefs.KEY_DYN_QUICK_ROWS, index);
      return;
    }
    if (key === AppPrefs.KEY_REC_FEED) {
      const prev: number = this.recFeed;
      this.recFeed = index;
      this.pickNumber(AppPrefs.KEY_REC_FEED, index);
      if (prev !== index) {
        // 来源切换后清掉首页缓存并广播刷新（首页 @StorageLink 订阅 tick）
        AppStorage.setOrCreate('muli_recFeedTick', (AppStorage.get<number>('muli_recFeedTick') ?? 0) + 1);
        this.toast('已切换推荐流来源，回到首页自动刷新');
      }
      return;
    }
    if (key === AppPrefs.KEY_ENTRY_ANIM) {
      this.entryAnim = index;
      this.pickNumber(AppPrefs.KEY_ENTRY_ANIM, index);
      return;
    }
    if (key === AppPrefs.KEY_FONT_SCALE) {
      this.fontScaleIndex = index;
      this.pickNumber(AppPrefs.KEY_FONT_SCALE, index);
      return;
    }
  }

  // ---------- 分组 ----------

  /** 外观展示（V2.2.4 补充）：放在「通用设置」之前，包含条目入场特效 / 字体大小 / 年度大会员徽标 */
  @Builder
  appearanceDisplayGroup() {
    Column() {
      this.menuRow('条目入场特效', '推荐流与动态卡片出现时的入场动效',
        AppPrefs.KEY_ENTRY_ANIM, AppPrefs.ENTRY_ANIM_LABELS[this.entryAnim],
        AppPrefs.ENTRY_ANIM_LABELS, false)
      this.menuRow('字体大小', '调整应用内文字整体大小，即时生效',
        AppPrefs.KEY_FONT_SCALE, AppPrefs.FONT_SCALE_LABELS[this.fontScaleIndex],
        AppPrefs.FONT_SCALE_LABELS, false)
      this.toggleRow('显示年度大会员徽标',
        '仅登录时显示；开启后「我的」页会籍徽标恒显示年度大会员金色徽标（纯本机装饰，不改变真实会籍）',
        AppPrefs.KEY_SHOW_ANNUAL_VIP, this.showAnnualVip, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 外观 · 通用设置：全局观感与通用行为 */
  @Builder
  appearanceGroup() {
    Column() {
      this.toggleRow('底部隐藏', '关闭后，底部栏将常驻页面。', AppPrefs.KEY_BOTTOM_HIDE,
        this.bottomHide, false)
      this.menuRow('默认启动页', '只改每次启动进入哪个版块，不改底部栏入口位置',
        AppPrefs.KEY_START_TAB, AppPrefs.startTabLabel(this.startTab),
        AppPrefs.START_TAB_LABELS, false)
      this.menuRow('UP 主过长名称', '视频卡里 UP 名超出可见宽度时的处理方式',
        AppPrefs.KEY_AUTHOR_NAME_MODE, AppPrefs.authorNameLabel(this.authorNameMode),
        AppPrefs.AUTHOR_NAME_LABELS, false)
      this.toggleRow('全局显示 IP 属地',
        '关闭后全局不再显示个人及其他用户 IP 属地。',
        AppPrefs.KEY_SHOW_IP, this.showIpLocation, false)
      this.toggleRow('播放区顶部沉浸', '默认沉浸到系统状态栏，关闭后顶部状态栏会添加黑色条作为增量。',
        AppPrefs.KEY_TOP_IMMERSIVE, this.topImmersive, false)
      this.menuRow('增量颜色', '仅在关闭「播放区顶部沉浸」时生效',
        AppPrefs.KEY_TOP_INSET_COLOR, AppPrefs.topInsetLabel(this.topInsetColor),
        AppPrefs.TOP_INSET_LABELS, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /**
   * 快捷操作（V2.1.6）：只在特定场景改变交互方式的三项。
   *
   * 单独一张卡而不是塞进「外观」里 —— 它们改的是「长按 / 展开 / 复制」这类操作习惯，
   * 和外观观感不是一类；三项都即时生效，不需要重启。
   */
  @Builder
  quickActionGroup() {
    Column() {
      this.toggleRow('推荐页长按悬浮弹窗', '开启后可在推荐页长按卡片进行快捷操作',
        AppPrefs.KEY_QUICK_MENU, this.quickMenu, false)
      this.toggleRow('横屏模式简介自动展开', '开启后进入横屏视频区简介区域自动展开',
        AppPrefs.KEY_BRIEF_AUTO_EXPAND, this.briefAutoExpand, false)
      this.toggleRow('横屏模式简介内容自由复制', '开启后对简介内容可自由选择复制',
        AppPrefs.KEY_BRIEF_COPY, this.briefCopy, !this.holdingHandSupported)
      if (this.holdingHandSupported) {
        this.toggleRow('智感握持',
          '开启后识别左右手握持，评论「评」悬浮钮与回复入口自动换到拇指侧（关闭后固定右侧）',
          AppPrefs.KEY_HOLDING_HAND, this.holdingHand, true)
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /**
   * 动态版块（V2.1.3）：与推荐版块平级的独立分组，只放动态页展示项。
   *
   * 之前是「播放器」里的 linkRow → 单独的二级页（SECTION_DYNAMIC），
   * 规格要求合成为一页，所以收敛成一行下拉，说明文字一并去掉。
   */
  @Builder
  dynamicGroup() {
    Column() {
      this.menuRow('快捷入口行数', '', AppPrefs.KEY_DYN_QUICK_ROWS,
        AppPrefs.dynQuickRowLabel(this.dynQuickRows), AppPrefs.DYN_QUICK_ROW_LABELS, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /**
   * 播放器分组（V2.1.0）。
   *
   * - 播放质量：档位与播放页设置面板共用 PlayerPrefs.QUALITIES，任一处修改两边同步；
   * - 播放行为：V2.1.3 起换成画中画四个开关（原来的 navRow 占位已删），
   *   与播放区「设置 - 画中画」共用 AppStorage key，任一处改动另一处即时同步；
   * - 过滤词拆成两条：推荐视频过滤（标题命中即不推荐）、视频弹幕过滤（命中不上屏）；
   * - 卡片布局保持原条目。动态页展示项已移到下面的「动态版块」分组。
   */
  @Builder
  playerGroup() {
    Column() {
      this.qualityRow()
      this.qualityMenuRow('Wi-Fi 默认分辨率', 'Wi-Fi 下播放视频优先请求的清晰度', 'wifiQuality', false)
      this.qualityMenuRow('流量默认分辨率', '移动网络下播放视频优先请求的清晰度', 'cellQuality', false)
      this.infoRow('直播默认分辨率', '暂不支持：本版本未内置直播间播放器，偏好暂不生效，后续接入直播播放后启用', '暂不支持', false)
      this.prefsToggleRow('免登录 1080P', '未登录且未开启大会员时，尝试请求 1080P 试看清晰度', 'noLogin1080', false)
      this.prefsToggleRow('卡顿自动降低清晰度', '连续卡顿时自动下调一档清晰度并重载播放', 'autoDownQuality', false)
      this.prefsToggleRow('流畅优先', '优先选择低码率、兼容性更好的编码与清晰度', 'smoothMode', false)
      this.infoRow('B站定向流量支持', '免流场景自动走 B 站移动端接口，本项目默认启用', '已开启', false)
      this.lockPosRow()
      this.toggleRow('视频自动播放', '开启后，进入视频后自动播放',
        AppPrefs.KEY_AUTO_PLAY, this.autoPlay, false)
      this.toggleRow('移动网络下允许播放', '开启后移动网络也会自动播放，注意流量使用',
        AppPrefs.KEY_MOBILE_AUTO_PLAY, this.mobileAutoPlay, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 画中画分组（V2.2.3 二次补充） */
  @Builder
  pipGroup() {
    Column() {
      this.toggleRow('后台画中画', '关闭后不再进入小窗，切到后台也不会继续播放',
        AppPrefs.KEY_PIP_ENABLED, this.pipEnabled, false)
      this.toggleRow('回到桌面或切换应用自动画中画', '开启后自动开启画中画，否则为手动开启。',
        AppPrefs.KEY_PIP_AUTO_ENTER, this.pipAutoEnter, false)
      this.toggleRow('进入/退出画中画不自动暂停', '关闭后，进入或退出画中画时视频自动暂停',
        AppPrefs.KEY_PIP_KEEP_PLAYING, this.pipKeepPlaying, false)
      this.toggleRow('画中画显示弹幕', '开启后，画中画将显示视频弹幕（占位，后续版本接入）',
        AppPrefs.KEY_PIP_DANMAKU, this.pipDanmaku, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 过滤词分组（V2.2.3 二次补充） */
  @Builder
  filterGroup() {
    Column() {
      this.textRow('推荐视频过滤', '关键词以中文逗号「，」隔开，标题命中的视频不再推荐', 'recommend', false)
      this.textRow('视频弹幕过滤', '关键词以中文逗号「，」隔开，命中的弹幕不会显示', 'danmaku', false)
      this.routeRow('评论过滤', '屏蔽大肥鱼等品牌词、@ 到人与自定义敏感词的评论', 'settings_comment_filter', true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 杂项分组（V2.2.3 二次补充）：占位，后续版本补充 */
  @Builder
  miscGroup() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('更多设置')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('占位，后续版本补充')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 推荐分组：卡片布局 / 下拉刷新保存 / 刷新数目 / 视频展示（竖屏化视频混排）/ 直播卡片 */
  @Builder
  recommendGroup() {
    Column() {
      this.menuRow('卡片布局', '推荐页即时生效', AppPrefs.KEY_CARD_LAYOUT,
        AppPrefs.cardLayoutLabel(this.cardLayout), AppPrefs.CARD_LAYOUT_LABELS, false)
      this.toggleRow('下拉刷新内容保存', '关闭后，下拉刷新不再保存前置内容',
        AppPrefs.KEY_REC_SAVE, this.recSave, false)
      this.recCountRow()
      this.toggleRow('竖屏视频展示', '开启后竖屏化视频也会在推荐页其他视频混乱展示，并在播放量数前标注「竖屏」',
        AppPrefs.KEY_SHOW_VERTICAL, this.showVertical, false)
      this.toggleRow('直播卡片不混入', '开启后，直播有关卡片不混入推荐页',
        AppPrefs.KEY_REC_HIDE_LIVE, this.recHideLive, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 过滤词摘要：超过一行时截断并且数出条数 */
  private filterSummary(text: string): string {
    const words: Array<string> = PlayerPrefs.keywords(text);
    if (words.length === 0) {
      return '';
    }
    return words.length > 2 ? `${words[0]}、${words[1]} 等 ${words.length} 个` : words.join('、');
  }

  private qualityIndex(): number {
    const index: number = PlayerPrefs.QUALITIES.indexOf(this.quality);
    return index < 0 ? 0 : index;
  }

  /** 过滤词编辑浮层：文本输入式，中文逗号分隔 */
  @Builder
  filterEditor() {
    if (this.filterDialogVisible) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
          .onClick(() => {
            this.filterDialogVisible = false;
          })

        Column({ space: 12 }) {
          Text(this.filterKey === 'recommend' ? '推荐视频过滤' : '视频弹幕过滤')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          Text(this.filterKey === 'recommend'
            ? '标题包含任一关键词的视频将不再出现在播放页推荐中'
            : '正文包含任一关键词的弹幕将不再上屏')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')

          TextInput({ text: this.filterDraft, placeholder: '例如：广告，剧透，标题党' })
            .width('100%')
            .height(44)
            .fontSize(14)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(10)
            .onChange((value: string) => {
              this.filterDraft = value;
            })

          Text(`已识别 ${PlayerPrefs.keywords(this.filterDraft).length} 个关键词（用中文逗号隔开）`)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')

          Row({ space: 10 }) {
            Text('清空')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .padding({ top: 9, bottom: 9 })
              .backgroundColor($r('app.color.bg_field'))
              .borderRadius(18)
              .onClick(() => {
                this.filterDraft = '';
              })
            Text('保存')
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .padding({ top: 9, bottom: 9 })
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(18)
              .onClick(() => {
                this.applyFilterEditor();
              })
          }
          .width('100%')
        }
        .width('86%')
        .padding(16)
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius(16)
      }
      .width('100%')
      .height('100%')
    }
  }

  @Builder
  partitionGrid() {
    Column() {
      Grid() {
        ForEach(ChannelRegistry.HOME_CHANNELS, (channel: Channel) => {
          GridItem() {
            Column() {
              Text(channel.label)
                .fontSize(13)
                .fontColor(ChannelRegistry.isSelected(this.partitions, channel.key)
                  ? $r('app.color.brand_primary') : $r('app.color.text_secondary'))
                .maxLines(1)
            }
            .width('100%')
            .height(PARTITION_CELL_HEIGHT)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(ChannelRegistry.isSelected(this.partitions, channel.key)
              ? $r('app.color.brand_tint') : $r('app.color.bg_field'))
            .borderRadius(10)
            .border({
              width: ChannelRegistry.isSelected(this.partitions, channel.key) ? 1.5 : 0.5,
              color: ChannelRegistry.isSelected(this.partitions, channel.key)
                ? $r('app.color.brand_primary') : $r('app.color.divider')
            })
            .onClick(() => {
              this.togglePartition(channel.key);
            })
          }
        }, (channel: Channel) => channel.key)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr')
      .columnsGap(PARTITION_GAP)
      .rowsGap(PARTITION_GAP)
      .width('100%')
      .height(this.partitionRows() * PARTITION_CELL_HEIGHT + (this.partitionRows() - 1) * PARTITION_GAP)

      Text(`已展示 ${ChannelRegistry.selectedCount(this.partitions)} / ${ChannelRegistry.count()} 个分区，点击方块加边框表示展示`)
        .width('100%')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ top: 10 })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 14 })
  }

  @Builder
  playPageGroup() {
    Column() {
      this.toggleRow('显示 List', '关闭后不再显示 List', AppPrefs.KEY_LIST_VISIBLE,
        this.listVisible, false)
      this.toggleRow('跟随界面移动隐藏', '关闭后上滑界面 List 将保持显示', AppPrefs.KEY_LIST_FOLLOW,
        this.listFollow, false)
      this.toggleRow('点击分区 List 全量刷新', '实验性：开启后点击顶部的分区 List，实现单个分区全量刷新（刷新前内容可能不保存）',
        AppPrefs.KEY_LIST_TAP_REFRESH, this.listTapRefresh, false)

      Row() {
        Text('显示分区')
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('4 列块状展示')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 14, bottom: 2 })
      .alignItems(VerticalAlign.Center)

      this.partitionGrid()
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /**
   * 空降助手分组（V2.2.1）：总开关 + 「助手配置 去配置」展开分类开关。
   *
   * - 总开关默认关闭，标题下带小字说明；开启后播放页按启用分类自动跳过空降片段；
   * - 「助手配置」行点击「去配置」在本页向下展开分类开关卡（参考更新日志的展开样式），
   *   开关即时生效并写入 PlayerPrefs.sbCategories；
   * - 分类清单对齐 SponsorCategory 的主流类目（赞助广告 / 自我推广 / 三方推广 /
   *   互动求三连 / 精彩看点 / 开场 / 结尾 / 回顾预告 / 填充 / 音乐相关）。
   */
  @Builder
  sponsorBlockGroup() {
    Column() {
      this.toggleRow('空降助手', '开启后，播放页自动跳过已启用类别的空降片段',
        AppPrefs.KEY_SB_ENABLED, this.sbEnabled, false)
      Row() {
        Text('助手配置')
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('去配置')
          .fontSize(13)
          .fontColor($r('app.color.brand_primary'))
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .height(ROW_HEIGHT)
      .padding({ left: 14, right: 14 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.openRoute('settings_sponsorblock');
      })
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /**
   * 字幕配置分组（V2.2.6，需求 5.3）：目前只有总开关，默认关闭；
   * 具体的大模型 / 翻译配置项下版本增加。
   */
  @Builder
  subtitleGroup() {
    Column() {
      this.toggleRow('字幕总开关', '请先于下方进行配置，连接功后开启',
        AppPrefs.KEY_SUBTITLE_ENABLED, this.subtitleEnabled, true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 视频推荐分组（V2.2.1）：推荐流来源（手机端 / Web端），切换后回首页自动刷新 */
  @Builder
  recFeedGroup() {
    Column() {
      this.menuRow('推荐流来源', '三种端口的推荐结果与去重效果不同，切换后回到首页自动刷新',
        AppPrefs.KEY_REC_FEED, AppPrefs.recFeedLabel(this.recFeed),
        AppPrefs.REC_FEED_LABELS, false)
      this.routeRow('黑名单管理', '查看已拉黑的用户，并可随时取消拉黑', 'settings_blacklist', true)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.Top }) {
        Scroll(this.scroller) {
          Column() {
            Row()
              .width('100%')
              .height(64 + this.statusBarH)

            if (this.section === SECTION_PLAYER) {
              this.sectionLabel('播放器')
              this.playerGroup()
              this.sectionLabel('画中画')
              this.pipGroup()
              this.sectionLabel('过滤词')
              this.filterGroup()
              this.sectionLabel('杂项')
              this.miscGroup()
            } else if (this.section === SECTION_SECTIONS) {
              this.sectionLabel('推荐版块')
              this.recommendGroup()
              this.sectionLabel('动态版块')
              this.dynamicGroup()
              this.sectionLabel('播放页 · List 分区')
              this.playPageGroup()
            } else if (this.section === SECTION_ACCESSIBILITY) {
              this.sectionLabel('空降助手')
              this.sponsorBlockGroup()
              this.sectionLabel('视频推荐')
              this.recFeedGroup()
              this.sectionLabel('字幕配置')
              this.subtitleGroup()
            } else {
              this.sectionLabel('外观展示')
              this.appearanceDisplayGroup()
              this.sectionLabel('通用设置')
              this.appearanceGroup()
              this.sectionLabel('快捷操作')
              this.quickActionGroup()
            }
          }
          .width('100%')
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        // 取消垂直居中：内容不足一屏时也从顶部开始排，不再被 Scroll 居中
        .align(Alignment.Top)

        this.filterEditor()
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: this.pageTitle() }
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
    .hideBackButton(false)
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
  }
}
