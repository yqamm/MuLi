import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BiliCookie, BiliHttp, J, MultipartFile } from './BiliHttp';
import { CommentPicture } from './CommentService';

const TAG = 'MuLiCommentImage';

/** 评论配图上限：b 站官方规定一条评论最多 9 张 */
export const COMMENT_PICTURE_MAX: number = 9;
/** 上传前把长边压到这个尺寸以内：手机原图动辄 4000px，直传既慢又容易被判超限 */
const UPLOAD_MAX_EDGE: number = 1600;
/** JPEG 质量：82 在「看得清」和「体积小」之间比较均衡 */
const UPLOAD_QUALITY: number = 82;

/**
 * 评论配图上传（V2.1.8）。
 *
 * 流程：
 * 1. 相册选中图片 → 读出字节；
 * 2. 用 ImageKit 解成 PixelMap，长边压到 1600px 以内，重编码成 JPEG（原图 8~12MB → 通常 200~500KB）；
 * 3. multipart POST `/x/dynamic/feed/draw/upload_bfs`（file_up + category=daily + biz=new_dyn + csrf）；
 * 4. 返回的 image_url 就是评论里要存的网络地址。
 *
 * 关键点：**不在本地留副本**——上传成功后只用返回的 https 地址，
 * 展示、预览、下载都走网络图，符合「存在形式为网络图片，不在本地产生缓存」的要求。
 */
export class CommentImageService {
  static async upload(uri: string): Promise<CommentPicture> {
    if (!BiliCookie.isLogin() || BiliCookie.csrf().length === 0) {
      throw new Error('请先登录后再发表带图评论');
    }
    const bytes: ArrayBuffer = await CommentImageService.compressedBytes(uri);
    if (bytes.byteLength === 0) {
      throw new Error('这张图片读不出来，换一张试试');
    }
    const fields: Record<string, string> = {};
    fields['category'] = 'daily';
    fields['biz'] = 'new_dyn';
    fields['csrf'] = BiliCookie.csrf();
    const file: MultipartFile = new MultipartFile();
    file.field = 'file_up';
    file.filename = `muli_${Date.now()}.jpg`;
    file.mime = 'image/jpeg';
    file.data = bytes;
    const body: Record<string, Object> = await BiliHttp.postMultipart(
      BiliHttp.API_HOST, '/x/dynamic/feed/draw/upload_bfs', fields, file,
      'https://www.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      console.warn(`${TAG} upload failed code=${code} msg=${message}`);
      if (code === -101) {
        throw new Error('登录态已失效，请重新登录');
      }
      throw new Error(message.length > 0 && message !== '0' ? `图片上传失败：${message}` : `图片上传失败（${code}）`);
    }
    const data: Record<string, Object> = J.obj(body, 'data');
    let url: string = J.str(data, 'image_url');
    url = url.replace(/^http:/, 'https:');
    if (url.startsWith('//')) {
      url = `https:${url}`;
    }
    if (url.length === 0) {
      throw new Error('图片上传成功但没有拿到地址');
    }
    const pic: CommentPicture = new CommentPicture();
    pic.url = url;
    pic.width = J.num(data, 'image_width');
    pic.height = J.num(data, 'image_height');
    console.info(`${TAG} uploaded ${url} ${pic.width}x${pic.height} bytes=${bytes.byteLength}`);
    return pic;
  }

  /** 读图 → 压缩；压缩失败退回原字节（至少能传上去，不让用户白选一张） */
  private static async compressedBytes(uri: string): Promise<ArrayBuffer> {
    let raw: ArrayBuffer = new ArrayBuffer(0);
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat: fs.Stat = fs.statSync(file.fd);
      raw = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, raw);
    } catch (err) {
      console.warn(`${TAG} read image failed: ${String(err)}`);
      return new ArrayBuffer(0);
    } finally {
      fs.closeSync(file);
    }
    if (raw.byteLength === 0) {
      return raw;
    }
    let source: image.ImageSource | undefined = undefined;
    let pixel: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      source = image.createImageSource(raw);
      const info: image.ImageInfo = await source.getImageInfo();
      let width: number = info.size.width;
      let height: number = info.size.height;
      if (width <= 0 || height <= 0) {
        return raw;
      }
      const longEdge: number = Math.max(width, height);
      if (longEdge > UPLOAD_MAX_EDGE) {
        const scale: number = UPLOAD_MAX_EDGE / longEdge;
        width = Math.max(1, Math.round(width * scale));
        height = Math.max(1, Math.round(height * scale));
      }
      pixel = await source.createPixelMap({ desiredSize: { width: width, height: height } });
      packer = image.createImagePacker();
      const out: ArrayBuffer = await packer.packToData(pixel, {
        format: 'image/jpeg',
        quality: UPLOAD_QUALITY
      });
      return out;
    } catch (err) {
      console.warn(`${TAG} compress failed, upload raw: ${String(err)}`);
      return raw;
    } finally {
      if (packer !== undefined) {
        packer.release();
      }
      if (pixel !== undefined) {
        pixel.release();
      }
      if (source !== undefined) {
        source.release();
      }
    }
  }
}
