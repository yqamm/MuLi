import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { pushParamPage } from '../common/AppNav';
import { MaterialScope } from '../common/Materials';
import { PAGE_PADDING } from '../common/DesignSpec';
import { pubTimeText } from '../common/Format';
import {
  MSG_KIND_LIKE, MSG_KIND_REPLY, MSG_KIND_SYS, MsgFeedPage as MsgPageData, MsgItem, msgKindTitle
} from '../model/MsgModels';
import { MessageService } from '../services/MessageService';
import { AuthService } from '../services/AuthService';
import { VideoService } from '../services/VideoService';
import { VideoDetail, VideoOpenParam } from '../model/BiliModels';
import { StateView } from '../components/StateView';

/** 行内头像直径 / 点赞消息右侧缩略图尺寸 / 左滑删除按钮宽度 */
const ROW_AVATAR: number = 40;
const ROW_COVER_W: number = 68;
const ROW_COVER_H: number = 42;
const SWIPE_ACTION_W: number = 68;

/**
 * 消息列表（二级路由 name = 'msgfeed'，V2.1.4）。
 *
 * 一个页面承载四类消息，靠入参 kind 区分：
 * - reply / at：某人在你的内容下回复 / 提到了你；
 * - like：谁赞了你的评论 / 视频（一次可能多人，头像拼小墙）；
 * - sys：系统通知（无头像，标题 + 正文）。
 *
 * 交互与 PiliNara 的消息页保持一致：
 * - 下拉刷新、滚到底自动续页（游标分页：回复 / @ / 赞用 id + 时间，系统通知用 cursor）；
 * - 左滑删除回复 / @ / 赞（调 /x/msgfeed/del，tp 取值与网页端一致；系统通知不支持）；
 * - 点行打开对应内容：视频类先拿 aid 换 bvid，再进播放页，其余类型明确提示暂不支持。
 */
