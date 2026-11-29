import { MenuActionItem, MenuTextRow } from '../components/VideoActionMenu';

/**
 * 卡片长按浮起菜单的「挂载点转移」总线（V2.1.6）。
 *
 * 为什么不能留在 HomePage 里：菜单要做出系统那种「整页被抬起」的效果，
 * 就必须盖住标题栏和底部页签条。而 HdsNavigation 的标题栏、HdsTabs 的页签条
 * 都画在 TabContent **之上**，页签内容里的浮层无论怎么撑高度都盖不到它们
 * （V2.1.5 试过在浮层上下做 padding 让位，只是改变了模糊范围，盖不住的一直盖不住）。
 *
 * 所以把渲染位置提到 Index 的根 Stack —— 那一层是整个窗口的最上层。
 * 页面只负责「弹一个什么样的菜单、点了某一项做什么」，渲染、动效与卸载交给 Index。
 *
 * 传的是完整对象（含回调），不是序列化数据：同一进程内直接共享引用，
 * 动作回调里引用的页面状态仍然有效。
 */
export class CardMenuSpec {
  title: string = '';
  subtitle: string = '';
  cover: string = '';
  /** 浮起卡顶端在**窗口坐标系**里的 y（vp）：Index 的根 Stack 与窗口同源，不用再换算 */
  top: number = 130;
  actions: Array<MenuActionItem> = [];
  rows: Array<MenuTextRow> = [];

  constructor(title: string, subtitle: string, cover: string, top: number,
    actions: Array<MenuActionItem>, rows: Array<MenuTextRow>) {
    this.title = title;
    this.subtitle = subtitle;
    this.cover = cover;
    this.top = top;
    this.actions = actions;
    this.rows = rows;
  }
}

/** Index 侧收到的渲染指令：spec 为 null 表示卸载，on 表示入 / 出场状态 */
export type CardMenuSink = (spec: CardMenuSpec | null, on: boolean) => void;

export class CardMenuBus {
  private static spec: CardMenuSpec | null = null;
  private static on: boolean = false;
  private static sink: CardMenuSink | null = null;
  /** 发起页的「收场后清理」回调（收场动画走完才调，免得浮层还在就开始塌数据） */
  private static afterHide: () => void = () => {
  };

  /** Index 挂载时绑定渲染入口：立刻回放一次当前状态，避免页面重建后菜单凭空消失 */
  static bind(sink: CardMenuSink): void {
    CardMenuBus.sink = sink;
    sink(CardMenuBus.spec, CardMenuBus.on);
  }

  static unbind(): void {
    CardMenuBus.sink = null;
  }

  static isShowing(): boolean {
    return CardMenuBus.spec !== null;
  }

  /** 发起页弹菜单：先以透明态挂载，由 Index 在下一帧拉起 */
  static show(spec: CardMenuSpec, afterHide: () => void): void {
    CardMenuBus.spec = spec;
    CardMenuBus.on = false;
    CardMenuBus.afterHide = afterHide;
    CardMenuBus.emit();
  }

  /** 点空白 / 点菜单项：播收场，Index 走完动画后调 hide */
  static dismiss(): void {
    if (CardMenuBus.spec === null) {
      return;
    }
    CardMenuBus.on = false;
    CardMenuBus.emit();
  }

  /** 收场动画结束：卸载浮层并把清理交回发起页 */
  static hide(): void {
    CardMenuBus.spec = null;
    CardMenuBus.on = false;
    const run: () => void = CardMenuBus.afterHide;
    CardMenuBus.afterHide = () => {
    };
    CardMenuBus.emit();
    run();
  }

  private static emit(): void {
    if (CardMenuBus.sink !== null) {
      CardMenuBus.sink(CardMenuBus.spec, CardMenuBus.on);
    }
  }
}
