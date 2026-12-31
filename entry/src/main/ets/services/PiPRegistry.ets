/**
 * 画中画窗口归属登记（V2.1.5）。
 *
 * 系统侧同一时刻只认一个画中画窗口，但播放页可以有多份实例（A 压 B、随机连播、僵尸页面），
 * 每份都有自己的 PiPController。实测现象：B 起小窗时 A 的窗口还在，
 * 系统继续显示 A 那一版画面（已经不再刷新，看起来「小窗卡死」），
 * 而 A 的播放器仍在后台出声 —— 用户听到的正是「上一个视频的声音」，却看不到它的画面。
 *
 * 这里做一次归属收敛：谁要起小窗，就先把上一任的窗口停掉，再把自己登记进来。
 */
export class PiPRegistry {
  private static owner: string = '';
  /** 上一任持有者的「关窗」回调：只保存一个，够用且不会互相引用导致页面泄漏 */
  private static stopper: (() => void) | null = null;

  /** 接管小窗归属：先把别人的窗口关掉 */
  static takeOver(id: string, stopper: () => void): void {
    if (id.length === 0) {
      return;
    }
    if (PiPRegistry.owner.length > 0 && PiPRegistry.owner !== id && PiPRegistry.stopper !== null) {
      const previous: () => void = PiPRegistry.stopper;
      PiPRegistry.stopper = null;
      try {
        previous();
      } catch (err) {
        // 上一任已经销毁时回调会抛，忽略即可
      }
    }
    PiPRegistry.owner = id;
    PiPRegistry.stopper = stopper;
  }

  /** 页面销毁时释放；只有自己还持有归属才清，避免把后来者挤掉 */
  static release(id: string): void {
    if (PiPRegistry.owner !== id) {
      return;
    }
    PiPRegistry.owner = '';
    PiPRegistry.stopper = null;
  }

  /**
   * 小窗当前是否归本页所有（V2.1.7）。
   *
   * 页面实例可能有多份，僵尸自检 / 播放权抢占 / 设置变更都会走到 stopPiP；
   * 如果不看归属就关窗，旧页面会把新页面刚起的小窗掐掉 ——
   * 用户看到的就是「小窗刚出来就冻住 / 直接消失」。
   */
  static isOwner(id: string): boolean {
    return id.length > 0 && PiPRegistry.owner === id;
  }

  /** 当前归属页（诊断用） */
  static ownerPage(): string {
    return PiPRegistry.owner;
  }
}
