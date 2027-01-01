import { HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit';
import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { pasteboard } from '@kit.BasicServicesKit';

/**
 * 通用网页二级页的路由参数（路由 name = 'webLink'）。
 *
 * 评论里的链接点开后都走这个页面：url 是目标地址，title 是标题栏文案。
 * 参数类放在本文件里 export，由 Index / VideoPage 直接 import 使用。
 */
export class WebLinkParam {
  url: string = '';
  title: string = '';
}

/**
 * 通用网页二级页（路由 name = 'webLink'）。
 *
 * 用 HdsNavDestination 承载标题栏 + Web 组件加载 param.url。
 * 标题栏右侧的分享按钮弹出自定义选择弹窗：
 * - 系统分享：systemShare.ShareController.show，纯文本 payload（title = 页面标题，content = url）；
 * - 浏览器打开：context.openLink(url, { appLinkingOnly: false })，失败时回退提示。
 */
@Component
export struct WebLinkPage {
  pathStack: NavPathStack | undefined = undefined;
  param: WebLinkParam = new WebLinkParam();
  /** 状态栏高度（vp），由 Index 传入；保留给集成方按需调整顶部留白 */
  statusBarH: number = 0;
  private controller: webview.WebviewController = new webview.WebviewController();

  /** 标题栏主标题：param.title 为空时兜底显示「网页」 */
  private pageTitle(): string {
    return this.param.title.length > 0 ? this.param.title : '网页';
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
    } catch (err) {
      // 提示失败不影响主流程
    }
  }

  /** 系统分享：标题用页面标题，内容用链接；失败时复制一份链接兜底 */
  private async systemShareLink(): Promise<void> {
    const url: string = this.param.url;
    if (url.length === 0) {
      this.toast('链接为空，无法分享');
      return;
    }
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: this.pageTitle(),
        content: url
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      try {
        const paste: pasteboard.PasteData =
          pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url);
        await pasteboard.getSystemPasteboard().setData(paste);
        this.toast('链接已复制，可粘贴分享');
      } catch (nested) {
        this.toast('分享未完成，请手动分享');
      }
    }
  }

  /** 浏览器打开：appLinkingOnly = false，允许用系统浏览器处理普通 http(s) 链接 */
  private openInBrowser(): void {
    const url: string = this.param.url;
    if (url.length === 0) {
      this.toast('链接为空，无法打开');
      return;
    }
    try {
      const context: common.UIAbilityContext = this.context();
      context.openLink(url, { appLinkingOnly: false }).catch((err: Object) => {
        console.warn(`MuLiWebLink openLink failed: ${String(err)}`);
        this.toast('打开浏览器失败');
      });
    } catch (err) {
      this.toast('打开浏览器失败');
    }
  }

  /** 分享选择弹窗（系统分享 / 浏览器打开），用系统 AlertDialog 居中直接弹窗 */
  private showShareDialog(): void {
    this.getUIContext().showAlertDialog({
      title: '分享',
      message: this.param.url,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '系统分享',
        action: () => {
          this.systemShareLink();
        }
      },
      secondaryButton: {
        value: '浏览器打开',
        action: () => {
          this.openInBrowser();
        }
      }
    });
  }

  build() {
    HdsNavDestination() {
      Column() {
        Web({ src: this.param.url, controller: this.controller })
          .width('100%')
          .layoutWeight(1)
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .mixedMode(MixedMode.All)
          .onErrorReceive(() => {
            this.toast('页面加载失败，请检查网络后重试');
          })
      }
      .width('100%')
      .height('100%')
    }
    .titleBar({
      avoidLayoutSafeArea: true,
      content: {
        title: { mainTitle: this.pageTitle() },
        menu: {
          value: [
            {
              content: {
                icon: $r('sys.symbol.share'),
                label: '分享',
                action: () => {
                  this.showShareDialog();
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
        }
      }
    })
    .hideBackButton(false)
    .titleMode(HdsNavDestinationTitleMode.MINI)
    // 去除底部遮蔽层：让 Web 内容铺满到屏幕最底沿（底部手势条/导航区），
    // 否则底部会露出一条 bg_page 底色。顶部保留标题栏，因此只放开 BOTTOM。
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
    .backgroundColor($r('app.color.bg_page'))
  }
}
