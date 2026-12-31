import { HdsNavDestination } from '@kit.UIDesignKit';
import { pushParamPage } from '../common/AppNav';
import { PAGE_PADDING, TITLE_BAR_HEIGHT, TITLE_ICON_HIT } from '../common/DesignSpec';
import { ListFooter, StateView } from '../components/StateView';
import { VideoStats } from '../components/VideoStats';
import { VideoCard, VideoOpenParam } from '../model/BiliModels';
import { SpaceService } from '../services/SpaceService';

/** 二级搜索每页条数 */
const SEARCH_PAGE_SIZE: number = 20;

/**
 * UP 主主页二级搜索页（V2.1.7，路由 name = 'userSearch'）。
 *
 * 参考 Pilinara 的 memberSearch：**只在这个 UP 主的投稿里搜**，没有热搜 / 历史 / 联想，
 * 输入框 + 搜索按钮提交后才发请求。作用域只有 mid，昵称仅用于提示文案。
 */
@Component
export struct UserSearchPage {
  pathStack: NavPathStack | undefined = undefined;
  @Prop mid: number = 0;
  @Prop userName: string = '';
  /** 状态栏高度（vp） */
  @Prop statusBarH: number = 32;
  @State keyword: string = '';
  @State cards: Array<VideoCard> = [];
  @State loading: boolean = false;
  @State error: string = '';
  @State searched: boolean = false;
  @State hasMore: boolean = false;
  @State total: number = 0;
  private page: number = 0;
  private scroller: Scroller = new Scroller();

  private goBack(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  private openVideo(card: VideoCard): void {
    pushParamPage(this.pathStack, 'video', new VideoOpenParam(card.bvid, card.aid, 0));
  }

  private submit(): void {
    const kw: string = this.keyword.trim();
    if (kw.length === 0) {
      return;
    }
    this.page = 0;
    this.cards = [];
    this.total = 0;
    this.hasMore = false;
    this.error = '';
    this.searched = true;
    this.load(true);
  }

  private async load(reset: boolean): Promise<void> {
    if (this.loading) {
      return;
    }
    if (!reset && !this.hasMore) {
      return;
    }
    const kw: string = this.keyword.trim();
    if (kw.length === 0) {
      return;
    }
    this.loading = true;
    this.error = '';
    const nextPage: number = reset ? 1 : this.page + 1;
    try {
      const result = await SpaceService.searchArchives(this.mid, kw, nextPage, SEARCH_PAGE_SIZE);
      this.page = nextPage;
      this.total = result.total;
      this.hasMore = result.hasMore;
      this.cards = reset ? result.cards : this.cards.concat(result.cards);
    } catch (err) {
      this.error = err instanceof Error ? err.message : '搜索失败';
    } finally {
      this.loading = false;
    }
  }

  /** 搜索栏：返回 + 全宽输入框（内嵌清空）+ 搜索按钮，和全局搜索页同一套规格 */
  @Builder
  searchBar() {
    Row({ space: 8 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(21)
          .fontColor([$r('app.color.text_primary')])
      }
      .width(TITLE_ICON_HIT)
      .height(TITLE_ICON_HIT)
      .justifyContent(FlexAlign.Center)
      .borderRadius(TITLE_ICON_HIT / 2)
      .onClick(() => {
        this.goBack();
      })
      .accessibilityText('返回')

      Stack({ alignContent: Alignment.Start }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(16)
            .fontColor([$r('app.color.text_tertiary')])
          TextInput({ text: this.keyword, placeholder: `搜索「${this.userName}」的视频` })
            .layoutWeight(1)
            .height(36)
            .padding(0)
            .backgroundColor(Color.Transparent)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .enterKeyType(EnterKeyType.Search)
            .defaultFocus(true)
            .onChange((value: string) => {
              this.keyword = value;
            })
            .onSubmit(() => {
              this.submit();
            })
          if (this.keyword.length > 0) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(16)
              .fontColor([$r('app.color.text_tertiary')])
              .onClick(() => {
                this.keyword = '';
              })
              .accessibilityText('清空')
          }
        }
        .width('100%')
        .height(36)
        .padding({ left: 12, right: 12 })
        .backgroundColor($r('app.color.bg_field'))
        .borderRadius(18)
      }
      .layoutWeight(1)

      Text('搜索')
        .fontSize(15)
        .fontColor($r('app.color.brand_primary'))
        .padding({ left: 6, right: 2, top: 8, bottom: 8 })
        .onClick(() => {
          this.submit();
        })
    }
    .width('100%')
    .height(TITLE_BAR_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
  }

  /** 结果行：16:9 封面 + 两行标题 + 播放/弹幕，点进播放页 */
  @Builder
  videoRow(card: VideoCard) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(card.cover)
          .width(148)
          .height(83)
          .objectFit(ImageFit.Cover)
          .borderRadius(8)
        if (card.duration > 0) {
          Text(this.durationText(card.duration))
            .fontSize(10)
            .fontColor(Color.White)
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .backgroundColor('#99000000')
            .borderRadius(3)
            .margin({ right: 4, bottom: 4 })
        }
      }

      Column({ space: 6 }) {
        Text(card.title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(card.author.length > 0 ? card.author : this.userName)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        VideoStats({
          play: card.viewText,
          danmu: card.danmuText,
          coin: card.coinText ?? '',
          iconSize: 10,
          textSize: 11,
          tint: $r('app.color.text_tertiary'),
          gap: 6
        })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Top)
    .onClick(() => {
      this.openVideo(card);
    })
  }

  private durationText(seconds: number): string {
    const total: number = Math.floor(seconds);
    const m: number = Math.floor(total / 60);
    const s: number = total % 60;
    return `${m}:${s < 10 ? '0' : ''}${s}`;
  }

  build() {
    HdsNavDestination() {
      Column() {
        Row()
          .width('100%')
          .height(this.statusBarH)
        this.searchBar()

        if (!this.searched) {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(34)
              .fontColor([$r('app.color.text_tertiary')])
            Text(`搜索「${this.userName}」的视频`)
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ bottom: 80 })
        } else if (this.loading && this.cards.length === 0) {
          StateView({ kind: 'loading', message: '搜索中' })
            .layoutWeight(1)
        } else if (this.error.length > 0 && this.cards.length === 0) {
          StateView({
            kind: 'error',
            message: this.error,
            hint: '检查网络后重试',
            onRetry: () => {
              this.load(true);
            }
          })
            .layoutWeight(1)
        } else if (this.cards.length === 0) {
          StateView({ kind: 'empty', message: '没有搜到相关视频', hint: '换个关键词试试' })
            .layoutWeight(1)
        } else {
          List({ scroller: this.scroller }) {
            ListItem() {
              Row() {
                Text(`共 ${this.total} 个视频`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_tertiary'))
                Blank()
              }
              .width('100%')
              .padding({ top: 6, bottom: 2 })
            }

            ForEach(this.cards, (card: VideoCard, index: number) => {
              ListItem() {
                this.videoRow(card)
              }
            }, (card: VideoCard, index: number) => `us_${card.bvid}_${index}`)

            if (this.hasMore) {
              ListItem() {
                ListFooter({ text: this.loading ? '加载中' : '上拉加载更多' })
              }
              .onAppear(() => {
                this.load(false);
              })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onReachEnd(() => {
            this.load(false);
          })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_page'))
      .alignItems(HorizontalAlign.Start)
    }
    .hideTitleBar(true)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
    .backgroundColor($r('app.color.bg_page'))
  }
}
