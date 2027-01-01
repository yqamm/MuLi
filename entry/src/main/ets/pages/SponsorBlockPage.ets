import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { AppPrefs } from '../services/AppPrefs';
import { PlayerPrefs } from '../services/PlayerPrefs';
import {
  SponsorBlockService, SponsorCategory, SponsorCategoryInfo, SponsorUserInfo
} from '../services/SponsorBlockService';

const ROW_HEIGHT: number = 56;

/**
 * 空降助手配置页（V2.2.4 补充 P1-5），入口：辅助功能 → 空降助手 → 去配置。
 *
 * 参考 PiliNara 的 SponsorBlock 设置：服务器状态、最短片段时长、跳过 Toast、
 * 快进进片段中间仍跳过、跳过追踪、用户统计、每类跳过类型、用户 ID 与服务器地址。
 */
@Component
export struct SponsorBlockPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @StorageLink(AppPrefs.KEY_SB_ENABLED) sbEnabled: boolean = false;
  @State server: string = SponsorBlockService.DEFAULT_SERVER;
  @State userId: string = '';
  @State modes: string = '';
  @State categories: string = '';
  @State limit: number = 0;
  @State toastOn: boolean = true;
  @State skipWhenSeek: boolean = true;
  @State track: boolean = true;
  @State serverOnline: number = 0;
  @State checking: boolean = false;
  @State infoText: string = '';
  @State infoLoading: boolean = false;
  @State editorVisible: boolean = false;
  @State editorKey: string = '';
  @State editorText: string = '';
  @StorageLink('muli_sbTick') tick: number = 0;
  private scroller: Scroller = new Scroller();
  private prefs: PlayerPrefs = new PlayerPrefs();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.reload();
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async reload(): Promise<void> {
    const prefs: PlayerPrefs = await PlayerPrefs.load(this.context());
    this.server = prefs.sbServer.length > 0 ? prefs.sbServer : SponsorBlockService.DEFAULT_SERVER;
    this.userId = prefs.sbUserId;
    this.modes = prefs.sbModes;
    this.categories = prefs.sbCategories;
    this.limit = prefs.sbLimit;
    this.toastOn = prefs.sbToast;
    this.skipWhenSeek = prefs.sbSkipWhenSeek;
    this.track = prefs.sbTrack;
    this.checkServer();
  }

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
  }

  private async save(key: string, value: number | boolean | string): Promise<void> {
    await this.prefs.save(this.context(), key, value);
    this.tick++;
    AppStorage.setOrCreate('muli_sbTick', this.tick);
  }

  private async checkServer(): Promise<void> {
    if (this.checking) {
      return;
    }
    this.checking = true;
    this.serverOnline = 0;
    const ok: boolean = await SponsorBlockService.uptime(this.server);
    this.serverOnline = ok ? 1 : 2;
    this.checking = false;
  }

  private async loadUserInfo(): Promise<void> {
    if (this.infoLoading) {
      return;
    }
    this.infoLoading = true;
    const info: SponsorUserInfo | null = await SponsorBlockService.userInfo(this.userId, this.server);
    if (info === null) {
      this.infoText = '获取失败，请检查服务器地址或网络';
    } else {
      this.infoText = `已观看 ${info.viewCount} 次 · 节省 ${info.minutesSaved} 分钟 · 提交 ${info.segmentCount} 段`;
    }
    this.infoLoading = false;
  }

  private statusText(): string {
    if (this.checking) {
      return '检测中…';
    }
    if (this.serverOnline === 1) {
      return '运行正常';
    }
    if (this.serverOnline === 2) {
      return '无法连接';
    }
    return '点击检测';
  }

  private statusColor(): ResourceColor {
    if (this.checking) {
      return $r('app.color.text_tertiary');
    }
    if (this.serverOnline === 1) {
      return '#00b34a';
    }
    if (this.serverOnline === 2) {
      return '#e53935';
    }
    return $r('app.color.text_secondary');
  }

  private shortId(): string {
    if (this.userId.length <= 12) {
      return this.userId;
    }
    return `${this.userId.substring(0, 8)}…${this.userId.substring(this.userId.length - 4)}`;
  }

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
            this.onToggle(key, value);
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

  private onToggle(key: string, value: boolean): void {
    if (key === 'master') {
      this.sbEnabled = value;
      AppPrefs.save(this.context(), AppPrefs.KEY_SB_ENABLED, value);
      return;
    }
    if (key === 'sbToast') {
      this.toastOn = value;
      this.save('sbToast', value);
      return;
    }
    if (key === 'sbSkipWhenSeek') {
      this.skipWhenSeek = value;
      this.save('sbSkipWhenSeek', value);
      return;
    }
    this.track = value;
    this.save('sbTrack', value);
  }

  @Builder
  statusRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('服务器状态')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(this.server)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.statusText())
          .fontSize(13)
          .fontColor(this.statusColor())
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.checkServer();
      })

      this.rowDivider(false)
    }
    .width('100%')
  }

  @Builder
  navRow(title: string, hint: string, value: string, isLast: boolean, action: () => void) {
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

        if (value.length > 0) {
          Text(value)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .constraintSize({ maxWidth: 130 })
        }

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        action();
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  @Builder
  limitRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('最短片段时长')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('短于该时长的片段将被忽略，0 表示不过滤')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(`${Math.round(this.limit)} 秒`)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 })

      Slider({ value: this.limit, min: 0, max: 60, step: 1 })
        .width('100%')
        .padding({ left: 6, right: 6 })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((changed: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.limit = Math.round(changed);
            this.save('sbLimit', this.limit);
          }
        })
        .margin({ bottom: 6 })

      this.rowDivider(false)
    }
    .width('100%')
  }

  @Builder
  infoRow() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('我的统计')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(this.infoText.length > 0 ? this.infoText
            : (this.infoLoading ? '获取中…' : '点击查看观看次数、节省分钟数与提交片段数'))
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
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
        this.loadUserInfo();
      })

      this.rowDivider(true)
    }
    .width('100%')
  }

  @Builder
  modeMenu(catKey: string, currentLabel: string) {
    Menu() {
      ForEach(PlayerPrefs.SB_MODE_LABELS, (label: string, index: number) => {
        MenuItem({ content: label })
          .selected(label === currentLabel)
          .onClick(() => {
            this.setMode(catKey, PlayerPrefs.SB_MODE_KEYS[index]);
          })
      }, (label: string, index: number) => `${catKey}_${index}`)
    }
  }

  @Builder
  categoryRow(cat: SponsorCategoryInfo, isLast: boolean) {
    Column() {
      Row({ space: 10 }) {
        Column()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor(cat.color)

        Column({ space: 2 }) {
          Text(cat.title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(cat.desc)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(PlayerPrefs.SB_MODE_LABELS[PlayerPrefs.SB_MODE_KEYS.indexOf(
          PlayerPrefs.sbMode(this.modes, this.categories, cat.key))])
          .fontSize(12)
          .fontColor(PlayerPrefs.sbMode(this.modes, this.categories, cat.key) === 'off'
            ? $r('app.color.text_tertiary') : $r('app.color.brand_primary'))

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(12)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.modeMenu(cat.key, PlayerPrefs.SB_MODE_LABELS[PlayerPrefs.SB_MODE_KEYS.indexOf(
        PlayerPrefs.sbMode(this.modes, this.categories, cat.key))]), {
        placement: Placement.BottomRight
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  private setMode(catKey: string, mode: string): void {
    const nextModes: string = PlayerPrefs.sbModesSet(this.modes, this.categories, catKey, mode);
    const cats: Array<string> = PlayerPrefs.sbCategoryList(this.categories);
    if (mode === 'off') {
      const idx: number = cats.indexOf(catKey);
      if (idx >= 0) {
        cats.splice(idx, 1);
      }
    } else if (cats.indexOf(catKey) < 0) {
      cats.push(catKey);
    }
    this.modes = nextModes;
    this.categories = cats.join(',');
    this.save('sbModes', this.modes);
    this.prefs.save(this.context(), 'sbCategories', this.categories);
  }

  private openEditor(key: string): void {
    this.editorKey = key;
    this.editorText = key === 'server' ? this.server : this.userId;
    this.editorVisible = true;
  }

  private applyEditor(): void {
    if (this.editorKey === 'server') {
      let next: string = this.editorText.trim();
      while (next.endsWith('/')) {
        next = next.substring(0, next.length - 1);
      }
      if (next.length === 0) {
        next = SponsorBlockService.DEFAULT_SERVER;
      }
      if (!next.startsWith('http://') && !next.startsWith('https://')) {
        this.toast('地址需以 http:// 或 https:// 开头');
        return;
      }
      this.server = next;
      this.save('sbServer', next);
      this.checkServer();
    } else {
      const next: string = this.editorText.trim();
      if (next.length < 30 || !/^[A-Za-z0-9]+$/.test(next)) {
        this.toast('用户 ID 至少 30 位，且仅含字母与数字');
        return;
      }
      this.userId = next;
      this.save('sbUserId', next);
      this.infoText = '';
    }
    this.editorVisible = false;
  }

  @Builder
  editorOverlay() {
    if (this.editorVisible) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
          .onClick(() => {
            this.editorVisible = false;
          })

        Column({ space: 12 }) {
          Text(this.editorKey === 'server' ? '服务器地址' : '用户 ID')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          Text(this.editorKey === 'server'
            ? '填写 SponsorBlock 兼容 API 的根地址，例如 https://bsb.prts.cc'
            : '用于社区统计上报，至少 30 位字母数字；可点击重新生成')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')

          TextInput({ text: this.editorText, placeholder: this.editorKey === 'server' ? 'https://bsb.prts.cc' : '32 位十六进制' })
            .width('100%')
            .height(44)
            .fontSize(14)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(10)
            .onChange((value: string) => {
              this.editorText = value;
            })

          Row({ space: 10 }) {
            Text('取消')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .padding({ top: 9, bottom: 9 })
              .backgroundColor($r('app.color.bg_field'))
              .borderRadius(18)
              .onClick(() => {
                this.editorVisible = false;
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
                this.applyEditor();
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

  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.Center }) {
        Scroll(this.scroller) {
          Column() {
            Row()
              .width('100%')
              .height(64 + this.statusBarH)

            this.sectionLabel('总开关')
            Column() {
              this.toggleRow('启用空降助手', '默认关闭；开启后自动跳过已标记的赞助、推广与互动片段', 'master',
                this.sbEnabled, true)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('服务器')
            Column() {
              this.statusRow()
              this.navRow('服务器地址', '默认为社区公共服务器 bsb.prts.cc', '', false, () => {
                this.openEditor('server');
              })
              this.navRow('恢复默认服务器', '', '', true, () => {
                this.server = SponsorBlockService.DEFAULT_SERVER;
                this.save('sbServer', this.server);
                this.checkServer();
                this.toast('已恢复默认服务器');
              })
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('跳过行为')
            Column() {
              this.limitRow()
              this.toggleRow('显示跳过提示', '跳过片段时在底部弹出 Toast 提示', 'sbToast', this.toastOn, false)
              this.toggleRow('快进到片段中间时仍跳过', '通过进度条或方向键跳进片段内部，仍按该片段的跳过类型处理',
                'sbSkipWhenSeek', this.skipWhenSeek, false)
              this.toggleRow('跳过追踪', '把已跟随跳过的片段上报给社区，帮助统计有效片段', 'sbTrack', this.track, true)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('我的信息')
            Column() {
              this.infoRow()
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('跳过类别')
            Column() {
              ForEach(SponsorCategory.all(), (cat: SponsorCategoryInfo, index: number) => {
                this.categoryRow(cat, index === SponsorCategory.all().length - 1)
              }, (cat: SponsorCategoryInfo) => cat.key)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('用户')
            Column() {
              this.navRow('用户 ID', '用于社区统计上报，首次使用自动生成', this.shortId(), false, () => {
                this.openEditor('userId');
              })
              this.navRow('重新生成用户 ID', '生成新的 32 位随机 ID', '', true, () => {
                this.userId = PlayerPrefs.newSbUserId();
                this.save('sbUserId', this.userId);
                this.infoText = '';
                this.toast('已生成新的用户 ID');
              })
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            Text('空降助手数据来自 BilibiliSponsorBlock 社区。分类跳过类型与 PiliNara 对齐，修改后立即生效。')
              .fontSize(11)
              .lineHeight(16)
              .fontColor($r('app.color.text_tertiary'))
              .padding({ left: 14, right: 14, top: 10, bottom: 30 })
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
        .align(Alignment.Top)

        this.editorOverlay()
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: '空降助手' }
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
