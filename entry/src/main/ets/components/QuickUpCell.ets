/** 快捷入口头像单元宽度（含昵称） */
export const QUICK_CELL_WIDTH: number = 52;
/** 快捷入口头像直径 */
export const QUICK_AVATAR_SIZE: number = 44;

/**
 * 动态页顶部快捷 UP 头像（含首位的「综合」）。
 *
 * 为什么单独抽成组件、选中态走 @Consume，而不是把 activeMid 塞进 ForEach 的 key：
 * ForEach 靠 key 判断复用，key 里带 activeMid 等价于「每点一次头像，整行最多 40 个头像全部
 * 销毁重建」——一次点击要重建 40 个 Image 节点，横向滚动位置也会被打回最左，表现就是切换卡顿。
 * 改成 key 只跟数据走、选中态用 @Provide/@Consume 直连后，切换只更新描边与文字颜色。
 */
@Component
export struct QuickUpCell {
  /** 0 = 「综合」入口；> 0 = 某个 UP 主 */
  @Prop mid: number = 0;
  @Prop name: string = '';
  @Prop face: string = '';
  @Prop hasUpdate: boolean = false;
  @Consume('dynQuickActiveMid') activeMid: number;
  onPick: () => void = () => {
  };
  onOpen: () => void = () => {
  };

  private selected(): boolean {
    return this.activeMid === this.mid;
  }

  build() {
    Column({ space: 5 }) {
      Stack({ alignContent: this.mid === 0 ? Alignment.Center : Alignment.TopEnd }) {
        if (this.mid === 0) {
          // 「综合」：色块 + 九宫格图标，选中时整块变成品牌浅底
          Circle()
            .width(QUICK_AVATAR_SIZE)
            .height(QUICK_AVATAR_SIZE)
            .fill(this.selected() ? $r('app.color.brand_tint') : $r('app.color.bg_field'))
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(20)
            .fontColor([this.selected() ? $r('app.color.brand_primary') : $r('app.color.text_tertiary')])
        } else if (this.face.length > 0) {
          Image(this.face)
            .width(QUICK_AVATAR_SIZE)
            .height(QUICK_AVATAR_SIZE)
            .borderRadius(QUICK_AVATAR_SIZE / 2)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
            .borderWidth(this.selected() ? 2 : 0)
            .borderColor($r('app.color.brand_primary'))
        } else {
          Circle()
            .width(QUICK_AVATAR_SIZE)
            .height(QUICK_AVATAR_SIZE)
            .fill($r('app.color.bg_field'))
        }
        if (this.mid !== 0 && this.hasUpdate) {
          Circle()
            .width(9)
            .height(9)
            .fill($r('app.color.brand_primary'))
            .borderWidth(1.5)
            .borderColor($r('app.color.bg_card'))
        }
      }
      .width(QUICK_AVATAR_SIZE)
      .height(QUICK_AVATAR_SIZE)

      Text(this.name.length > 0 ? this.name : (this.mid === 0 ? '综合' : 'UP'))
        .fontSize(10)
        .fontColor(this.selected() ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width(QUICK_CELL_WIDTH)
    }
    .width(QUICK_CELL_WIDTH)
    .onClick(() => {
      this.onPick();
    })
    .gesture(LongPressGesture({ repeat: false, duration: 420 }).onAction(() => {
      // 「综合」没有主页可看，长按不给反馈
      if (this.mid !== 0) {
        this.onOpen();
      }
    }))
  }
}
