import { PiPWindow } from '@kit.ArkUI';
import { VideoPlayer } from './VideoPlayer';
import { PiPRegistry } from './PiPRegistry';
import { BackgroundPlaybackTask } from './BackgroundPlaybackTask';
import { VideoOpenParam } from '../model/BiliModels';

/**
 * PiP 交接阶段（V2.3.0，对照 Pilink PiPManager 的交接状态机）。
 *
 * IDLE             没有小窗托管
 * ADOPTED          页面已销毁，播放器与小窗交给这里继续放
 * HANDBACK_REQUESTED 用户在小窗点了「还原」：暂不释放，等页面把画面接回去
 * RESUMED          页面已接回播放器（或超时无主），收尾结束
 */
const PHASE_IDLE: string = 'IDLE';
const PHASE_ADOPTED: string = 'ADOPTED';
const PHASE_HANDBACK: string = 'HANDBACK_REQUESTED';
const PHASE_RESUMED: string = 'RESUMED';

/** 还原回全屏时给页面留的接回窗口（ms）；超时无页面认领才真的释放 */
const HANDBACK_GRACE_MS: number = 3000;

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
  private static phase: string = PHASE_IDLE;
  private static handbackTimer: number = -1;
  /** 进小窗那一条的路由参数：还原时要按它重新压一个播放页回来（页面 pop 后已销毁，没有原页可退化） */
  private static restoreParam: VideoOpenParam | undefined = undefined;
  /** 导航宿主（Index）注册的「重新打开播放页」回调 */
  private static restoreNavigator: ((param: VideoOpenParam) => void) | null = null;

  /** 导航宿主注册还原导航：panelActionRestore 时由这里压入新的播放页 */
  static setRestoreNavigator(nav: ((param: VideoOpenParam) => void) | null): void {
    PiPHost.restoreNavigator = nav;
  }  /** 页面把播放权交出来：之后这个页面可以安全销毁，小窗继续跟着这里的播放器走 */
  static adopt(pageId: string, controller: PiPWindow.PiPController, player: VideoPlayer,
    stopTask: () => void, param?: VideoOpenParam): void {
    PiPHost.discard();
    PiPHost.pageId = pageId;
    PiPHost.controller = controller;
    PiPHost.player = player;
    PiPHost.stopTask = stopTask;
    PiPHost.phase = PHASE_ADOPTED;
    // 旧页面马上销毁：摘掉它挂在播放器上的回调，否则状态 / 进度回调还会打到失效的页面实例上
    player.clearCallbacks();
    PiPHost.restoreParam = param !== undefined && param.bvid.length > 0
      ? new VideoOpenParam(param.bvid, param.aid, param.cid) : undefined;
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
        // 用户点了「还原」：小窗关掉是为了把画面交回播放页，不能立刻把播放器释放，
        // 否则页面回来时播放器已经没了（表现就是回来变成冻帧 / 从头重播）。
        if (reason === 'panelActionRestore') {
          PiPHost.beginHandback();
          return;
        }
        PiPHost.discard();
      }
    });
  }

  /** 进入交接期：给页面一小段时间认领，超时无主再释放 */
  private static beginHandback(): void {
    PiPHost.phase = PHASE_HANDBACK;
    if (PiPHost.handbackTimer !== -1) {
      clearTimeout(PiPHost.handbackTimer);
      PiPHost.handbackTimer = -1;
    }
    // 播放页是 pop 后销毁的（LaunchMode.NEW_INSTANCE），不存在「同一页面回来认领」，
    // 所以这里的还原必须由导航宿主压一个新的 VideoPage，再由新页按 bvid 认领托管的播放器。
    // 先把超时兜底挂上再压页：路由 push 有可能同步把新页 aboutToAppear 跑完（claim 会清掉它），
    // 顺序反了就会出现「claim 时 timer 还没赋值 → timer 残留」。
    PiPHost.handbackTimer = setTimeout(() => {
      PiPHost.handbackTimer = -1;
      if (PiPHost.phase === PHASE_HANDBACK) {
        console.info('MuLiPiP handback timeout, discard');
        PiPHost.discard();
      }
    }, HANDBACK_GRACE_MS);
    const param: VideoOpenParam | undefined = PiPHost.restoreParam;
    const nav: ((param: VideoOpenParam) => void) | null = PiPHost.restoreNavigator;
    if (param !== undefined && nav !== null) {
      console.info(`MuLiPiP handback push page bvid=${param.bvid}`);
      try {
        nav(new VideoOpenParam(param.bvid, param.aid, param.cid));
      } catch (err) {
        console.warn(`MuLiPiP handback push failed: ${String(err)}`);
      }
    } else {
      console.info(`MuLiPiP handback no navigator/param bvid=${param === undefined ? 'none' : param.bvid}`);
    }
  }

  /**
   * 新播放页认领托管中的播放器（P0-4 接线）。
   *
   * 还原时页面已被 pop 销毁，新页带着同样的 bvid 压回来；这里按 bvid 把旧播放器交出去，
   * 并把归属改成新页、清掉已经 STOPPED 的旧控制器。返回 undefined 表示没有可认领的托管。
   */
  static claimHandback(param: VideoOpenParam, newPageId: string): VideoPlayer | undefined {
    const player: VideoPlayer | undefined = PiPHost.player;
    const held: VideoOpenParam | undefined = PiPHost.restoreParam;
    if (player === undefined || held === undefined) {
      return undefined;
    }
    const handbackPhase: boolean = PiPHost.phase === PHASE_HANDBACK;
    if (!handbackPhase || param.bvid.length === 0 || param.bvid !== held.bvid) {
      return undefined;
    }
    if (PiPHost.handbackTimer !== -1) {
      clearTimeout(PiPHost.handbackTimer);
      PiPHost.handbackTimer = -1;
    }
    const oldPage: string = PiPHost.pageId;
    const controller: PiPWindow.PiPController | undefined = PiPHost.controller;
    PiPHost.controller = undefined;
    PiPHost.player = undefined;
    PiPHost.stopTask = null;
    PiPHost.pageId = newPageId;
    PiPHost.phase = PHASE_RESUMED;
    PiPHost.restoreParam = undefined;
    PiPRegistry.release(oldPage);
    // 长时任务归属一起转给新页：否则新页在后台时以为没登记，任务会被旧页的销毁收掉
    BackgroundPlaybackTask.transfer(oldPage, newPageId);
    if (controller !== undefined) {
      try {
        controller.off('stateChange');
      } catch (err) {
        // 已回收时忽略
      }
    }
    console.info(`MuLiPiP handback claimed bvid=${param.bvid} old=${oldPage} new=${newPageId}`);
    return player;
  }

  /**
   * 播放页回来认领：取消释放倒计时并标记交接完成。
   * 返回 true 表示确实有一个托管中的播放器可接回（页面可继续用它而不是重建）。
   */
  static notifyHandback(pageId: string): boolean {
    if (PiPHost.pageId.length === 0 || PiPHost.player === undefined) {
      return false;
    }
    if (pageId.length > 0 && pageId !== PiPHost.pageId) {
      // 不是原来那一个页面（旧页面已销毁）：无法接回旧播放器，让它按正常流程收尾
      return false;
    }
    if (PiPHost.handbackTimer !== -1) {
      clearTimeout(PiPHost.handbackTimer);
      PiPHost.handbackTimer = -1;
    }
    PiPHost.phase = PHASE_RESUMED;
    console.info(`MuLiPiP handback requested page=${PiPHost.pageId}`);
    return true;
  }

  /** 画面已重新挂上（surface 重建完成）：交接收尾，播放器仍归页面所有 */
  static onPageSurfaceRecreated(pageId: string): void {
    if (PiPHost.pageId.length === 0 || pageId !== PiPHost.pageId) {
      return;
    }
    console.info(`MuLiPiP surface recreated page=${pageId} phase=${PiPHost.phase}`);
    // 页面已经把画面接回去了：播放器归页面继续用，这里只解除托管
    PiPHost.releaseOwnership();
  }

  /** 解除托管但不释放播放器（页面已接回） */
  private static releaseOwnership(): void {
    if (PiPHost.handbackTimer !== -1) {
      clearTimeout(PiPHost.handbackTimer);
      PiPHost.handbackTimer = -1;
    }
    const pageId: string = PiPHost.pageId;
    PiPHost.controller = undefined;
    PiPHost.player = undefined;
    PiPHost.stopTask = null;
    PiPHost.pageId = '';
    PiPHost.phase = PHASE_IDLE;
    PiPHost.restoreParam = undefined;
    PiPRegistry.release(pageId);
  }

  /** 当前交接阶段（诊断用） */
  static phaseOf(): string {
    return PiPHost.phase;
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
    if (PiPHost.handbackTimer !== -1) {
      clearTimeout(PiPHost.handbackTimer);
      PiPHost.handbackTimer = -1;
    }
    const controller: PiPWindow.PiPController | undefined = PiPHost.controller;
    const player: VideoPlayer | undefined = PiPHost.player;
    const stopTask: (() => void) | null = PiPHost.stopTask;
    const pageId: string = PiPHost.pageId;
    PiPHost.controller = undefined;
    PiPHost.player = undefined;
    PiPHost.stopTask = null;
    PiPHost.pageId = '';
    PiPHost.phase = PHASE_IDLE;
    PiPHost.restoreParam = undefined;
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
