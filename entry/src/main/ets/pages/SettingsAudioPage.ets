import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { PlayerPrefs } from '../services/PlayerPrefs';

const ROW_HEIGHT: number = 56;

/**
 * 音频设置页（V2.2.4 补充 P2-3）。
 *
 * 参考 PiliNara 的音视频设置，除倍速外全部收录：解码方式、首选编码、同步模式、
 * 最高音量、音量均衡、点播缓冲秒数与缓冲上限。当前内核为系统 AVPlayer，
 * 偏好先落盘，能生效的（首选编码 / 音量上限）在播放链路里读取。
 */
@Component
export struct SettingsAudioPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State decodeMode: number = 0;
  @State preferCodecs: number = 0;
  @State syncMode: number = 0;
  @State maxVolume: number = 100;
  @State loudnorm: boolean = false;
  @State bufferSec: number = 30;
  @State bufferMaxMb: number = 0;
  private scroller: Scroller = new Scroller();
  private prefs: PlayerPrefs = new PlayerPrefs();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.reload();
  }

  private async reload(): Promise<void> {
    const prefs: PlayerPrefs = await PlayerPrefs.load(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.decodeMode = prefs.audioDecodeMode;
    this.preferCodecs = prefs.audioPreferCodecs;
    this.syncMode = prefs.audioSyncMode;
    this.maxVolume = prefs.audioMaxVolume;
    this.loudnorm = prefs.audioLoudnorm;
    this.bufferSec = prefs.audioBufferSec;
    this.bufferMaxMb = prefs.audioBufferMaxMb;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
  }

  private async save(key: string, value: number | boolean): Promise<void> {
    await this.prefs.save(this.context(), key, value);
    AppStorage.setOrCreate('muli_playerPrefsTick', (AppStorage.get<number>('muli_playerPrefsTick') ?? 0) + 1);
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

  private pickMenuLabel(key: string): string {
    if (key === 'audioDecodeMode') {
      return PlayerPrefs.DECODE_LABELS[this.decodeMode] ?? PlayerPrefs.DECODE_LABELS[0];
    }
    if (key === 'audioPreferCodecs') {
      return PlayerPrefs.CODEC_LABELS[this.preferCodecs] ?? PlayerPrefs.CODEC_LABELS[0];
    }
    return PlayerPrefs.SYNC_LABELS[this.syncMode] ?? PlayerPrefs.SYNC_LABELS[0];
  }

  private pickMenuIndex(key: string): number {
    if (key === 'audioDecodeMode') {
      return this.decodeMode;
    }
    if (key === 'audioPreferCodecs') {
      return this.preferCodecs;
    }
    return this.syncMode;
  }

  private pickMenuOptions(key: string): Array<string> {
    if (key === 'audioDecodeMode') {
      return PlayerPrefs.DECODE_LABELS;
    }
    if (key === 'audioPreferCodecs') {
      return PlayerPrefs.CODEC_LABELS;
    }
    return PlayerPrefs.SYNC_LABELS;
  }

  private onPick(key: string, index: number): void {
    if (key === 'audioDecodeMode') {
      this.decodeMode = index;
      this.save('audioDecodeMode', index);
    } else if (key === 'audioPreferCodecs') {
      this.preferCodecs = index;
      this.save('audioPreferCodecs', index);
    } else {
      this.syncMode = index;
      this.save('audioSyncMode', index);
    }
  }

  @Builder
  menuRow(title: string, hint: string, key: string, isLast: boolean) {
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

        Text(this.pickMenuLabel(key))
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
      .bindMenu(this.optionMenu(key, this.pickMenuOptions(key), this.pickMenuIndex(key)), {
        placement: Placement.BottomRight
      })

      this.rowDivider(isLast)
    }
    .width('100%')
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
    if (key === 'audioLoudnorm') {
      this.loudnorm = value;
      this.save(key, value);
    }
  }

  @Builder
  sliderRow(title: string, hint: string, key: string, value: number, min: number, max: number,
    step: number, unit: string, isLast: boolean) {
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

        Text(`${this.sliderValue(key)}${unit}`)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 })

      Slider({ value: value, min: min, max: max, step: step })
        .width('100%')
        .padding({ left: 6, right: 6 })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((changed: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.onSlider(key, changed);
          }
        })
        .margin({ bottom: 6 })

      this.rowDivider(isLast)
    }
    .width('100%')
  }

  private sliderValue(key: string): number {
    if (key === 'audioMaxVolume') {
      return Math.round(this.maxVolume);
    }
    if (key === 'audioBufferSec') {
      return Math.round(this.bufferSec);
    }
    return Math.round(this.bufferMaxMb);
  }

  private onSlider(key: string, value: number): void {
    const rounded: number = Math.round(value);
    if (key === 'audioMaxVolume') {
      this.maxVolume = rounded;
    } else if (key === 'audioBufferSec') {
      this.bufferSec = rounded;
    } else {
      this.bufferMaxMb = rounded;
    }
    this.save(key, rounded);
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column() {
          Row()
            .width('100%')
            .height(64 + this.statusBarH)

          this.sectionLabel('解码')
          Column() {
            this.menuRow('解码方式', '自动 / 硬解优先 / 软解优先，当前内核由系统决策', 'audioDecodeMode', false)
            this.menuRow('首选编码', 'DASH 取流时优先选择的视频编码', 'audioPreferCodecs', true)
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          this.sectionLabel('同步')
          Column() {
            this.menuRow('视频同步模式', '音画不同步时以哪一路时钟为准', 'audioSyncMode', true)
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          this.sectionLabel('音量')
          Column() {
            this.sliderRow('最高音量', '手势调音时系统媒体音量上限的百分比', 'audioMaxVolume',
              this.maxVolume, 20, 100, 5, '%', false)
            this.toggleRow('音量均衡', '拉平忽大忽小的音量（当前内核仅记录偏好）', 'audioLoudnorm',
              this.loudnorm, true)
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          this.sectionLabel('缓冲')
          Column() {
            this.sliderRow('点播缓冲秒数', '起播前预缓冲的时长', 'audioBufferSec',
              this.bufferSec, 5, 120, 5, ' 秒', false)
            this.sliderRow('缓冲上限', '0 表示不限制；单位 MB', 'audioBufferMaxMb',
              this.bufferMaxMb, 0, 1024, 32, ' MB', true)
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(CARD_RADIUS)

          Text('提示：当前播放内核为系统 AVPlayer，解码方式 / 音量均衡 / 缓冲项仅保存偏好；首选编码与最高音量会在播放链路中生效。')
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
        title: { mainTitle: '音频设置' }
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
