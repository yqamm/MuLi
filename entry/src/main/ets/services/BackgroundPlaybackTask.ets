import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 「音频播放」长时任务单例（V2.1.7）。
 *
 * 之前的实现是每个播放页实例各记一份 backgroundRunning：
 * 退到桌面时，留在栈里的旧页面也会响应 'muli_app_background' 去申请长时任务，
 * 系统同一时刻只允许一条同类型任务 —— 后申请的直接失败（日志里是
 * `MuLi background task failed: [object Object]`，错误码都没打出来）；
 * 而先申请成功的那条又会被某个旧页面在 onHidden / 僵尸自检里停掉。
 * 结果就是：小窗已经起来了，长时任务却没了 —— 进程被系统挂起，画面冻在第一帧、
 * 声音也断掉；或者旧的播放器反而还在后台出声。
 *
 * 这里收敛成进程内唯一的一份：谁需要谁登记为 owner，第一个 owner 负责真正启动，
 * 只有最后一个 owner 释放时才停任务。页面销毁 / 小窗关掉都只释放自己的那一份，
 * 不会误伤还在用小窗的页面。
 */
export class BackgroundPlaybackTask {
  /** 当前需要后台播放的页面（按 pageId 记账） */
  private static owners: Set<string> = new Set<string>();
  private static running: boolean = false;
  private static starting: boolean = false;
  private static agent: WantAgent | undefined = undefined;
  /** 启动时用过的上下文：停止时页面可能已经销毁，不能再问页面要 context */
  private static ctx: common.UIAbilityContext | undefined = undefined;

  static isRunning(): boolean {
    return BackgroundPlaybackTask.running;
  }

  static hasOwner(owner: string): boolean {
    return BackgroundPlaybackTask.owners.has(owner);
  }

  /** 把一个 owner 的占用转给另一个（小窗还原压回新播放页时，后台任务归新页继续持有） */
  static transfer(fromOwner: string, toOwner: string): void {
    if (fromOwner.length === 0 || toOwner.length === 0 || fromOwner === toOwner) {
      return;
    }
    if (!BackgroundPlaybackTask.owners.has(fromOwner)) {
      return;
    }
    BackgroundPlaybackTask.owners.delete(fromOwner);
    BackgroundPlaybackTask.owners.add(toOwner);
    console.info(`MuLi background task owner transferred ${fromOwner} -> ${toOwner}`);
  }

  /**
   * 确保长时任务在跑；返回本页是否可以认为「后台播放已受保护」。
   * owner 登记是幂等的，同一页面重复调用不会重复启动。
   */
  static async ensure(owner: string, ctx: common.UIAbilityContext): Promise<boolean> {
    BackgroundPlaybackTask.owners.add(owner);
    if (BackgroundPlaybackTask.running) {
      return true;
    }
    // 另一个页面正在启动：它起来之后所有 owner 都受益，这里不必再抢一次
    if (BackgroundPlaybackTask.starting) {
      return true;
    }
    BackgroundPlaybackTask.starting = true;
    try {
      BackgroundPlaybackTask.ctx = ctx;
      const want: Want = {
        bundleName: ctx.abilityInfo.bundleName,
        abilityName: ctx.abilityInfo.name
      };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
      BackgroundPlaybackTask.agent = agent;
      BackgroundPlaybackTask.running = true;
      console.info(`MuLi background task started owners=${BackgroundPlaybackTask.owners.size}`);
      return true;
    } catch (err) {
      // 打全错误码：以前 String(err) 只有一个 [object Object]，线上完全看不出失败原因
      const be: BusinessError = err as BusinessError;
      console.warn(`MuLi background task failed: code=${be.code} msg=${be.message}`);
      return false;
    } finally {
      BackgroundPlaybackTask.starting = false;
    }
  }

  /** 释放本页的占用；最后一个 owner 走了才真的停任务 */
  static async release(owner: string): Promise<void> {
    BackgroundPlaybackTask.owners.delete(owner);
    if (BackgroundPlaybackTask.owners.size > 0) {
      console.info(`MuLi background task kept: owners=${BackgroundPlaybackTask.owners.size}`);
      return;
    }
    if (!BackgroundPlaybackTask.running) {
      return;
    }
    BackgroundPlaybackTask.running = false;
    BackgroundPlaybackTask.agent = undefined;
    const ctx: common.UIAbilityContext | undefined = BackgroundPlaybackTask.ctx;
    if (ctx === undefined) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
      console.info('MuLi background task stopped');
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      console.warn(`MuLi background task stop failed: code=${be.code} msg=${be.message}`);
    }
  }
}