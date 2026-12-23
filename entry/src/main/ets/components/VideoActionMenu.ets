/**
 * VideoActionMenu - 视频卡片「长按 / 点右下角更多」后浮起的操作菜单（V2.1.3）。
 *
 * 视觉与交互按《卡片长按浮起菜单.md》落地，与墨语 / 记言的 CardActionMenu 同源：
 *  1. **整屏**磨砂（V2.1.6 回到整屏）：标题栏、底部导航一起盖住，全屏只剩菜单。
 *     V2.1.5 曾把上下两条让出来，实测反而不像系统那种「整页被抬起」的效果，已回退。
 *  2. 浮起卡：296 宽 / 圆角 18，左侧 44 封面（背后一圈 brand_primary 40% 的 blur 光斑）
 *     + 标题（最多 2 行）+ 元信息行；
 *  3. 菜单栏：272 宽 / 圆角 22，左边缘与浮起卡对齐，竖直间距 16；
 *     上排三格图标（符号 21 / 文字 11 / 格高 60），下排文字行（文字 15 左 / 符号 19 右 / 行高 48），
 *     分组之间靠 `MenuTextRow.divider` 在**下一组第一行上方**画线。
 *
 * 材质（V2.1.6 重新定调，对着系统相册长按菜单比出来的）：
 * - 底色 + 组件模糊，**不用 uiMaterial.ImmersiveMaterial**：系统沉浸材质会按背景取色并且把
 *   backgroundColor 让出去（必须置透明），结果两块玻璃和背景融合成一个色阶，看着像「同一层雾」，
 *   用户的原话是「被选中内容和浮起菜单的材质和背景模糊一致，没有对比感」。V2.1.5 换成 THICK 也没用。
 * - 对比是靠**亮度差**做出来的：背景整页模糊后压暗一档（menu_veil 现在是中性黑，不是白），
 *   卡片保持接近纯白 + 组件级模糊 + 投影，于是卡片明确「浮」在背景之上。
 *
 * 挂载约定：只在菜单打开的那一帧把组件挂进页面（`if (this.menuMounted) { VideoActionMenu({...}) }`），
 * 并且**必须挂在页面内容区 Stack 的兄弟节点**上（挂 List.overlay / ListItem 里会点不动，见规格 §七）。
 * 入 / 出场由父级 `animateTo` 驱动 `menuOn`（透明度 + scale 0.97，140ms FastOutSlowIn），
 * 本组件自身不做 transition，父级在 animateTo 的 onFinish 里再卸载组件并清空选中数据。
 *
 * 传参：
 * - title / subtitle / cover：浮起卡的内容（副标题为空串时整行不渲染）；
 * - topOffset：浮层内浮起卡顶端距内容顶的纵向距离（父级负责「贴着被长按的卡片 + 夹在屏幕内」）；
 * - menuOn：入 / 出场开关，由父级 animateTo 改；
 * - actions / rows：父级即时组装，组件内部无状态；
 * - onDismiss：点遮罩关闭（动作先执行、后收浮层由父级回调顺序决定）。
 */
/** 浮起卡 + 菜单栏容器的组件 id：父页面据此量真实高度，避免菜单越出屏幕下沿 */
export const MENU_BOX_ID: string = 'muli_video_action_menu_box';
const CARD_WIDTH: number = 296;
const PANEL_WIDTH: number = 272;

/** 上排图标行的一项 */
export class MenuActionItem {
  label: string = '';
  symbol: Resource = $r('sys.symbol.share');
  action: () => void = () => {
  };

  constructor(label: string, symbol: Resource, action: () => void) {
    this.label = label;
    this.symbol = symbol;
    this.action = action;
  }
}

/** 下排文字行的一项：danger 红字，divider 在该行上方画分隔线 */
export class MenuTextRow {
  label: string = '';
  symbol: Resource = $r('sys.symbol.link');
  action: () => void = () => {
  };
  danger: boolean = false;
  divider: boolean = false;

  constructor(label: string, symbol: Resource, action: () => void, danger: boolean = false,
    divider: boolean = false) {
    this.label = label;
    this.symbol = symbol;
    this.action = action;
    this.danger = danger;
    this.divider = divider;
  }
}

