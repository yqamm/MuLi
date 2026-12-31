import { HdsNavDestination } from '@kit.UIDesignKit';
import { pushParamPage } from '../common/AppNav';
import { PAGE_PADDING, TITLE_BAR_HEIGHT, TITLE_ICON_HIT, TITLE_ICON_SIZE } from '../common/DesignSpec';
import { ListFooter, StateView } from '../components/StateView';
import { VideoCardView } from '../components/VideoCardView';
import { SpaceArchivePage, SpaceCollectionParam, VideoCard, VideoOpenParam } from '../model/BiliModels';
import { SpaceService } from '../services/SpaceService';

/** 合集 / 系列内视频每页条数 */
const COLLECTION_PAGE_SIZE: number = 30;

/**
 * 合集 / 系列视频列表页（V2.2.5，路由 name = 'spaceCollection'）。
 *
 * 从 UP 主主页「合集」或「系列」页签点条目进来：
 * - 合集走 `/x/polymer/web-space/seasons_archives_list`（sort_reverse 控制正序）；
 * - 系列走 `/x/series/archives`（sort 控制正序）；
 * - 行样式复用推荐流卡片（VideoCardView），点进播放页；
 * - 标题栏右侧一个排序按钮，切换正序 / 倒序后重新拉第一页。
 */
@Component
export struct SpaceCollectionPage {
  pathStack: NavPathStack | undefined = undefined;
  /** 路由参数：mid / kind('season'|'series') / id / 标题 / 封面 / 总数 */
  param: SpaceCollectionParam = new SpaceCollectionParam(0, 'season', 0, '');
  /** 状态栏高度（vp） */
  @Prop statusBarH: number = 32;
  @State cards: Array<VideoCard> = [];
  @State loading: boolean = false;
  @State error: string = '';
  @State hasMore: boolean = false;
  @State total: number = 0;
  @State ascending: boolean = false;
  private page: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.total = this.param.total;
    this.load(true);
  }

  private goBack(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  private openVideo(card: VideoCard): void {
    if (this.pathStack === undefined || card.bvid.length === 0) {
      return;
    }
    pushParamPage(this.pathStack, 'video', new VideoOpenParam(card.bvid, card.aid, 0));
  }

  private toggleSort(): void {
    if (this.loading) {
      return;
    }
    this.ascending = !this.ascending;
    this.page = 0;
    this.cards = [];
    this.hasMore = false;
    this.load(true);
  }

  private async load(reset: boolean): Promise<void> {
    if (this.loading) {
      return;
    }
    if (!reset && !this.hasMore) {
      return;
    }
    if (this.param.mid <= 0 || this.param.id <= 0) {
      this.error = '合集信息不完整';
      return;
    }
    this.loading = true;
    this.error = '';
    const nextPage: number = reset ? 1 : this.page + 1;
    try {
      let result: SpaceArchivePage;
      if (this.param.kind === 'series') {
        result = await SpaceService.seriesArchives(this.param.mid, this.param.id, nextPage,
          COLLECTION_PAGE_SIZE, this.ascending ? 'asc' : 'desc');
      } else {
        result = await SpaceService.seasonArchives(this.param.mid, this.param.id, nextPage,
          COLLECTION_PAGE_SIZE, this.ascending);
      }
      this.page = nextPage;
      this.total = result.total > 0 ? result.total : this.total;
      this.hasMore = result.hasMore;
      this.cards = reset ? result.cards : this.cards.concat(result.cards);
    } catch (err) {
      this.error = err instanceof Error ? err.message : '合集视频加载失败';
    } finally {
      this.loading = false;
    }
  }

  private titleText(): string {
    const name: string = this.param.title.length > 0 ? this.param.title : '合集';
    return this.total > 0 ? `${name}（${this.total}）` : name;
  }

  @Builder
  titleRow() {
    Row({ space: 8 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(TITLE_ICON_SIZE - 3)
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

      Text(this.titleText())
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      Row({ space: 3 }) {
        SymbolGlyph(this.ascending ? $r('sys.symbol.arrow_up') : $r('sys.symbol.arrow_down'))
          .fontSize(16)
          .fontColor([$r('app.color.text_secondary')])
        Text(this.ascending ? '正序' : '倒序')
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      .height(TITLE_ICON_HIT)
      .padding({ left: 8, right: 8 })
      .borderRadius(TITLE_ICON_HIT / 2)
      .onClick(() => {
        this.toggleSort();
      })
      .accessibilityText('切换排序')
    }
    .width('100%')
    .height(TITLE_BAR_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  listBody() {
    if (this.loading && this.cards.length === 0) {
      StateView({ kind: 'loading', message: '正在加载合集视频' })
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
      StateView({ kind: 'empty', message: '这个合集里还没有视频', hint: '换个合集看看' })
        .layoutWeight(1)
    } else {
      List({ scroller: this.scroller }) {
        ForEach(this.cards, (card: VideoCard) => {
          ListItem() {
            VideoCardView({
              card: card,
              onCardTap: (tapped: VideoCard) => {
                this.openVideo(tapped);
              },
              onMoreTap: (tapped: VideoCard) => {
                this.openVideo(tapped);
              }
            })
          }
        }, (card: VideoCard) => `${card.bvid}_${card.aid}`)

        if (this.hasMore || this.loading) {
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

  build() {
    HdsNavDestination() {
      Column() {
        Row()
          .width('100%')
          .height(this.statusBarH)
        this.titleRow()
        this.listBody()
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_page'))
      .alignItems(HorizontalAlign.Start)
    }
    .hideTitleBar(true)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .backgroundColor($r('app.color.bg_page'))
  }
}
