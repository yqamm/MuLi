import { HdsNavDestination, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { MaterialScope } from '../common/Materials';
import { CARD_RADIUS, PAGE_PADDING } from '../common/DesignSpec';
import { AppVersion } from '../common/AppVersion';

const SUBPAGE_TOP_SPACE: number = 64;

/** 链接卡片（开发者库 / 本项目库 / 自荐项目） */
class LinkCard {
  image: Resource;
  title: string;
  desc: string;
  url: string;

  constructor(image: Resource, title: string, desc: string, url: string) {
    this.image = image;
    this.title = title;
    this.desc = desc;
    this.url = url;
  }
}

/** 项目帮助条目：帮助者名 + 仓库链接占位 */
class HelperEntry {
  name: string;
  repo: string;

  constructor(name: string, repo: string) {
    this.name = name;
    this.repo = repo;
  }
}

/** 外链条目（意见反馈 / 交流群聊） */
class LinkEntry {
  label: string;
  url: string;

  constructor(label: string, url: string) {
    this.label = label;
    this.url = url;
  }
}

const AUTHOR_CARD: Array<LinkCard> = [
  new LinkCard($r('app.media.yqamm'), 'yqamm', '业余学习者', 'https://github.com/yqamm/')
];

const DEV_REPO: Array<LinkCard> = [
  new LinkCard($r('app.media.app_logo'), '沐哩', '鸿蒙原生第三方哔哩哔哩', 'https://github.com/yqamm/MuLi')
];

const RECOMMENDED: Array<LinkCard> = [
  new LinkCard($r('app.media.muwan'), '沐挽', '鸿蒙原生音乐-听你想听', 'https://github.com/yqamm/MuWan'),
  new LinkCard($r('app.media.muyan'), '沐言', '鸿蒙原生一言 | 随机 | MD 编辑软件', 'https://github.com/yqamm/MuYan'),
  new LinkCard($r('app.media.muyu'), '沐语', '鸿蒙原生第三方邮件集合器', 'https://github.com/yqamm/MuYu'),
  new LinkCard($r('app.media.mhuy'), '米忽游', '鸿蒙第三方米游社', '')
];

/**
 * 关于沐哩（二级路由 name = 'about'，入口在「我的 → 关于沐哩」）。
 * 版式与沐语（MuYu）关于页保持一致。
 */
@Component
export struct AboutPage {
  @StorageProp('muli_statusBarH') statusBarH: number = 39;
  pathStack: NavPathStack | undefined = undefined;
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.SMOOTH;
  /** 本页展开卡当前展开的条目 key（'' = 全部收起） */
  @State expandedKey: string = '';
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.materialLevel = MaterialScope.detectLevel();
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 1600 });
    } catch (err) {
      // 提示失败不影响主流程
    }
  }

  private toggle(key: string): void {
    this.expandedKey = this.expandedKey === key ? '' : key;
  }

  private shortLink(url: string): string {
    return url.replace('https://', '').replace('http://', '');
  }

  /** 外链跳转前先确认，避免误触直接弹出浏览器 */
  private confirmOpen(title: string, url: string): void {
    if (url.length === 0) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '浏览器打开',
        message: `即将使用系统浏览器打开「${title}」：\n${url}\n是否允许？`,
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '允许打开',
          action: () => {
            this.openInBrowser(url);
          }
        }
      });
    } catch (err) {
      this.openInBrowser(url);
    }
  }

  private openInBrowser(url: string): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url, { appLinkingOnly: false }).catch((err: Error) => {
        console.warn(`MuLi About open link failed: ${err.message}`);
        this.toast('无法打开浏览器');
      });
    } catch (err) {
      this.toast('无法打开浏览器');
    }
  }

  /** 项目帮助条目：左侧帮助者名，右侧仓库链接 */
  private helperEntries(): Array<HelperEntry> {
    return [
      new HelperEntry('PiliNara', 'github.com/…/PiliNara')
    ];
  }

  /** 其他内容里的外链条目 */
  private otherEntries(): Array<LinkEntry> {
    return [
      new LinkEntry('意见反馈', 'https://github.com/yqamm/MuLi/discussion'),
      new LinkEntry('交流群聊', 'https://qm.qq.com/q/jAxpBoc2xq')
    ];
  }

  /** 头部：居中大图标 + 应用名 + 版本 + 简介 */
  @Builder
  headerCard() {
    Column({ space: 8 }) {
      Image($r('app.media.app_logo'))
        .width(76)
        .height(76)
        .objectFit(ImageFit.Cover)
        .borderRadius(20)
        .draggable(false)

      Text('沐哩 MuLi')
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))

      Text(`版本 ${AppVersion.value()} · 鸿蒙原生第三方哔哩哔哩`)
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))

      Text('一款面向 HarmonyOS 的第三方哔哩哔哩客户端，使用 ArkTS / ArkUI 原生开发。')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .padding({ left: 8, right: 8, top: 2 })
    }
    .width('100%')
    .padding({ top: 22, bottom: 22, left: 14, right: 14 })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
  }

  /** 链接卡片单行 */
  @Builder
  linkCardView(card: LinkCard) {
    Row({ space: 10 }) {
      Image(card.image)
        .width(46)
        .height(46)
        .borderRadius(12)
        .objectFit(ImageFit.Cover)
        .draggable(false)

      Column({ space: 3 }) {
        Text(card.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text(card.desc)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (card.url.length > 0) {
          Text(this.shortLink(card.url))
            .fontSize(11)
            .fontColor($r('app.color.brand_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (card.url.length > 0) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('app.color.text_tertiary')])
      }
    }
    .width('100%')
    .padding(12)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.confirmOpen(card.title, card.url);
    })
  }

  /** 链接分组：标题 + 卡片列表 */
  @Builder
  linkSection(title: string, cards: Array<LinkCard>) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .padding({ left: 4 })

      Column() {
        ForEach(cards, (card: LinkCard, idx: number) => {
          this.linkCardView(card)
          if (idx < cards.length - 1) {
            Divider()
              .strokeWidth(0.5)
              .color($r('app.color.divider'))
              .margin({ left: 68, right: 12 })
          }
        }, (card: LinkCard) => `${card.title}_${card.url}`)
      }
      .width('100%')
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius(CARD_RADIUS)
      .clip(true)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 其他内容里的外链行：icon + 名称 + 右箭头，点击确认后用系统浏览器打开 */
  @Builder
  externalRow(entry: LinkEntry) {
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
      this.confirmOpen(entry.label, entry.url);
    })
  }

  /** 展开行：条目名 + 右侧箭头，整行可点 */
  @Builder
  expandRow(label: string, key: string) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Blank()
      SymbolGlyph(this.expandedKey === key ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
        .fontSize(14)
        .fontColor([$r('app.color.text_tertiary')])
    }
    .width('100%')
    .height(48)
    .padding({ left: 14, right: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.toggle(key);
    })
  }

  @Builder
  rowDivider() {
    Divider()
      .strokeWidth(0.5)
      .color($r('app.color.divider'))
      .margin({ left: 14, right: 14 })
  }

  /** 特别声明展开内容 */
  @Builder
  statementContent() {
    Text('本应用所有内容均来自哔哩哔哩公开接口，版权归原作者与平台所有；' +
      '登录态仅保存在本机，不经过任何第三方服务器。')
      .fontSize(12)
      .lineHeight(19)
      .fontColor($r('app.color.text_secondary'))
      .padding({ left: 14, right: 14, bottom: 14 })
      .width('100%')
  }

  /** 项目帮助展开内容 */
  @Builder
  helpersContent() {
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
    .padding({ top: 2, bottom: 10 })
  }

  /** 开源协议展开内容 */
  @Builder
  licenseContent() {
    Text('本项目采用 Apache License 3.0 协议开源。')
      .fontSize(12)
      .lineHeight(19)
      .fontColor($r('app.color.text_secondary'))
      .padding({ left: 14, right: 14, bottom: 14 })
      .width('100%')
  }

  /** 其他内容：意见反馈 / 交流群聊（外链）+ 特别声明 / 项目帮助 / 开源协议（下拉展开） */
  @Builder
  otherCard() {
    Column() {
      ForEach(this.otherEntries(), (entry: LinkEntry, idx: number) => {
        this.externalRow(entry)
        if (idx < this.otherEntries().length - 1) {
          this.rowDivider()
        }
      }, (entry: LinkEntry) => entry.label)

      this.rowDivider()

      this.expandRow('特别声明', 'statement')
      if (this.expandedKey === 'statement') {
        this.statementContent()
      }
      this.rowDivider()

      this.expandRow('项目帮助', 'helpers')
      if (this.expandedKey === 'helpers') {
        this.helpersContent()
      }
      this.rowDivider()

      this.expandRow('开源协议', 'license')
      if (this.expandedKey === 'license') {
        this.licenseContent()
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(CARD_RADIUS)
    .clip(true)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    HdsNavDestination() {
      Scroll(this.scroller) {
        Column({ space: 12 }) {
          Row()
            .width('100%')
            .height(SUBPAGE_TOP_SPACE + this.statusBarH)

          this.headerCard()
          this.linkSection('开发者库', AUTHOR_CARD)
          this.linkSection('本项目库', DEV_REPO)
          this.linkSection('自荐项目-个人开发，仅供学习', RECOMMENDED)

          Column({ space: 6 }) {
            Text('其他内容')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .padding({ left: 4 })
            this.otherCard()
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Text('沐哩 MuLi · Powered by HarmonyOS')
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .padding({ top: 12, bottom: 32 })
        }
        .width('100%')
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .backgroundColor($r('app.color.bg_page'))
    }
    .titleBar({
      avoidLayoutSafeArea: true,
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
    .bindToScrollable([this.scroller])
    .backgroundColor($r('app.color.bg_page'))
  }
}
