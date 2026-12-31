/**
 * 视频统计行（V2.2.2）：播放 / 弹幕 / 投币 一律用「图标 + 数字」表示。
 *
 * 之所以单独抽一个组件：首页卡片、播放页推荐行、播完推荐卡、排行榜、收藏夹、
 * 搜索页……十来处都要展示同样的三元组，各写一遍必然样式漂移。
 * 数字文案由调用方传进来（服务层已经做过 shortCount，如「12.3万」），
 * 这里只负责把「播放 / 弹幕 / 投币」这类后缀去掉，剩下的交给图标表达。
 */
import { statNum } from '../common/Format';

interface StatItem {
  /** 系统符号图标（播放 / 弹幕） */
  symbol: Resource | null;
  /** 应用内图片图标（投币沿用现有 toubi.svg） */
  image: Resource | null;
  text: string;
}

@Component
export struct VideoStats {
  /** 播放量文案（可带「播放」后缀，本组件自动去掉） */
  @Prop play: string = '';
  /** 弹幕数文案（可带后缀） */
  @Prop danmu: string = '';
  /** 投币数文案（可带后缀）；空串则不显示这一项 */
  @Prop coin: string = '';
  /** 图标尺寸 */
  @Prop iconSize: number = 12;
  /** 数字字号 */
  @Prop textSize: number = 11;
  /** 数字与图标颜色 */
  @Prop tint: ResourceColor = '#9499A0';
  /** 相邻两项间距 */
  @Prop gap: number = 8;
  /** 各项内部图标与数字的间距 */
  @Prop inner: number = 3;

  build() {
    Row({ space: this.gap }) {
      ForEach(this.items(), (item: StatItem) => {
        Row({ space: this.inner }) {
          if (item.symbol !== null) {
            SymbolGlyph(item.symbol)
              .fontSize(this.iconSize)
              .fontColor([this.tint])
          } else if (item.image !== null) {
            Image(item.image)
              .width(this.iconSize)
              .height(this.iconSize)
              .objectFit(ImageFit.Contain)
              .fillColor(this.tint)
          }
          Text(item.text)
            .fontSize(this.textSize)
            .fontColor(this.tint)
        }
        .alignItems(VerticalAlign.Center)
      }, (item: StatItem, index: number) => `${index}_${item.text}`)
    }
    .alignItems(VerticalAlign.Center)
  }

  private items(): Array<StatItem> {
    const list: Array<StatItem> = [];
    const play: string = statNum(this.play);
    if (play.length > 0) {
      list.push({ symbol: $r('sys.symbol.play_circle'), image: null, text: play });
    }
    const danmu: string = statNum(this.danmu);
    if (danmu.length > 0) {
      list.push({ symbol: $r('sys.symbol.waveform_bubble'), image: null, text: danmu });
    }
    const coin: string = statNum(this.coin);
    if (coin.length > 0) {
      list.push({ symbol: null, image: $r('app.media.toubi'), text: coin });
    }
    return list;
  }
}
