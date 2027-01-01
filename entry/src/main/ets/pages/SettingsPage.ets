import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';

/** 一级总览卡片与二级页的路由名（细则页共用 SettingsDetailPage，按 section 区分） */
const ROUTE_APPEARANCE: string = 'settings_appearance';
const ROUTE_PLAYER: string = 'settings_player';
const ROUTE_AUDIO: string = 'settings_audio';
const ROUTE_SECTIONS: string = 'settings_sections';
const ROUTE_ACCESSIBILITY: string = 'settings_accessibility';
const ROUTE_STORAGE: string = 'settings_storage';

/**
 * 设置一级总览页（V2.2.1 文案修订），入口在「我的 → 沐哩设置」。
 *
 * 只做「目录」：竖排四张卡片（通用设置 / 播放设置 / 版块设置 / 辅助功能），
 * 点进去才是细则页。这样设置项再怎么加，一级页也只有四行，不会越滚越长。
 * 卡片整行左对齐铺满，不做居中排布。
 */
@Component
export struct SettingsPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
  }

  private open(route: string): void {
    if (this.pathStack === undefined) {
      return;
    }
    this.pathStack.pushPathByName(route, '');
  }

  /** 总览卡片：图标 + 标题 + 一句话说明 + 右箭头，整行可点 */
  @Builder
  entryCard(icon: Resource, title: string, summary: string, route: string) {
    Row({ space: 12 }) {
      Row() {
        SymbolGlyph(icon)
          .fontSize(20)
          .fontColor([$r('app.color.brand_primary')])
      }
      .width(38)
      .height(38)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.brand_tint'))
      .borderRadius(12)

      Column({ space: 4 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
        Text(summary)
          .fontSize(11)
          .lineHeight(16)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 14, bottom: 14 })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.open(route);
    })
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column({ space: 10 }) {
          Row()
            .width('100%')
            .height(64 + this.statusBarH)

          this.entryCard($r('sys.symbol.paintbrush'), '通用设置',
            '底部隐藏、默认启动页、UP 主过长名称、播放区顶部沉浸与增量颜色', ROUTE_APPEARANCE)

          this.entryCard($r('sys.symbol.play_circle'), '播放设置',
            '播放质量、播放行为、推荐视频数量、过滤词与评论过滤', ROUTE_PLAYER)

          this.entryCard($r('sys.symbol.music'), '音频设置',
            '解码方式、首选编码、同步模式、音量与缓冲', ROUTE_AUDIO)

          this.entryCard($r('sys.symbol.list_bullet'), '版块设置',
            '推荐版块、动态版块、播放页 · List 分区与首页分区勾选', ROUTE_SECTIONS)

          this.entryCard($r('sys.symbol.hand_thumbsup'), '辅助功能',
            '空降助手、视频推荐流来源与黑名单管理', ROUTE_ACCESSIBILITY)

          this.entryCard($r('sys.symbol.archivebox'), '缓存与存储',
            '仅 Wi-Fi 下载、默认缓存清晰度与清除缓存', ROUTE_STORAGE)
        }
        .width('100%')
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      // 取消垂直居中：卡片少于一屏时也从顶部开始排
      .align(Alignment.Top)
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: '设置' }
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