@Component
export struct MsgFeedPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  /** 四类之一：reply / at / like / sys */
  kind: string = MSG_KIND_REPLY;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State items: Array<MsgItem> = [];
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State loadingMore: boolean = false;
  @State errorText: string = '';
  @State hasMore: boolean = false;
  @State loggedIn: boolean = false;
  /** 右上角「更多」菜单（一键已读 / 一键清空）是否展开 */
  @State menuVisible: boolean = false;
  /** 批量操作进行中：两个动作都加锁，避免连点重复请求 */
  @State busy: boolean = false;
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  private cursorId: number = 0;
  private cursorTime: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.loggedIn = AuthService.isLogin();
    this.loadFirst();
  }

  private onLoginTick(): void {
    this.loggedIn = AuthService.isLogin();
    if (this.loggedIn && this.items.length === 0) {
      this.loadFirst();
    }
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      console.warn(`MuLiMessage toast failed: ${String(err)}`);
    }
  }

  private async loadFirst(): Promise<void> {
    this.loggedIn = AuthService.isLogin();
    if (!this.loggedIn) {
      this.loading = false;
      this.refreshing = false;
      return;
    }
    this.loading = this.items.length === 0;
    this.errorText = '';
    try {
      const page: MsgPageData = await MessageService.loadFeed(this.kind, 0, 0);
      this.items = page.items;
      this.cursorId = page.cursorId;
      this.cursorTime = page.cursorTime;
      this.hasMore = page.hasMore;
      // 打开列表即视为已读：本地先把这一类的角标清掉，再从服务端取一次真实值
      MessageService.clearLocal(this.kind);
      MessageService.loadUnread().catch((err: Error) => {
        console.warn(`MuLiMessage unread refresh failed: ${String(err)}`);
      });
    } catch (err) {
      this.errorText = err instanceof Error ? err.message : '消息加载失败';
    } finally {
      this.loading = false;
      this.refreshing = false;
    }
  }

  private async loadMore(): Promise<void> {
    if (!this.hasMore || this.loading || this.loadingMore) {
      return;
    }
    this.loadingMore = true;
    try {
      const page: MsgPageData = await MessageService.loadFeed(
        this.kind, this.cursorId, this.cursorTime);
      const merged: Array<MsgItem> = this.items.slice();
      for (let i = 0; i < page.items.length; i++) {
        merged.push(page.items[i]);
      }
      this.items = merged;
      this.cursorId = page.cursorId;
      this.cursorTime = page.cursorTime;
      this.hasMore = page.hasMore;
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加载更多失败');
    } finally {
      this.loadingMore = false;
    }
  }

  // ---------------- 交互 ----------------

  private async doRemove(item: MsgItem): Promise<void> {
    try {
      await MessageService.remove(item.kind, item.id);
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '删除失败');
      return;
    }
    const rest: Array<MsgItem> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].id !== item.id) {
        rest.push(this.items[i]);
      }
    }
    this.items = rest;
    this.toast('已删除');
  }

  /**
   * 打开消息指向的内容。
   * 消息里只给了 aid（bilibili://video/123），播放页要 bvid / cid，
   * 所以先用 aid 换一次详情再入栈；换不到就明确提示，不硬跳到一个空白播放页。
   *
   * V2.1.4：顺带把「是哪条评论」带过去 —— 回复我的定位到那条回复所在的楼，
   * 收到的赞定位到被赞的那条评论，播放页会自动切到评论区、滚到它并高亮。
   */
  private async openItem(item: MsgItem): Promise<void> {
    console.info(`MuLiMsg open kind=${item.kind} aid=${item.aid} rpid=${item.locateRpid()} alt=${item.locateAltRpid()} sub=${item.locateSubRpid()}`);
    if (item.aid <= 0) {
      this.toast(item.kind === MSG_KIND_SYS ? '系统通知暂不支持直接打开' : '该消息指向的内容暂不支持直接打开');
      return;
    }
    try {
      const detail: VideoDetail = await VideoService.detail('', item.aid);
      if (detail.bvid.length === 0) {
        this.toast('视频信息获取失败');
        return;
      }
      const param: VideoOpenParam = new VideoOpenParam(detail.bvid, detail.aid, detail.cid);
      param.focusRpid = item.locateRpid();
      param.focusSubRpid = item.locateSubRpid();
      param.focusAltRpid = item.locateAltRpid();
      pushParamPage(this.pathStack, 'video', param);
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '打开视频失败');
    }
  }

  // ---------------- 批量操作（右上角更多） ----------------

  /** 一键已读：四类各拉一页 + 系统通知游标推进，最后把未读数刷新掉 */
  private async doMarkRead(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.menuVisible = false;
    this.busy = true;
    try {
      await MessageService.markAllRead();
      this.toast('已全部标为已读');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '标记已读失败');
    } finally {
      this.busy = false;
    }
  }

  /** 一键清空：先确认，再逐页删除当前这一类的消息 */
  private confirmClear(): void {
    if (this.kind === MSG_KIND_SYS) {
      this.menuVisible = false;
      this.toast('系统通知暂不支持一键清空');
      return;
    }
    this.menuVisible = false;
    this.getUIContext().showAlertDialog({
      title: `清空${msgKindTitle(this.kind)}`,
      message: '清空后这些通知不再出现在列表里（不影响原视频下的评论）。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清空',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.doClear();
        }
      }
    });
  }

  private async doClear(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const removed: number = await MessageService.clearFeed(this.kind);
      this.items = [];
      this.cursorId = 0;
      this.cursorTime = 0;
      this.hasMore = false;
      await this.loadFirst();
      this.toast(removed > 0 ? `已清空 ${removed} 条` : '没有可清空的消息');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '清空失败');
    } finally {
      this.busy = false;
    }
  }

  private openLogin(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pushPathByName('login', '');
    }
  }

  // ---------------- 渲染 ----------------

  @Builder
  avatar(userFace: string) {
    Stack() {
      if (userFace.length > 0) {
        Image(userFace)
          .width(ROW_AVATAR)
          .height(ROW_AVATAR)
          .objectFit(ImageFit.Cover)
          .alt($r('app.color.bg_field'))
          .draggable(false)
      } else {
        SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
          .fontSize(26)
          .fontColor([$r('app.color.text_tertiary')])
      }
    }
    .width(ROW_AVATAR)
    .height(ROW_AVATAR)
    .borderRadius(ROW_AVATAR / 2)
    .backgroundColor($r('app.color.bg_field'))
    .clip(true)
  }

  /** 时间行：普通消息用相对时间，系统通知直接用接口给的时间文本 */
  private timeOf(item: MsgItem): string {
    return item.timeText.length > 0 ? item.timeText : pubTimeText(item.time);
  }

  /** 回复 / @ 行 */
  @Builder
  talkRow(item: MsgItem) {
    Row({ space: 10 }) {
      this.avatar(item.userFace)
      Column({ space: 4 }) {
        Text() {
          Span(item.userName.length > 0 ? item.userName : '有人')
            .fontColor($r('app.color.brand_primary'))
          Span(` ${item.action}`)
            .fontColor($r('app.color.text_secondary'))
        }
        .fontSize(13)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

        Text(item.content)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .lineHeight(20)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (item.quote.length > 0) {
          Row({ space: 6 }) {
            Row()
              .width(2)
              .height(14)
              .backgroundColor($r('app.color.text_tertiary'))
              .borderRadius(1)
            Text(item.quote)
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }

        Text(this.timeOf(item))
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 14, right: PAGE_PADDING, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Top)
  }

  /** 收到的赞行：左侧头像（可多人）+ 右侧内容缩略图 */
  @Builder
  likeRow(item: MsgItem) {
    Row({ space: 10 }) {
      this.avatar(item.userFace)

      Column({ space: 4 }) {
        Text() {
          Span(item.userName.length > 0 ? item.userName : '有人')
            .fontColor($r('app.color.brand_primary'))
          Span(` ${item.action}`)
            .fontColor($r('app.color.text_secondary'))
        }
        .fontSize(13)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

        if (item.subjectTitle.length > 0) {
          Text(item.subjectTitle)
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        Text(this.timeOf(item))
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (item.subjectCover.length > 0) {
        Image(item.subjectCover)
          .width(ROW_COVER_W)
          .height(ROW_COVER_H)
          .objectFit(ImageFit.Cover)
          .borderRadius(6)
          .alt($r('app.color.bg_field'))
          .draggable(false)
      }
    }
    .width('100%')
    .padding({ left: 14, right: PAGE_PADDING, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Top)
  }

  /** 系统通知行 */
  @Builder
  sysRow(item: MsgItem) {
    Row({ space: 10 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.bell'))
          .fontSize(20)
          .fontColor([$r('app.color.brand_primary')])
      }
      .width(ROW_AVATAR)
      .height(ROW_AVATAR)
      .borderRadius(ROW_AVATAR / 2)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.brand_tint'))

      Column({ space: 4 }) {
        Text(item.subjectTitle)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(item.content)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .lineHeight(19)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(this.timeOf(item))
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 14, right: PAGE_PADDING, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Top)
  }

  /** 左滑动作区：系统通知没有删除接口，不给按钮（空白区滑出来也不会有假按钮） */
  @Builder
  rowActions(item: MsgItem) {
    Row() {
      if (item.kind !== MSG_KIND_SYS) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([$r('app.color.text_on_brand')])
          Text('删除')
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
        }
        .width(SWIPE_ACTION_W)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.danger'))
        .onClick(() => {
          this.doRemove(item);
        })
      }
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  /**
   * 右上角「更多」菜单（V2.1.4）：一键已读 / 一键清空。
   *
   * 标题栏是 HDS 绘制的，图标本身挂不了 bindMenu，所以点图标只把 menuVisible 置真，
   * 由页面里一个 1vp 的锚点节点挂着的 bindSheet 弹出菜单。
   */
  @Builder
  moreMenu() {
    Column({ space: 8 }) {
      Text('消息操作')
        .width('100%')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .padding({ left: 4, bottom: 2 })

      Row({ space: 12 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.checkmark_circle'))
            .fontSize(20)
            .fontColor([$r('app.color.brand_primary')])
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.brand_tint'))

        Column({ space: 2 }) {
          Text('一键已读')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text('四类未读全部标为已读')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 6, right: 6, top: 10, bottom: 10 })
      .onClick(() => {
        this.doMarkRead();
      })

      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)

      Row({ space: 12 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.trash'))
            .fontSize(20)
            .fontColor([$r('app.color.danger')])
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bg_field'))

        Column({ space: 2 }) {
          Text('一键清空')
            .fontSize(15)
            .fontColor($r('app.color.danger'))
          Text(this.kind === MSG_KIND_SYS
            ? '系统通知暂不支持清空'
            : `删除全部${msgKindTitle(this.kind)}通知（不影响原评论）`)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 6, right: 6, top: 10, bottom: 10 })
      .onClick(() => {
        this.confirmClear();
      })

      Row() {
        Text('取消')
          .width('100%')
          .fontSize(15)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .backgroundColor($r('app.color.bg_field'))
          .borderRadius(12)
      }
      .margin({ top: 2 })
      .onClick(() => {
        this.menuVisible = false;
      })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 12, bottom: 24 })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  loginBlock() {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
        .fontSize(34)
        .fontColor([$r('app.color.text_tertiary')])
      Text(`登录后查看${msgKindTitle(this.kind)}`)
        .fontSize(15)
        .fontColor($r('app.color.text_secondary'))
      Text('消息都挂在账号上，登录即可同步')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
      Row() {
        Text('去登录')
          .fontSize(14)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 26, right: 26, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(18)
      }
      .margin({ top: 4 })
      .onClick(() => {
        this.openLogin();
      })
    }
    .width('100%')
    .padding({ left: PAGE_PADDING * 3, right: PAGE_PADDING * 3, top: 96, bottom: 60 })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  rowOf(item: MsgItem) {
    if (item.kind === MSG_KIND_SYS) {
      this.sysRow(item)
    } else if (item.kind === MSG_KIND_LIKE) {
      this.likeRow(item)
    } else {
      this.talkRow(item)
    }
  }

  @Builder
  listBody() {
    List({ scroller: this.scroller }) {
      // 标题栏是透明浮层，列表自己让出这条高度
      ListItem() {
        // 必须放一个 Text：纯 Row 的空 ListItem 会被列表当成空节点丢掉，
        // 内容就会直接顶到标题栏下面（表现为第一行被标题栏盖住一半）
        Row() {
          Text('')
            .fontSize(1)
        }
        .width('100%')
        .height(64 + this.statusBarH)
      }

      if (!this.loggedIn) {
        ListItem() {
          this.loginBlock()
        }
      } else if (this.loading && this.items.length === 0) {
        ListItem() {
          StateView({ kind: 'loading', message: `正在加载${msgKindTitle(this.kind)}` })
        }
      } else if (this.errorText.length > 0 && this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'error',
            message: this.errorText,
            hint: '下拉或点重试再试一次',
            onRetry: () => {
              this.loadFirst();
            }
          })
        }
      } else if (this.items.length === 0) {
        ListItem() {
          StateView({
            kind: 'empty',
            message: `暂时没有${msgKindTitle(this.kind)}`,
            hint: '有人和你互动后会出现在这里'
          })
        }
      } else {
        ForEach(this.items, (item: MsgItem, index: number) => {
          ListItem() {
            Column() {
              // 「最新 / 累计」只在分区变化的那一条前面出现一次
              if (item.section.length > 0 && (index === 0 || this.items[index - 1].section !== item.section)) {
                Row() {
                  Text(item.section)
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .width('100%')
                .padding({ left: 14, top: 14, bottom: 2 })
              }
              this.rowOf(item)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            /**
             * 点击必须挂在**行内容**上，不能只挂 ListItem（V2.1.6）：
             * ListItem 一旦带 swipeAction，滑动方向上的手势会先被它接管，
             * 落在 ListItem 上的 onClick 在真机上时灵时不灵、在自动化点击里干脆不响应。
             * 内容层拿到点击后再用冒泡兜住整行，左滑删除仍然由 swipeAction 负责。
             */
            .onClick(() => {
              this.openItem(item);
            })
          }
          .swipeAction({
            end: {
              builder: () => {
                this.rowActions(item)
              }
            },
            edgeEffect: SwipeEdgeEffect.Spring
          })
        }, (item: MsgItem, index: number) => `${item.kind}_${item.section}_${item.id}_${index}`)

        if (this.loadingMore) {
          ListItem() {
            Row({ space: 8 }) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color($r('app.color.text_tertiary'))
              Text('加载中')
                .fontSize(12)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .height(52)
            .justifyContent(FlexAlign.Center)
          }
        } else if (!this.hasMore && this.items.length >= 8) {
          ListItem() {
            Text('没有更多了')
              .width('100%')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .textAlign(TextAlign.Center)
              .padding({ top: 18 })
          }
        }
      }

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
    .onReachEnd(() => {
      this.loadMore();
    })
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Refresh({ refreshing: $$this.refreshing }) {
          this.listBody()
        }
        .width('100%')
        .height('100%')
        .onRefreshing(() => {
          this.refreshing = true;
          this.loadFirst();
        })

        // bindSheet 的锚点：标题栏图标只能触发状态，真正的菜单挂在页面内的这个空节点上
        Row()
          .width(1)
          .height(1)
          .bindSheet($$this.menuVisible, this.moreMenu(), {
            height: SheetSize.FIT_CONTENT,
            dragBar: true,
            showClose: false
          })
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: msgKindTitle(this.kind) },
        menu: {
          value: [
            {
              content: {
                icon: $r('sys.symbol.ellipsis_circle'),
                label: '更多',
                action: () => {
                  this.menuVisible = true;
                }
              }
            }
          ]
        }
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
