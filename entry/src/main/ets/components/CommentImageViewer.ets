import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { CommentPicture } from '../services/CommentService';

const TAG = 'MuLiImageViewer';

/**
 * 评论配图全屏预览（V2.1.8）。
 *
 * - 单击评论里的图片打开，左右滑动看同一条评论下的其它图（最多 9 张）；
 * - 左上角「当前 / 总数」，右上角分享、下载；
 * - 点图片本身关闭（不额外放关闭按钮，避免和页码抢位置）。
 *
 * 图片一律是网络地址（评论接口给的 hdslb 图床），下载 / 分享时临时落到 cacheDir，
 * 不进入应用相册缓存，也不会被评论列表复用为本地缓存。
 */
@Component
export struct CommentImageViewer {
  @Prop images: Array<CommentPicture> = [];
  @Prop startIndex: number = 0;
  /** 状态栏高度：顶部页码与按钮要让开系统状态栏 */
  @Prop topInset: number = 0;
  onClose: () => void = () => {
  };
  @State index: number = 0;
  @State busy: boolean = false;
  private swiper: SwiperController = new SwiperController();

  aboutToAppear(): void {
    const last: number = Math.max(0, this.images.length - 1);
    this.index = Math.max(0, Math.min(this.startIndex, last));
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1800 });
    } catch (err) {
      // 无 UI 上下文时忽略
    }
  }

  private current(): CommentPicture {
    if (this.index >= 0 && this.index < this.images.length) {
      return this.images[this.index];
    }
    return new CommentPicture();
  }

  /** 下载网络图到应用缓存并返回 file:// 地址（分享 / 保存相册共用） */
  private async cacheImage(): Promise<string> {
    const url: string = this.current().url;
    if (url.length === 0) {
      throw new Error('图片地址为空');
    }
    const request: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        header: {
          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
          'Referer': 'https://www.bilibili.com/'
        },
        connectTimeout: 10000,
        readTimeout: 20000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (response.responseCode !== 200) {
        throw new Error(`图片下载失败（${response.responseCode}）`);
      }
      const buffer: ArrayBuffer = response.result as ArrayBuffer;
      if (buffer === undefined || buffer.byteLength === 0) {
        throw new Error('图片下载失败：内容为空');
      }
      const dir: string = `${this.context().cacheDir}/comment_img`;
      try {
        await fs.mkdir(dir, true);
      } catch (err) {
        // 目录已存在
      }
      const path: string = `${dir}/muli_${Date.now()}.jpg`;
      const file: fs.File = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, buffer);
      } finally {
        await fs.close(file);
      }
      return path;
    } finally {
      request.destroy();
    }
  }

  /** 下载到相册：走系统「保存资源」对话框，不需要申请相册写权限 */
  private async download(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const path: string = await this.cacheImage();
      const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(this.context());
      const config: photoAccessHelper.PhotoCreationConfig = {
        title: `MuLi_${Date.now()}`,
        fileNameExtension: 'jpg',
        photoType: photoAccessHelper.PhotoType.IMAGE
      };
      // 注意：必须是带 authority 的 file uri（file://bundleName/...），
      // 早前手拼 `file://` + 绝对路径会让保存对话框刚拉起就被系统回收。
      const srcUri: string = fileUri.getUriFromPath(path);
      const uris: Array<string> = await helper.showAssetsCreationDialog([srcUri], [config]);
      if (uris.length === 0) {
        this.toast('已取消保存');
        return;
      }
      const source: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
      try {
        const target: fs.File = await fs.open(uris[0], fs.OpenMode.READ_WRITE);
        try {
          await fs.copyFile(source.fd, target.fd);
        } finally {
          await fs.close(target);
        }
      } finally {
        await fs.close(source);
      }
      this.toast('图片已保存到相册');
    } catch (err) {
      console.warn(`${TAG} download failed: ${String(err)}`);
      this.toast(err instanceof Error ? err.message : '保存失败');
    } finally {
      this.busy = false;
    }
  }

  /** 分享：优先分享图片文件，失败退回分享图片链接 */
  private async share(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      let filePath: string = '';
      try {
        filePath = await this.cacheImage();
      } catch (err) {
        filePath = '';
      }
      if (filePath.length > 0) {
        try {
          const record: systemShare.SharedRecord = {
            utd: uniformTypeDescriptor.UniformDataType.IMAGE,
            uri: `file://${filePath}`,
            title: 'MuLi 评论图片'
          };
          const data: systemShare.SharedData = new systemShare.SharedData(record);
          const controller: systemShare.ShareController = new systemShare.ShareController(data);
          await controller.show(this.context(), {
            previewMode: systemShare.SharePreviewMode.DEFAULT,
            selectionMode: systemShare.SelectionMode.SINGLE
          });
          return;
        } catch (err) {
          console.warn(`${TAG} share image failed: ${String(err)}`);
        }
      }
      const text: string = this.current().url;
      if (text.length === 0) {
        this.toast('没有可分享的图片');
        return;
      }
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: 'MuLi 评论图片',
        content: text
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`${TAG} share failed: ${String(err)}`);
      this.toast('分享未完成');
    } finally {
      this.busy = false;
    }
  }

  @Builder
  topIcon(symbol: Resource, tap: () => void) {
    Row() {
      SymbolGlyph(symbol)
        .fontSize(19)
        .fontColor([Color.White])
    }
    .width(38)
    .height(38)
    .justifyContent(FlexAlign.Center)
    .borderRadius(19)
    .backgroundColor('#4D000000')
    .onClick(tap)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Swiper(this.swiper) {
        ForEach(this.images, (pic: CommentPicture, i: number) => {
          Image(pic.url)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
            .onClick(() => {
              this.onClose();
            })
        }, (pic: CommentPicture, i: number) => `viewer_${i}_${pic.url.length}`)
      }
      .index(this.index)
      .loop(false)
      .indicator(false)
      .width('100%')
      .height('100%')
      .onChange((index: number) => {
        this.index = index;
      })

      // 顶部：页码（左上） + 分享 / 下载（右上）
      Row() {
        Text(`${this.index + 1}/${this.images.length}`)
          .fontSize(13)
          .fontColor(Color.White)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .backgroundColor('#66000000')
          .borderRadius(14)

        Blank()

        if (this.busy) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(Color.White)
            .margin({ right: 10 })
        } else {
          this.topIcon($r('sys.symbol.share'), () => {
            this.share();
          })
        }
        Row()
          .width(8)
        this.topIcon($r('sys.symbol.arrow_down_circle'), () => {
          this.download();
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topInset + 10 })
      .alignItems(VerticalAlign.Center)
      // 顶部条自身不接点击，空白处的点击交给下面的图片（点图关闭）
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}
