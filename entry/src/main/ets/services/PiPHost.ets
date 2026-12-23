import { PiPWindow } from '@kit.ArkUI';
import { VideoPlayer } from './VideoPlayer';
import { PiPRegistry } from './PiPRegistry';

/**
 * 播放页销毁后接管画中画（V2.1.6）。
 *
 * 「按一次返回 = 起小窗 + 退回上一级」要求播放页先消失、小窗还要继续放，
 * 所以页面在 aboutToDisappear 里把自己的播放器和 PiPController 交给这里托管。
 * 用户把窗口拖进垃圾桶 / 点关闭时，由这里把播放器、残留音轨和长时任务一起收干净——
 * 否则就会复现「桌面还在放上一个视频的声音」。
 */
export class PiPHost {
  private static controller: PiPWindow.PiPController | undefined = undefined;
  private static player: VideoPlayer | undefined = undefined;
  private static stopTask: (() => void) | null = null;
  private static pageId: string = '';

  /** 页面把播放权交出来：之后这个页面可以安全销毁，小窗继续跟着这里的播放器走 */
  static adopt(pageId: string, controller: PiPWindow.PiPController, player: VideoPlayer,
    stopTask: () => void): void {
    PiPHost.discard();
    PiPHost.pageId = pageId;
    PiPHost.controller = controller;
    PiPHost.player = player;
    PiPHost.stopTask = stopTask;
    console.info(`MuLiPiP host adopt page=${pageId}`);
    // 小窗归属一并转到托管方（V2.1.7）：页面走后如果归属空着，旧页面实例就能再次接管、
    // 把这个正在播的小窗顶掉。窗口真正关闭时由 discard 释放归属。
    PiPRegistry.takeOver(pageId, () => {
      PiPHost.discard();
    });
    try {
      // 旧页面挂的监听先摘掉：页面马上要销毁，回调里引用的状态都失效了
      controller.off('stateChange');
    } catch (err) {
      // 监听已被系统回收时忽略
    }
    controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
      console.info(`MuLiPiP host state=${state} reason=${reason}`);
      if (state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
        PiPHost.discard();
      }
    });
  }

  /** 接管中的窗口是否还在（页面回来时可以据此判断要不要捡回播放器） */
  static isHolding(): boolean {
    return PiPHost.player !== undefined;
  }

  static holderPage(): string {
    return PiPHost.pageId;
  }

  /** 收尾：停窗、停播放器与音轨、停长时任务。重复调用无副作用 */
  static discard(): void {
    const controller: PiPWindow.PiPController | undefined = PiPHost.controller;
    const player: VideoPlayer | undefined = PiPHost.player;
    const stopTask: (() => void) | null = PiPHost.stopTask;
    const pageId: string = PiPHost.pageId;
    PiPHost.controller = undefined;
    PiPHost.player = undefined;
    PiPHost.stopTask = null;
    PiPHost.pageId = '';
    PiPRegistry.release(pageId);
    if (controller !== undefined) {
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
        controller.off('controlPanelActionEvent');
      } catch (err) {
        // 已回收时忽略
      }
      controller.stopPiP().catch(() => {
        // 窗口已经不在时忽略
      });
    }
    if (player !== undefined) {
      player.pause();
      player.release();
    }
    if (stopTask !== null) {
      try {
        stopTask();
      } catch (err) {
        // 页面上下文已失效时忽略
      }
    }
  }
}