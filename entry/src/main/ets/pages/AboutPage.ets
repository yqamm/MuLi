import { HdsNavDestination, HdsNavDestinationTitleMode, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { AppVersion } from '../common/AppVersion';
import { AuthService, AuthDiagLine } from '../services/AuthService';

/** 项目帮助条目（V2.2.1）：帮助者名 + 仓库链接占位 */
class HelperEntry {
  name: string;
  repo: string;

  constructor(name: string, repo: string) {
    this.name = name;
    this.repo = repo;
  }
}

/** 跳转链接条目（V2.2.1） */
class LinkEntry {
  label: string;
  url: string;

  constructor(label: string, url: string) {
    this.label = label;
    this.url = url;
  }
}

/**
 * 关于沐哩（二级路由 name = 'about'，入口在「我的 → 关于沐哩」）。
 *
 * 除了版本信息，这里是**登录诊断**的落点：登录态出问题时，
 * 「已登录但一排 0」这句话本身没有信息量，需要把
 * cookie / nav / myinfo / 公开资料 四项的实际返回码摊开看。
 */
@Component
export struct AboutPage {
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  @State version: string = AppVersion.value();
  @State running: boolean = false;
  @State diagnosed: boolean = false;
  @State lines: Array<AuthDiagLine> = [];
  /** 本页展开卡当前展开的条目 key（'' = 全部收起） */
  @State expandedKey: string = '';
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
    // 版本号统一从 AppVersion 取（读 app.json5 的 versionName），不再各页各写一遍
    this.version = AppVersion.value();
  }

  private async runDiagnose(): Promise<void> {
    if (this.running) {
      return;
    }
    this.running = true;
    this.lines = [];
    try {
      const result: Array<AuthDiagLine> = await AuthService.diagnose();
      this.lines = result;
      this.diagnosed = true;
    } catch (err) {
      this.lines = [];
      this.diagnosed = true;
    } finally {
      this.running = false;
    }
  }

  @Builder
  headerCard() {
    Row({ space: 12 }) {
      Image($r('app.media.app_logo'))
        .width(56)
        .height(56)
        .borderRadius(14)
        .objectFit(ImageFit.Cover)
        .draggable(false)

      Column({ space: 4 }) {
        Text('沐哩 MuLi')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(`版本 ${this.version}`)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
        Text('第三方哔哩哔哩客户端 · 仅用于学习与个人体验')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  diagRow(line: AuthDiagLine) {
    Row({ space: 8 }) {
      Row()
        .width(6)
        .height(6)
        .borderRadius(3)
        .backgroundColor(line.ok ? $r('app.color.success') : $r('app.color.danger'))
        .margin({ top: 6 })
      Column({ space: 2 }) {
        Text(line.label)
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
        Text(line.value)
          .fontSize(11)
          .lineHeight(17)
          .fontColor($r('app.color.text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  diagCard() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(16)
          .fontColor([$r('app.color.brand_primary')])
        Text('账号诊断')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text(this.running ? '检测中…' : (this.diagnosed ? '重新检测' : '开始检测'))
          .fontSize(12)
          .fontColor($r('app.color.brand_primary'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor($r('app.color.brand_tint'))
          .borderRadius(12)
          .onClick(() => {
            this.runDiagnose();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.lines.length > 0) {
        Column({ space: 10 }) {
          ForEach(this.lines, (line: AuthDiagLine) => {
            this.diagRow(line)
          }, (line: AuthDiagLine) => line.label)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      } else {
        Text('检测 cookie、nav、myinfo 与公开资料四个环节的实际返回码，用于定位「显示已登录却没有数据」。')
          .fontSize(11)
          .lineHeight(17)
          .fontColor($r('app.color.text_tertiary'))
      }

      Text('诊断只读取接口返回码与 cookie 字段名，不会上传或展示凭据内容。')
        .fontSize(10)
        .lineHeight(15)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .alignItems(HorizontalAlign.Start)
  }

  /** 项目帮助条目：左侧帮助者名，右侧仓库链接（链接后续由维护者补齐） */
  private helperEntries(): Array<HelperEntry> {
    return [
      new HelperEntry('PiliNara', 'github.com/…/PiliNara')
    ];
  }

  /** 跳转链接条目（V2.2.1） */
  private linkEntries(): Array<LinkEntry> {
    return [
      new LinkEntry('开源仓库', 'https://github.com/yqamm/MuLi'),
      new LinkEntry('下载地址', 'https://github.com/yqamm/MuLi/release'),
      new LinkEntry('意见反馈', 'https://github.com/yqamm/MuLi/discussion'),
      new LinkEntry('交流群聊', 'https://qm.qq.com/q/jAxpBoc2xq')
    ];
  }

  /** 用系统剪贴板复制链接并提示（工程内已有 want 打开浏览器的先例，见 WebLinkPage） */
  private copyLink(label: string, url: string): void {
    try {
      const pasteData: pasteboard.PasteData = pasteboard.createData(
        pasteboard.MIMETYPE_TEXT_PLAIN, url);
      const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      systemPasteboard.setData(pasteData).then(() => {
        promptAction.showToast({ message: `${label}链接已复制` });
      }).catch(() => {
        promptAction.showToast({ message: '复制失败' });
      });
    } catch (err) {
      promptAction.showToast({ message: '复制失败' });
    }
  }

  /** 单条跳转链接卡：图标 + 名称 + 右箭头，点击复制链接 */
  @Builder
  linkRow(entry: LinkEntry, isLast: boolean) {
    Row({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.link'))
        .fontSize(16)
        .fontColor([$r('app.color.brand_primary')])
      Text(entry.label)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
      Blank()
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(12)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .width('100%')
    .height(46)
    .padding({ left: 14, right: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.copyLink(entry.label, entry.url);
    })
  }

  /** 跳转卡片组（V2.2.1） */
  @Builder
  linkCard() {
    Column() {
      ForEach(this.linkEntries(), (entry: LinkEntry, idx: number) => {
        this.linkRow(entry, idx === this.linkEntries().length - 1)
      }, (entry: LinkEntry) => entry.label)
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .clip(true)
  }

  /** 本页展开卡（样式参考更新日志：卡片只写条目，点击右侧箭头向下展开） */
  @Builder
  expandCard() {
    Column() {
      this.expandRow('特别声明', 'statement')
      if (this.expandedKey === 'statement') {
        Text('本应用所有内容均来自哔哩哔哩公开接口，版权归原作者与平台所有；' +
          '登录态仅保存在本机，不经过任何第三方服务器。')
          .fontSize(12)
          .lineHeight(19)
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 14, right: 14 })
          .width('100%')
      }

      this.expandRow('项目帮助', 'helpers')
      if (this.expandedKey === 'helpers') {
        Column() {
          ForEach(this.helperEntries(), (h: HelperEntry) => {
            Row() {
              Text(h.name)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
              Blank()
              Text(h.repo)
                .fontSize(11)
                .fontColor($r('app.color.brand_primary'))
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
          }, (h: HelperEntry) => h.name)
        }
        .width('100%')
        .padding({ top: 2, bottom: 6 })
      }

      this.expandRow('开源协议', 'license')
      if (this.expandedKey === 'license') {
        Text('本项目采用 Apache License 3.0 协议开源。')
          .fontSize(12)
          .lineHeight(19)
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 14, right: 14 })
          .width('100%')
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .clip(true)
    .alignItems(HorizontalAlign.Start)
  }

  /** 展开卡单行：条目名 + 右侧箭头（展开时旋转），整行可点 */
  @Builder
  expandRow(label: string, key: string) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
      Blank()
      SymbolGlyph(this.expandedKey === key ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
        .fontSize(12)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .width('100%')
    .height(46)
    .padding({ left: 14, right: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.expandedKey = this.expandedKey === key ? '' : key;
    })
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column({ space: 10 }) {
          Row()
            .width('100%')
            .height(12)

          this.headerCard()
          this.diagCard()
          this.linkCard()
          this.expandCard()

          Text('沐哩 MuLi · 非官方客户端')
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .margin({ top: 14, bottom: 40 })
        }
        .width('100%')
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .titleBar({
      content: {
        title: { mainTitle: '关于沐哩' }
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
    // 固定 mini 标题栏：默认的展开态会在内容上方留出一大片空白
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
  }
}
