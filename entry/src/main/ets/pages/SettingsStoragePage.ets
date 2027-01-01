import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { AppPrefs } from '../services/AppPrefs';
import { PlayerPrefs } from '../services/PlayerPrefs';

const ROW_HEIGHT: number = 56;

/**
 * 缓存与存储页（V2.2.5 占位）。
 *
 * 需求要求先摆出条目：仅 Wi-Fi 下载、默认缓存清晰度、清除缓存。
 * 视频离线缓存功能尚未接入，本页只保存两项偏好并提供清除入口占位。
 */
@Component
export struct SettingsStoragePage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @StorageLink(AppPrefs.KEY_CACHE_ONLY_WIFI) cacheOnlyWifi: boolean = true;
  @StorageLink(AppPrefs.KEY_CACHE_QN) cacheQn: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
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

  private onToggle(key: string, value: boolean): void {
    AppStorage.setOrCreate(key, value);
    AppPrefs.save(this.context(), key, value);
  }

  private onPickQn(index: number): void {
    this.cacheQn = index;
    AppPrefs.save(this.context(), AppPrefs.KEY_CACHE_QN, index);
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

  @Builder
  qnMenu() {
    Menu() {
      ForEach(PlayerPrefs.QUALITY_LABELS, (label: string, index: number) => {
        MenuItem({ content: label })
          .selected(index === this.cacheQn)
          .onClick(() => {
            this.onPickQn(index);
          })
      }, (label: string, index: number) => `cache_qn_${index}`)
    }
  }

  private qnLabel(): string {
    if (this.cacheQn < 0 || this.cacheQn >= PlayerPrefs.QUALITY_LABELS.length) {
      return PlayerPrefs.QUALITY_LABELS[0];
    }
    return PlayerPrefs.QUALITY_LABELS[this.cacheQn];
  }

  @Builder
  menuRow(title: string, hint: string, label: string, isLast: boolean) {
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

        Text(label)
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
      .bindMenu(this.qnMenu(), { placement: Placement.BottomRight })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  @Builder
  clearRow() {
    Row() {
      Column({ space: 3 }) {
        Text('清除缓存')
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Text('当前版本暂未接入视频缓存，无需清理')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text('清除')
        .fontSize(13)
        .fontColor($r('app.color.brand_primary'))
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_HEIGHT })
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.toast('视频缓存功能暂未接入');
    })
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column() {
          Row()
            .width('100%')
            .height(64 + this.statusBarH)

          this.sectionLabel('下载')
          Column() {
            this.toggleRow('仅 Wi-Fi 下载', '缓存视频时仅在 Wi-Fi 网络下下载（当前仅保存偏好）',
              AppPrefs.KEY_CACHE_ONLY_WIFI, this.cacheOnlyWifi, false)
            this.menuRow('默认缓存清晰度', '离线缓存时优先选择的清晰度（当前仅保存偏好）',
              this.qnLabel(), true)
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          this.sectionLabel('缓存')
          Column() {
            this.clearRow()
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          Text('提示：视频离线缓存功能尚未接入，以上设置先保存偏好，后续版本接入后自动生效。')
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
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: '缓存与存储' }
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
