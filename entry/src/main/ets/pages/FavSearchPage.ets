import { HdsNavDestination } from '@kit.UIDesignKit';
import { pushParamPage } from '../common/AppNav';
import { PAGE_PADDING, TITLE_BAR_HEIGHT, TITLE_ICON_HIT } from '../common/DesignSpec';
import { StateView } from '../components/StateView';
import { LibraryItem, VideoOpenParam } from '../model/BiliModels';
import { LibraryService } from '../services/LibraryService';
import { durationText, pubDateText } from '../common/Format';

/** 列表行封面尺寸（16:9），与收藏夹列表保持一致 */
const ROW_COVER_W: number = 132;
const ROW_COVER_H: number = 74;
const ROW_HEIGHT: number = 94;

/** 输入自动搜索防抖毫秒数 */
const SEARCH_DEBOUNCE_MS: number = 350;

/**
 * 收藏夹内搜索二级页（V2.2.0，路由 name = 'favSearch'）。
 *
 * 从单个收藏夹点放大镜跳到本页（通用页面路由），而不是在夹内展开浮层：
 * - 标题栏自绘：左侧返回、中间靠右搜索栏，去掉「搜索」按钮；
 * - 键入关键词即自动搜索（防抖），回车同样提交；
 * - 服务端 keyword 检索只匹配标题且不分页，一次给全量，所以本页不做上拉翻页；
 * - 下拉刷新重新按当前关键词搜索。
 */
@Component
export struct FavSearchPage {
  pathStack: NavPathStack | undefined = undefined;
  @Prop folderId: number = 0;
  @Prop folderTitle: string = '';
  @Prop folderCount: number = 0;
  /** 状态栏高度（vp） */
  @Prop statusBarH: number = 32;
  @State keyword: string = '';
  @State items: Array<LibraryItem> = [];
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State errorText: string = '';
  /** 是否已触发过搜索：false 显示引导空态，true 才显示结果/无结果 */
  @State searched: boolean = false;
  private scroller: Scroller = new Scroller();
  private searchTimer: number = -1;

  private goBack(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  private openVideo(item: LibraryItem): void {
    if (this.pathStack === undefined) {
      return;
    }
    pushParamPage(this.pathStack, 'video',
      new VideoOpenParam(item.card.bvid, item.card.aid, item.card.cid));
  }

  private onKeywordChanged(value: string): void {
    this.keyword = value;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
    }
    const word: string = value.trim();
    if (word.length === 0) {
      this.items = [];
      this.searched = false;
      this.errorText = '';
      return;
    }
    this.searchTimer = setTimeout(() => {
      this.runSearch();
    }, SEARCH_DEBOUNCE_MS);
  }

  private async runSearch(): Promise<void> {
    const word: string = this.keyword.trim();
    if (word.length === 0) {
      this.items = [];
      this.searched = false;
      return;
    }
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.errorText = '';
    this.searched = true;
    try {
      const page = await LibraryService.favMedias(this.folderId, 1, word, 'mtime');
      this.items = page.items;
      this.scroller.scrollEdge(Edge.Top);
    } catch (err) {
      this.items = [];
      this.errorText = err instanceof Error ? err.message : '搜索失败';
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private metaLine(item: LibraryItem): string {
    const author: string = item.card.author.length > 0 ? item.card.author : '未知 UP';
    const when: string = pubDateText(item.timeTs);
    return when.length > 0 ? `${author} · 收藏于 ${when}` : author;
  }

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
          TextInput({ text: this.keyword, placeholder: `搜索「${this.folderTitle}」里的视频` })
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
              this.onKeywordChanged(value);
            })
            .onSubmit(() => {
              if (this.searchTimer >= 0) {
                clearTimeout(this.searchTimer);
              }
              this.runSearch();
            })
          if (this.keyword.length > 0) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(16)
              .fontColor([$r('app.color.text_tertiary')])
              .onClick(() => {
                this.onKeywordChanged('');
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
    }
    .width('100%')
    .height(TITLE_BAR_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  itemRow(item: LibraryItem) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Bottom }) {
        Image(item.card.cover)
          .width(ROW_COVER_W)
          .height(ROW_COVER_H)
          .objectFit(ImageFit.Cover)
          .borderRadius(7)
          .alt($r('app.color.bg_field'))
          .draggable(false)

        if (item.card.duration > 0) {
          Row() {
            Blank()
            Text(durationText(item.card.duration))
              .fontSize(10)
              .fontColor($r('app.color.text_on_media'))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.scrim'))
              .borderRadius(3)
          }
          .width('100%')
          .padding({ right: 4, bottom: 4 })
        }
      }
      .width(ROW_COVER_W)
      .height(ROW_COVER_H)
      .clip(true)

      Column({ space: 4 }) {
        Text(item.card.title.length > 0 ? item.card.title : '已失效的视频')
          .width('100%')
          .fontSize(14)
          .lineHeight(19)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Row({ space: 4 }) {
          if (item.card.vertical) {
            Text('竖屏')
              .fontSize(9)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.brand_tint'))
              .borderRadius(3)
          }
          Text(this.metaLine(item))
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(ROW_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.openVideo(item);
    })
  }

  @Builder
  resultList() {
    List({ scroller: this.scroller }) {
      ListItem() {
        Row() {
          Text(this.searched && !this.loading
            ? `找到 ${this.items.length} 条`
            : ' ')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
          Blank()
        }
        .width('100%')
        .padding({ top: 6, bottom: 2, left: PAGE_PADDING, right: PAGE_PADDING })
      }

      ForEach(this.items, (item: LibraryItem, index: number) => {
        ListItem() {
          this.itemRow(item)
        }
      }, (item: LibraryItem, index: number) => `fs_${index}_${item.card.bvid}_${item.card.aid}`)

      ListItem() {
        Row()
          .width('100%')
          .height(48)
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  body() {
    if (!this.searched && !this.loading) {
      Column({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(34)
          .fontColor([$r('app.color.text_tertiary')])
        Text(`在「${this.folderTitle}」里搜索`)
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
        Text('键入关键词自动搜索，下拉刷新结果')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ bottom: 80 })
    } else if (this.loading && this.items.length === 0) {
      StateView({ kind: 'loading', message: '搜索中' })
        .height('100%')
    } else if (this.errorText.length > 0 && this.items.length === 0) {
      StateView({
        kind: 'error',
        message: this.errorText,
        hint: '检查网络后重试',
        onRetry: () => {
          this.runSearch();
        }
      })
        .height('100%')
    } else if (this.items.length === 0) {
      StateView({ kind: 'empty', message: '没有匹配的视频', hint: '换个关键词试试' })
        .height('100%')
    } else {
      this.resultList()
    }
  }

  build() {
    HdsNavDestination() {
      Column() {
        Row()
          .width('100%')
          .height(this.statusBarH)
        this.searchBar()
        Refresh({ refreshing: $$this.refreshing }) {
          Stack() {
            this.body()
          }
          .width('100%')
          .height('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .onRefreshing(() => {
          if (this.keyword.trim().length === 0) {
            this.refreshing = false;
            return;
          }
          this.refreshing = true;
          this.runSearch();
        })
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
