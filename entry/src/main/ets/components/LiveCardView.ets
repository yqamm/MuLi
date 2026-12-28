import { emptyLiveCard, LiveCard } from '../model/BiliModels';
import { PAGE_PADDING } from '../common/DesignSpec';
import { AppPrefs } from '../services/AppPrefs';

/**
 * 直播卡片：封面（16:10）+ 左上角「直播中」标识 + 左下角人气 + 标题 + 主播行。
 * 直播封面比例与视频不同，单独成组件避免视频卡片被条件分支污染。
 */
@Component
export struct LiveCardView {
  @Prop card: LiveCard = emptyLiveCard();
  /** 条目入场特效（V2.2.4 补充）：0 关闭 / 1 淡入上浮 / 2 缩放淡入 */
  @StorageLink(AppPrefs.KEY_ENTRY_ANIM) @Watch('onEntryAnimPref') entryAnim: number = 0;
  @State enterOpacity: number = 1;
  @State enterOffsetY: number = 0;
  @State enterScale: number = 1;
  /** 卡片当前是否在可视区内（进入可视区时重放入场特效） */
  private entryShown: boolean = false;
  /** 已排队的动画首帧等待中，避免重复触发 */
  private entryAnimPending: boolean = false;
  onCardTap: (card: LiveCard) => void = () => {
  };

  aboutToAppear(): void {
    this.applyEntryInitial();
  }

  /** 按当前设置把卡片置为入场初态 */
  private applyEntryInitial(): void {
    if (this.entryAnim === 1) {
      this.enterOpacity = 0;
      this.enterOffsetY = 14;
      this.enterScale = 1;
    } else if (this.entryAnim === 2) {
      this.enterOpacity = 0;
      this.enterOffsetY = 0;
      this.enterScale = 0.94;
    } else {
      this.enterOpacity = 1;
      this.enterOffsetY = 0;
      this.enterScale = 1;
    }
  }

  private startEntryAnim(): void {
    if (this.entryAnim === 0) {
      return;
    }
    if (this.enterOpacity === 1 && this.enterOffsetY === 0 && this.enterScale === 1) {
      return;
    }
    if (this.entryAnimPending) {
      return;
    }
    this.entryAnimPending = true;
    // 先让初态落到帧上，下一帧再补间，否则初值与动画在同一帧会看不到过渡
    setTimeout(() => {
      this.entryAnimPending = false;
      if (this.entryAnim === 0) {
        this.applyEntryInitial();
        return;
      }
      this.getUIContext().animateTo({ duration: 280, curve: Curve.EaseOut }, () => {
        this.enterOpacity = 1;
        this.enterOffsetY = 0;
        this.enterScale = 1;
      });
    }, 16);
  }

  /** 设置变化：重置到新特效初态；卡片当前可见时立即重放 */
  private onEntryAnimPref(): void {
    this.entryAnimPending = false;
    this.applyEntryInitial();
    if (this.entryShown) {
      this.startEntryAnim();
    }
  }

  /** 可视区变化：进入可视区时播放入场特效，离开时复位以便下次重新进入再播 */
  private onEntryVisible(visible: boolean): void {
    if (visible) {
      if (this.entryShown) {
        return;
      }
      this.entryShown = true;
      this.applyEntryInitial();
      this.startEntryAnim();
    } else {
      this.entryShown = false;
    }
  }

  build() {
    Column() {
      // 同 VideoCardView：比例给容器而不是 Image，避免百分比子层把容器压扁
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.card.cover)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(10)
          .alt($r('app.color.bg_field'))
          .draggable(false)

        // 左上角直播中标识
        Row({ space: 3 }) {
          Circle()
            .width(5)
            .height(5)
            .fill($r('app.color.text_on_brand'))
          Text('直播中')
            .fontSize(10)
            .fontColor($r('app.color.text_on_brand'))
        }
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .backgroundColor($r('app.color.brand_primary'))
        .borderRadius(6)
        .margin({ left: 8, top: 8 })

        // 左下角人气
        Column() {
          Blank()
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.flame_fill'))
              .fontSize(11)
              .fontColor([$r('app.color.text_on_media')])
            Text(this.card.onlineText)
              .fontSize(11)
              .fontColor($r('app.color.text_on_media'))
              .maxLines(1)
          }
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor($r('app.color.scrim'))
          .borderRadius(4)
        }
        .width('100%')
        .height('100%')
        .padding(8)
        .alignItems(HorizontalAlign.Start)
        .hitTestBehavior(HitTestMode.Transparent)
      }
      .width('100%')
      .aspectRatio(16 / 10)
      .clip(true)

      Text(this.card.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .lineHeight(20)
        .width('100%')
        .margin({ top: 8 })

      Row({ space: 6 }) {
        if (this.card.face.length > 0) {
          Image(this.card.face)
            .width(18)
            .height(18)
            .borderRadius(9)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
        }
        Text(this.card.uname)
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.card.areaName.length > 0) {
          Text(this.card.areaName)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
        }
      }
      .width('100%')
      .margin({ top: 6 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .margin({ bottom: 16 })
    .alignItems(HorizontalAlign.Start)
    .opacity(this.enterOpacity)
    .translate({ y: this.enterOffsetY })
    .scale({ x: this.enterScale, y: this.enterScale })
    .onVisibleAreaChange([0.0, 0.05], (isExpanding: boolean, currentRatio: number) => {
      if (isExpanding && currentRatio > 0) {
        this.onEntryVisible(true);
      } else if (!isExpanding && currentRatio <= 0.0) {
        this.onEntryVisible(false);
      }
    })
    .onClick(() => {
      this.onCardTap(this.card);
    })
  }
}