import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { BlacklistService, BlacklistPage as BlacklistFeed, BlacklistUser } from '../services/BlacklistService';

/**
 * 黑名单管理页（V2.2.4 补充 P1-8），入口：辅助功能 → 视频推荐流下的「黑名单管理」。
 * 支持分页查看已拉黑用户与取消拉黑（二次确认）。
 */
@Component
export struct BlacklistPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State items: Array<BlacklistUser> = [];
  @State total: number = 0;
  @State loading: boolean = false;
  @State loaded: boolean = false;
  @State hasMore: boolean = true;
  @State pendingMid: number = 0;
  private page: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.reload();
  }

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
  }

  private async reload(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const feed: BlacklistFeed = await BlacklistService.list(1);
      this.items = feed.items;
      this.total = feed.total;
      this.page = 1;
      this.hasMore = feed.items.length >= BlacklistService.PAGE_SIZE && feed.items.length < feed.total;
      this.loaded = true;
    } catch (err) {
      this.toast(String(err instanceof Error ? err.message : err));
      this.loaded = true;
    }
    this.loading = false;
  }

  private async loadMore(): Promise<void> {
    if (this.loading || !this.hasMore) {
      return;
    }
    this.loading = true;
    try {
      const feed: BlacklistFeed = await BlacklistService.list(this.page + 1);
      this.items = this.items.concat(feed.items);
      this.total = feed.total;
      this.page++;
      this.hasMore = feed.items.length >= BlacklistService.PAGE_SIZE && this.items.length < feed.total;
    } catch (err) {
      this.toast(String(err instanceof Error ? err.message : err));
    }
    this.loading = false;
  }

  private confirmUnblock(user: BlacklistUser): void {
    this.getUIContext().showAlertDialog({
      title: '取消拉黑',
      message: `确定将「${user.uname}」移出黑名单吗？`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '取消拉黑',
        fontColor: $r('app.color.brand_primary'),
        action: () => {
          this.doUnblock(user);
        }
      }
    });
  }

  private async doUnblock(user: BlacklistUser): Promise<void> {
    try {
      await BlacklistService.unblock(user.mid);
      const next: Array<BlacklistUser> = [];
      for (let i = 0; i < this.items.length; i++) {
        if (this.items[i].mid !== user.mid) {
          next.push(this.items[i]);
        }
      }
      this.items = next;
      this.total = Math.max(0, this.total - 1);
      this.toast(`已将「${user.uname}」移出黑名单`);
    } catch (err) {
      this.toast(String(err instanceof Error ? err.message : err));
    }
  }

  @Builder
  userRow(user: BlacklistUser) {
    Row({ space: 12 }) {
      if (user.face.length > 0) {
        Image(user.face)
          .width(42)
          .height(42)
          .borderRadius(21)
          .objectFit(ImageFit.Cover)
          .backgroundColor($r('app.color.bg_field'))
      } else {
        Text(user.uname.length > 0 ? user.uname.charAt(0) : '?')
          .width(42)
          .height(42)
          .borderRadius(21)
          .textAlign(TextAlign.Center)
          .fontSize(16)
          .fontColor($r('app.color.text_secondary'))
          .backgroundColor($r('app.color.bg_field'))
      }

      Column({ space: 2 }) {
        Text(user.uname)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`UID ${user.mid}`)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text('取消拉黑')
        .fontSize(13)
        .fontColor($r('app.color.brand_primary'))
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.brand_tint'))
        .borderRadius(14)
        .onClick(() => {
          this.confirmUnblock(user);
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column() {
          Row()
            .width('100%')
            .height(64 + this.statusBarH)

          Row() {
            Text(`黑名单用户（${this.total}）`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_tertiary'))
            Blank()
          }
          .width('100%')
          .padding({ left: PAGE_PADDING + 4, top: 18, bottom: 6 })

          if (this.loaded && this.items.length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
                .fontSize(40)
                .fontColor([$r('app.color.text_tertiary')])
              Text('还没有拉黑任何用户')
                .fontSize(14)
                .fontColor($r('app.color.text_secondary'))
              Text('在个人空间或视频页长按头像可拉黑')
                .fontSize(11)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .padding({ top: 60, bottom: 60 })
            .alignItems(HorizontalAlign.Center)
          }

          if (this.items.length > 0) {
            Column() {
              ForEach(this.items, (user: BlacklistUser, index: number) => {
                Column() {
                  this.userRow(user)
                  if (index < this.items.length - 1) {
                    Divider()
                      .color($r('app.color.divider'))
                      .strokeWidth(0.5)
                      .margin({ left: 68 })
                  }
                }
                .width('100%')
              }, (user: BlacklistUser) => `${user.mid}`)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(CARD_RADIUS)
          }

          if (this.loading) {
            Text('加载中…')
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .padding({ top: 16, bottom: 16 })
              .width('100%')
              .textAlign(TextAlign.Center)
          } else if (this.hasMore) {
            Text('点击加载更多')
              .fontSize(13)
              .fontColor($r('app.color.brand_primary'))
              .padding({ top: 14, bottom: 14 })
              .width('100%')
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.loadMore();
              })
          } else if (this.items.length > 0) {
            Text('没有更多了')
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .padding({ top: 16, bottom: 16 })
              .width('100%')
              .textAlign(TextAlign.Center)
          }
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
        title: { mainTitle: '黑名单管理' }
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
