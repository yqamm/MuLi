import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { PlayerPrefs } from '../services/PlayerPrefs';
import { CommentFilterService } from '../services/CommentFilterService';

const ROW_HEIGHT: number = 56;

/**
 * 评论过滤页（V2.2.4 补充 P1-7），入口：播放设置 → 过滤词 → 评论过滤。
 *
 * 参考 PiliNara 的评论屏蔽：四档屏蔽强度、楼中楼策略、自定义屏蔽词 / 用户名。
 * 改动后通过 AppStorage 'muli_commentFilterTick' 通知视频页刷新评论。
 */
@Component
export struct SettingsCommentFilterPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State filterOn: boolean = false;
  @State tier: number = 1;
  @State subMode: number = 0;
  @State words: string = '';
  @State names: string = '';
  @State editorKey: string = '';
  @State editorText: string = '';
  @State editorVisible: boolean = false;
  @StorageLink('muli_commentFilterTick') tick: number = 0;
  private scroller: Scroller = new Scroller();
  private prefs: PlayerPrefs = new PlayerPrefs();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.reload();
  }

  private async reload(): Promise<void> {
    const prefs: PlayerPrefs = await PlayerPrefs.load(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.filterOn = prefs.commentFilterOn;
    this.tier = prefs.commentFilterTier;
    this.subMode = prefs.commentFilterSub;
    this.words = prefs.commentFilterWords;
    this.names = prefs.commentFilterNames;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async save(key: string, value: number | boolean | string): Promise<void> {
    await this.prefs.save(this.context(), key, value);
    this.tick++;
    AppStorage.setOrCreate('muli_commentFilterTick', this.tick);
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
  optionMenu(key: string, options: Array<string>, currentIndex: number) {
    Menu() {
      ForEach(options, (label: string, index: number) => {
        MenuItem({ content: label })
          .selected(index === currentIndex)
          .onClick(() => {
            this.onPick(key, index);
          })
      }, (label: string, index: number) => `${key}_${index}`)
    }
  }

  private onPick(key: string, index: number): void {
    if (key === 'tier') {
      this.tier = index;
      this.save('commentFilterTier', index);
    } else {
      this.subMode = index;
      this.save('commentFilterSub', index);
    }
  }

  private wordCount(text: string): number {
    return CommentFilterService.splitWords(text).length;
  }

  @Builder
  toggleRow(title: string, hint: string, checked: boolean, isLast: boolean) {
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
            this.filterOn = value;
            this.save('commentFilterOn', value);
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

  @Builder
  menuRow(title: string, hint: string, isTier: boolean) {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(isTier ? CommentFilterService.TIER_HINTS[this.tier] : CommentFilterService.SUB_HINTS[this.subMode])
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(3)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(isTier ? CommentFilterService.TIER_LABELS[this.tier] : CommentFilterService.SUB_LABELS[this.subMode])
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
      .bindMenu(this.optionMenu(isTier ? 'tier' : 'sub',
        isTier ? CommentFilterService.TIER_LABELS : CommentFilterService.SUB_LABELS,
        isTier ? this.tier : this.subMode), {
        placement: Placement.BottomRight
      })

      this.rowDivider(!isTier)
    }
    .width('100%')
  }

  @Builder
  editorRow(title: string, hint: string, key: string, summary: string, isLast: boolean) {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(hint)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(summary.length > 0 ? summary : '未设置')
          .fontSize(12)
          .fontColor(summary.length > 0 ? $r('app.color.text_secondary') : $r('app.color.text_tertiary'))
          .maxLines(1)
          .constraintSize({ maxWidth: 150 })

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.openEditor(key);
      })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  private openEditor(key: string): void {
    this.editorKey = key;
    this.editorText = key === 'words' ? this.words : this.names;
    this.editorVisible = true;
  }

  private applyEditor(): void {
    const clean: string = CommentFilterService.splitWords(this.editorText).join('，');
    if (this.editorKey === 'words') {
      this.words = clean;
      this.save('commentFilterWords', clean);
    } else {
      this.names = clean;
      this.save('commentFilterNames', clean);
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
          Text(this.editorKey === 'words' ? '自定义屏蔽词' : '自定义屏蔽用户名')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          Text('用中文逗号、顿号或换行分隔，最多 100 条，单条不超过 24 字')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')

          TextArea({ text: this.editorText, placeholder: this.editorKey === 'words' ? '例如：恰饭，引流' : '例如：某某账号' })
            .width('100%')
            .height(130)
            .fontSize(14)
            .padding(12)
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(10)
            .onChange((value: string) => {
              this.editorText = value;
            })

          Text(`已识别 ${this.wordCount(this.editorText)} 条${this.wordCount(this.editorText) >= 100 ? '（已达上限）' : ''}`)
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
                this.editorText = '';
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

            this.sectionLabel('评论过滤')
            Column() {
              this.toggleRow('启用评论过滤', '开启后按下方规则过滤视频评论、动态评论与楼中楼', this.filterOn, true)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('屏蔽强度')
            Column() {
              this.menuRow('屏蔽档位', '', true)
              this.menuRow('楼中楼策略', '', false)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            this.sectionLabel('自定义')
            Column() {
              this.editorRow('自定义屏蔽词', '评论正文包含任一关键词时过滤',
                'words', CommentFilterService.splitWords(this.words).join('，'), false)
              this.editorRow('自定义屏蔽用户名', '账号名包含任一关键词时过滤',
                'names', CommentFilterService.splitWords(this.names).join('，'), true)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)

            Text(`品牌词：${CommentFilterService.brandHint()}（简繁通吃）。回复 @ 前缀会先剥离再判断正文；置顶评论保留。`)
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
        title: { mainTitle: '评论过滤' }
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
