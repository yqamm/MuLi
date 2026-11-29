import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { pushParamPage } from '../common/AppNav';
import { MaterialScope } from '../common/Materials';
import { PAGE_PADDING } from '../common/DesignSpec';
import {
  MSG_KIND_AT, MSG_KIND_LIKE, MSG_KIND_REPLY, MSG_KIND_SYS, MsgOpenParam, MsgUnread, msgKindSymbol,
  msgKindTitle
} from '../model/MsgModels';import { MessageService } from '../services/MessageService';
import { AuthService } from '../services/AuthService';

/** 宫格里的一次入口定义 */
class MsgEntry {
  kind: string = MSG_KIND_REPLY;

  constructor(kind: string) {
    this.kind = kind;
  }
}

/** 入口顺序与 B 站消息页一致：回复我的 / @我的 / 收到的赞 / 系统通知 */
const ENTRIES: Array<MsgEntry> = [
  new MsgEntry(MSG_KIND_REPLY),
  new MsgEntry(MSG_KIND_AT),
  new MsgEntry(MSG_KIND_LIKE),
  new MsgEntry(MSG_KIND_SYS)
];

/** 角标超过 99 显示 99+（与 B 站一致，同时避免四位数字把圆形图标撑破） */
function badgeText(count: number): string {
  if (count <= 0) {
    return '';
  }
  return count > 99 ? '99+' : `${count}`;
}

/**
 * 消息页（二级页，全局路由 name = 'message'，V2.1.4）。
 *
 * 结构参照 PiliNara 的消息中心：
 * - 顶部一行四类入口（回复我的 / @我的 / 收到的赞 / 系统通知），每个入口带未读数角标；
 * - 未读数来自 /x/msgfeed/unread，点进某一类后本地立刻清掉该类角标，返回时再从服务端校正；
 * - 下方是私信会话区：本轮只留入口与说明，IM 长连接不在这次范围内。
 *
 * 未登录时不发请求，只给登录引导；登录成功后由 AppStorage 的 loginTick 触发重载
 * （登录页在别的路由，无法直接回调）。
 */