@Component
export struct VideoActionMenu {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop cover: string = '';
  /** 浮起卡顶端在浮层内的纵向偏移（vp），由父级算好并夹在屏幕内 */
  @Prop topOffset: number = 130;
  /** 入 / 出场开关：父级用 animateTo 改它 */
  @Prop menuOn: boolean = false;
  actions: Array<MenuActionItem> = [];
  rows: Array<MenuTextRow> = [];
  onDismiss: () => void = () => {
  };

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // 整屏压暗 + 提亮层兼「点外面关闭」的热区：
      // 磨砂只负责糊，亮度差靠这层拿：亮色下压一档中性黑，卡片的白才跳得出来（V2.1.6）。
      // hitTestBehavior Block：点在空白处不再落到下层列表（列表因此不会被误触/误滚）。
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.menu_veil'))
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => {
          this.onDismiss();
        })

      Column() {
        this.previewCard()
        this.panel()
      }
      .id(MENU_BOX_ID)
      .width(CARD_WIDTH)
      // 锚点是相对整页的（父级按被长按卡片的真实位置算好）
      .margin({ top: Math.max(0, this.topOffset) })
      .alignItems(HorizontalAlign.Start)
      // 卡片自身的空白处吞掉点击，避免「点在卡片上等于点遮罩」把菜单关掉
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Top)
    // 整屏磨砂要真铺到状态栏与屏幕最底：父级（Index.menuLayer）已把这一层的布局盒撑成整窗，
    // 这里的 100% 才是整窗高度，磨砂与遮罩才能盖住上下两条；expandSafeArea 只放大背景绘制区，
    // 单靠它时 height('100%') 的子树仍按安全区排，上下会露出窗口底色（V2.1.7）。
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    // 整屏磨砂：标题栏与底部导航一起盖住（V2.1.6 回退 V2.1.5 的「让位」方案）
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THICK)
    .opacity(this.menuOn ? 1 : 0)
    .scale({ x: this.menuOn ? 1 : 0.97, y: this.menuOn ? 1 : 0.97 })
    // 属性级动画：菜单挂在 Index 那棵树里，发起页的 animateTo 管不到，靠这条自己补间
    .animation({ duration: 140, curve: Curve.FastOutSlowIn })
  }

  /** 浮起的那张卡：封面 + 光斑 + 标题 + 元信息行 */
  @Builder
  previewCard() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        // 图标背后同色光斑，浮起卡不至于太平（品牌色 40% + blur 14）
        Circle()
          .width(44)
          .height(44)
          .fill($r('app.color.brand_primary'))
          .opacity(0.4)
          .blur(14)
        if (this.cover.length > 0) {
          Image(this.cover)
            .width(44)
            .height(44)
            .objectFit(ImageFit.Cover)
            .borderRadius(12)
            .alt($r('app.color.bg_field'))
            .draggable(false)
        } else {
          Row() {
            SymbolGlyph($r('sys.symbol.play_circle'))
              .fontSize(21)
              .fontColor([$r('app.color.text_on_brand')])
          }
          .width(44)
          .height(44)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.brand_primary'))
        }
      }
      .width(44)
      .height(44)

      Column({ space: 5 }) {
        Text(this.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .lineHeight(20)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width(CARD_WIDTH)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    // 近实白玻璃：底色几乎不透（94% 白），再叠一层组件级模糊让边缘透出背景的糊感。
    // 关键是**不再用系统沉浸材质**——它会把底色让给系统按背景取色，卡片和磨砂融成一片（V2.1.6）
    .backgroundColor($r('app.color.menu_card'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .borderRadius(18)
    // 中性阴影（暖色阴影压在浅底上会泛黄脏边）
    .shadow({ radius: 24, color: $r('app.color.menu_shadow'), offsetY: 8 })
  }

  /** 菜单栏：上排图标行 + 下排文字行（分组靠 divider 分隔） */
  @Builder
  panel() {
    Column() {
      if (this.actions.length > 0) {
        Row() {
          ForEach(this.actions, (item: MenuActionItem) => {
            this.iconAction(item);
          }, (item: MenuActionItem) => `act_${item.label}`)
        }
        .width('100%')
        .padding({ top: 6, bottom: 8 })

        Divider()
          .color($r('app.color.divider'))
          .strokeWidth(0.5)
          .margin({ left: 16, right: 16 })
      }

      ForEach(this.rows, (item: MenuTextRow) => {
        if (item.divider) {
          Divider()
            .color($r('app.color.divider'))
            .strokeWidth(0.5)
            .margin({ left: 16, right: 16 })
        }
        this.textRow(item);
      }, (item: MenuTextRow) => `row_${item.label}`)
    }
    .width(PANEL_WIDTH)
    .padding({ top: 4, bottom: 8 })
    // 左边缘与浮起卡对齐，只留竖直间距 16
    .margin({ top: 16 })
    .backgroundColor($r('app.color.menu_card'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .borderRadius(22)
    .shadow({ radius: 30, color: $r('app.color.menu_shadow'), offsetY: 12 })
  }

  /** 上排图标：图标在上、文字在下，等分宽度 */
  @Builder
  iconAction(item: MenuActionItem) {
    Column({ space: 6 }) {
      SymbolGlyph(item.symbol)
        .fontSize(21)
        .fontColor([$r('app.color.text_primary')])
      Text(item.label)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(60)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      // 先执行动作、后收浮层：动作里要弹的面板（系统分享 / 文件保存）不能被这一帧的收场吃掉
      item.action();
      this.onDismiss();
    })
  }

  /** 下排文字行：文字靠左，符号靠右 */
  @Builder
  textRow(item: MenuTextRow) {
    Row({ space: 10 }) {
      Text(item.label)
        .fontSize(15)
        .fontColor(item.danger ? $r('app.color.danger') : $r('app.color.text_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      SymbolGlyph(item.symbol)
        .fontSize(19)
        .fontColor([item.danger ? $r('app.color.danger') : $r('app.color.text_secondary')])
    }
    .width('100%')
    .height(48)
    .padding({ left: 18, right: 16 })
    .onClick(() => {
      item.action();
      this.onDismiss();
    })
  }
}