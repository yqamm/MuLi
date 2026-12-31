import { componentSnapshot } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';

/**
 * 画中画静帧兜底（P0-4，对照 Pilink VideoPlayerController.grabStillToFile / capturePipStill）。
 *
 * 进小窗或小窗还原时，画面要等 surface 重新挂上才有内容；在手上有「最近一帧」时先铺图，
 * 用户看到的就是正在播的那一格而不是黑屏 / 封面。候选：componentSnapshot 截画布 → JPEG 编码落盘。
 * 低于 BLANK_STILL_BYTES 视为纯黑空帧（Pilink 同口径 12000 字节），不采用。
 */
const BLANK_STILL_BYTES: number = 12000;
const STILL_QUALITY: number = 88;

export class PiPStill {
  /** 当前可作为兜底的静帧路径（跨页面实例：小窗还原的新页据此铺底） */
  private static currentPath: string = '';

  static latestPath(): string {
    return PiPStill.currentPath;
  }

  static clear(): void {
    PiPStill.currentPath = '';
  }

  /** 截图并落盘，返回文件路径；拿不到有效画面时返回空串（调用方退回封面占位） */
  static async capture(context: common.UIAbilityContext, componentId: string): Promise<string> {
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      pixelMap = await componentSnapshot.get(componentId);
      if (pixelMap === undefined || pixelMap === null) {
        return '';
      }
      packer = image.createImagePacker();
      const option: image.PackingOption = { format: 'image/jpeg', quality: STILL_QUALITY };
      const data: ArrayBuffer = await packer.packing(pixelMap, option);
      if (data === undefined || data === null || data.byteLength < BLANK_STILL_BYTES) {
        console.info(`MuLiPiP still blank bytes=${data === undefined || data === null ? -1 : data.byteLength}`);
        return '';
      }
      const dir: string = `${context.cacheDir}/pip_still`;
      fs.mkdirSync(dir, true);
      const path: string = `${dir}/still_${Date.now()}.jpg`;
      const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, data);
      fs.closeSync(file);
      const previous: string = PiPStill.currentPath;
      PiPStill.currentPath = path;
      if (previous.length > 0 && previous !== path) {
        try {
          fs.unlinkSync(previous);
        } catch (err) {
          // 上一张已被清理时忽略
        }
      }
      console.info(`MuLiPiP still captured bytes=${data.byteLength} path=${path}`);
      return path;
    } catch (err) {
      console.warn(`MuLiPiP still failed: ${String(err)}`);
      return '';
    } finally {
      if (packer !== undefined) {
        packer.release().catch(() => {
          // 释放失败时忽略
        });
      }
      if (pixelMap !== undefined) {
        pixelMap.release().catch(() => {
          // 释放失败时忽略
        });
      }
    }
  }
}
