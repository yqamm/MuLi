import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { DynamicCard } from '../model/BiliModels';
import { CommentPicture } from '../services/CommentService';
import { CommentImageViewer } from '../components/CommentImageViewer';
import { shortCount } from '../common/Format';
import { DynamicService } from '../services/DynamicService';
import { BiliCookie } from '../services/BiliHttp';
import { AppPrefs } from '../services/AppPrefs';

/**
 * 动态详情页参数（V2.2.6）：把动态卡片整体带进二级页。
 *
 * 详情页直接复用列表里的 DynamicCard（不再二次请求详情接口），
 * 因此从动态流点进来无需等待、也不会出现「列表有、详情空」的错位。
 */
export class DynamicDetailParam {
  card: DynamicCard | null = null;

  constructor(card: DynamicCard | null = null) {
    this.card = card;
  }
}

/**
 * 图文 / 文字动态详情页（V2.2.6，需求 1.1）。
 *
 * 布局与评论区图文一致：作者行 → 正文 → 图片区（九宫格样式，点击进全屏预览）→
 * 互动统计行。全屏预览直接套用 CommentImageViewer：左右滑动翻页、点击关闭、
 * 右上角分享 / 下载、左上角页码，与评论区图片完全同款。
 */
@Component
export struct DynamicDetailPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  card: DynamicCard | null = null;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State liked: boolean = false;
  @State likeCount: number = 0;
  @State liking: boolean = false;
  /** 全屏预览状态（与播放页评论区同一套 CommentImageViewer） */
  @State viewerVisible: boolean = false;
  @State viewerIndex: number = 0;
  @State viewerImages: Array<CommentPicture> = [];
  @StorageLink(AppPrefs.KEY_SHOW_IP) showIpLocation: boolean = true;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    if (this.card !== null) {
      this.liked = this.card.liked;
      this.likeCount = this.card.likeCount;
    }
  }

  private cardPictures(): Array<CommentPicture> {
    const out: Array<CommentPicture> = [];
    if (this.card === null) {
      return out;
    }
    for (let i = 0; i < this.card.pics.length; i++) {
      const pic: CommentPicture = new CommentPicture();
      pic.url = this.card.pics[i];
      out.push(pic);
    }
    return out;
  }

  /** 点第 index 张图：把整组图交给全屏预览，从该张开始左右滑 */
  private openPictureViewer(index: number): void {
    const list: Array<CommentPicture> = this.cardPictures();
    if (list.length === 0) {
      return;
    }
    this.viewerImages = list;
    this.viewerIndex = index;
    this.viewerVisible = true;
  }

  private closePictureViewer(): void {
    this.viewerVisible = false;
  }

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
  }

  private async toggleLike(): Promise<void> {
    if (this.card === null || this.liking) {
      return;
    }
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再点赞');
      return;
    }
    const target: boolean = !this.liked;
    this.liking = true;
    this.liked = target;
    this.likeCount = Math.max(0, this.likeCount + (target ? 1 : -1));
    try {
      await DynamicService.setLike(this.card.id, target);
    } catch (err) {
      this.liked = !target;
      this.likeCount = Math.max(0, this.likeCount + (target ? -1 : 1));
      this.toast(err instanceof Error ? err.message : '点赞失败');
    } finally {
      this.liking = false;
    }
  }

  private likeText(): string {
    if (this.likeCount > 0) {
      return shortCount(this.likeCount);
    }
    return this.card !== null ? this.card.likeText : '0';
  }

  private countText(count: number, formatted: string): string {
    if (count > 0) {
      return shortCount(count);
    }
    return formatted.length > 0 ? formatted : '0';
  }

  @Builder
  authorRow() {
    Row({ space: 10 }) {
      if (this.card !== null && this.card.authorFace.length > 0) {
        Image(this.card.authorFace)
          .width(40)
          .height(40)
          .borderRadius(20)
          .objectFit(ImageFit.Cover)
          .alt($r('app.color.bg_field'))
          .draggable(false)
      } else {
        Circle()
          .width(40)
          .height(40)
          .fill($r('app.color.bg_field'))
      }
      Column({ space: 3 }) {
        Text(this.card !== null ? this.card.authorName : '')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 6 }) {
          Text(this.card !== null ? this.card.pubText : '')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
          if (this.showIpLocation && this.card !== null && this.card.pubLocation.length > 0) {
            Text(this.card.pubLocation)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(1)
          }
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  /** 图片区：与动态卡片同款九宫格（单图 62% 宽、多图 31% 宽），点击进全屏预览 */
  @Builder
  pictureGrid() {
    if (this.card !== null && this.card.pics.length > 0) {
      if (this.card.pics.length === 1) {
        Image(this.card.pics[0])
          .width('62%')
          .aspectRatio(4 / 3)
          .objectFit(ImageFit.Cover)
          .borderRadius(8)
          .alt($r('app.color.bg_field'))
          .draggable(false)
          .margin({ top: 10 })
          .onClick(() => {
            this.openPictureViewer(0);
          })
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.card.pics, (url: string, index: number) => {
            Image(url)
              .width('31%')
              .aspectRatio(1)
              .objectFit(ImageFit.Cover)
              .borderRadius(8)
              .alt($r('app.color.bg_field'))
              .draggable(false)
              .margin({ right: '3.5%', top: 8 })
              .onClick(() => {
                this.openPictureViewer(index);
              })
          }, (url: string, index: number) => `${index}-${url}`)
        }
        .width('100%')
        .margin({ top: 2 })
      }
    }
  }

  @Builder
  actionRow() {
    Row() {
      this.actionButton(
        $r('sys.symbol.hand_thumbsup'),
        this.likeText(),
        this.liked ? $r('app.color.brand_primary') : $r('app.color.text_secondary'),
        () => {
          this.toggleLike();
        })
      Blank()
      this.actionButton($r('sys.symbol.ellipsis_message'),
        this.card !== null ? this.countText(this.card.commentCount, this.card.commentText) : '0',
        $r('app.color.text_secondary'), () => {
          this.toast('评论功能待接入');
        })
      Blank()
      this.actionButton($r('sys.symbol.arrowshape_turn_up_right'),
        this.card !== null ? this.countText(this.card.forwardCount, this.card.forwardText) : '0',
        $r('app.color.text_secondary'), () => {
          this.toast('转发功能待接入');
        })
    }
    .width('100%')
    .margin({ top: 14 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  actionButton(icon: Resource, text: string, color: Resource, action: () => void) {
    Row({ space: 4 }) {
      SymbolGlyph(icon)
        .fontSize(15)
        .fontColor([color])
      Text(text)
        .fontSize(12)
        .fontColor(color)
        .maxLines(1)
    }
    .height(32)
    .padding({ left: 6, right: 6 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      action();
    })
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Scroll(this.scroller) {
          Column({ space: 0 }) {
            Row()
              .width('100%')
              .height(64 + this.statusBarH)

            Column({ space: 0 }) {
              this.authorRow()

              Text(this.card !== null ? this.card.text : '')
                .width('100%')
                .fontSize(15)
                .lineHeight(23)
                .fontColor($r('app.color.text_primary'))
                .margin({ top: 12 })
                .copyOption(CopyOptions.LocalDevice)

              this.pictureGrid()

              this.actionRow()
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Top)

        if (this.viewerVisible) {
          CommentImageViewer({
            images: this.viewerImages,
            startIndex: this.viewerIndex,
            topInset: 0,
            onClose: () => {
              this.closePictureViewer();
            }
          })
        }
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: '动态详情' }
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