@Component
export struct MessagePage {
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State unread: MsgUnread = new MsgUnread();
  @State loggedIn: boolean = false;
  @StorageLink('loginTick') @Watch('onLoginTick') loginTick: number = 0;
  /** 右上角「更多」菜单（一键已读 / 一键清空）是否展开 */
  @State menuVisible: boolean = false;
  /** 批量操作进行中：避免连点重复请求 */
  @State busy: boolean = false;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    this.loggedIn = AuthService.isLogin();
    this.refreshUnread();
  }

  private onLoginTick(): void {
    const wasLogin: boolean = this.loggedIn;
    this.loggedIn = AuthService.isLogin();
    if (this.loggedIn && !wasLogin) {
      this.refreshUnread();
    } else if (!this.loggedIn) {
      this.unread = new MsgUnread();
    }
  }

  /** 取四类未读数（打开页面 / 从列表返回 / 登录成功时各调一次） */
  private refreshUnread(): void {
    if (!AuthService.isLogin()) {
      this.unread = new MsgUnread();
      return;
    }
    MessageService.loadUnread().then((value: MsgUnread) => {
      this.unread = value;
    }).catch((err: Error) => {
      console.warn(`MuLiMessage unread failed: ${String(err)}`);
    });
  }

  /** 把服务端的未读对象同步进 @State（同一个对象引用不会触发刷新，必须换一个实例） */
  private adoptUnread(): void {
    const next: MsgUnread = new MsgUnread();
    next.reply = MessageService.unread.reply;
    next.at = MessageService.unread.at;
    next.like = MessageService.unread.like;
    next.sys = MessageService.unread.sys;
    this.unread = next;
  }

  private openKind(kind: string): void {
    // 点进去就把这一类角标清掉，不必等列表加载完；返回时 refreshUnread 会拿服务端真值校正
    MessageService.clearLocal(kind);
    this.adoptUnread();
    pushParamPage(this.pathStack, 'msgfeed', new MsgOpenParam(kind));
  }

  // ---------------- 批量操作（右上角更多） ----------------

  /** 一键已读：四类各拉一页（服务端拉取即已读）+ 系统通知游标推进 */
  private async doMarkRead(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.menuVisible = false;
    this.busy = true;
    try {
      await MessageService.markAllRead();
      this.adoptUnread();
      this.toast('已全部标为已读');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '标记已读失败');
    } finally {
      this.busy = false;
    }
  }

  /** 一键清空：三类通知逐页删除（系统通知的批量删除接口要 JSON 数组 body，这版不做） */
  private confirmClear(): void {
    this.menuVisible = false;
    this.getUIContext().showAlertDialog({
      title: '清空全部通知',
      message: '将删除「回复我的 / @我的 / 收到的赞」下所有通知，不影响原视频下的评论。系统通知暂不支持清空。',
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
          this.doClearAll();
        }
      }
    });
  }

  private async doClearAll(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    let removed: number = 0;
    const kinds: Array<string> = [MSG_KIND_REPLY, MSG_KIND_AT, MSG_KIND_LIKE];
    for (let i = 0; i < kinds.length; i++) {
      try {
        removed += await MessageService.clearFeed(kinds[i]);
      } catch (err) {
        console.warn(`MuLiMessage clear ${kinds[i]} failed: ${String(err)}`);
      }
    }
    this.refreshUnread();
    this.busy = false;
    this.toast(removed > 0 ? `已清空 ${removed} 条通知` : '没有可清空的通知');
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      console.warn(`MuLiMessage toast failed: ${String(err)}`);
    }
  }

  /** 右上角「更多」菜单：一键已读 / 一键清空（V2.1.4） */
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
          Text('删除三类通知（回复 / @ / 赞），系统通知保留')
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
  entryCell(entry: MsgEntry) {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Row() {
          SymbolGlyph(msgKindSymbol(entry.kind))
            .fontSize(22)
            .fontColor([$r('app.color.brand_primary')])
        }
        .width(44)
        .height(44)
        .borderRadius(22)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.brand_tint'))

        if (this.unread.of(entry.kind) > 0) {
          Text(badgeText(this.unread.of(entry.kind)))
            .fontSize(10)
            .fontColor($r('app.color.text_on_brand'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .backgroundColor($r('app.color.danger'))
            .borderRadius(9)
            .constraintSize({ minWidth: 18 })
            .textAlign(TextAlign.Center)
            .offset({ x: 8, y: -4 })
        }
      }
      .width(48)
      .height(44)

      Text(msgKindTitle(entry.kind))
        .fontSize(12)
        .fontColor(this.unread.of(entry.kind) > 0
          ? $r('app.color.text_primary')
          : $r('app.color.text_secondary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      this.openKind(entry.kind);
    })
    .accessibilityText(msgKindTitle(entry.kind))
  }

  @Builder
  categoryGrid() {
    Row() {
      ForEach(ENTRIES, (entry: MsgEntry) => {
        this.entryCell(entry)
      }, (entry: MsgEntry) => entry.kind)
    }
    .width('100%')
    .padding({ top: 16, bottom: 16 })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(16)
  }

  /** 私信区：本轮只给入口说明，不做假列表 */
  @Builder
  whisperBlock() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.ellipsis_message'))
            .fontSize(20)
            .fontColor([$r('app.color.text_secondary')])
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bg_field'))

        Text('私信')
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('待接入')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .backgroundColor($r('app.color.bg_field'))
          .borderRadius(9)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('私信会话需要 IM 长连接与消息同步，本轮先把四类通知接通；私信列表在后续版本补上。')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .lineHeight(18)
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(16)
  }

  @Builder
  loginTip() {
    Column({ space: 8 }) {
      Text('登录后查看消息')
        .fontSize(14)
        .fontColor($r('app.color.text_secondary'))
      Text('回复、@、点赞与系统通知都挂在账号上')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
    .padding({ top: 14, bottom: 14 })
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Scroll(this.scroller) {
          Column({ space: 12 }) {
            // 标题栏由 HdsNavDestination 绘制并悬浮在内容之上，这里让出它的高度
            Row()
              .width('100%')
              .height(64)
            this.categoryGrid()
            if (!this.loggedIn) {
              this.loginTip()
            }
            this.whisperBlock()
            Row()
              .width('100%')
              .height(40)
          }
          .width('100%')
          // Scroll 的内容不足一屏时会被居中，撑满高度再靠顶对齐，卡片才贴着标题栏
          .height('100%')
          .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        // bindSheet 锚点：标题栏图标只负责触发，菜单挂在这里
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
      content: {
        title: { mainTitle: '消息' },
        menu: {
          value: [
            {
              content: {
                icon: $r('sys.symbol.ellipsis_circle'),
                label: '更多',
                action: () => {
                  if (!this.loggedIn) {
                    this.toast('登录后才能管理消息');
                    return;
                  }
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
    .onShown(() => {
      // 从某类列表返回：那一类在服务端已读，这里重新取一次把角标校正掉
      this.refreshUnread();
    })
    .backgroundColor($r('app.color.bg_page'))
  }
}
