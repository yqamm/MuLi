/**
 * 单路播放守卫（V2.1.4 补充）。
 *
 * 现象：偶尔会出现「两段视频同时在播」——一个在页面里、一个在看不见的地方
 * （典型来源：小窗被关掉后播放没停住，或者被新页面盖住的播放页暂停没生效）。
 * 声音叠在一起，用户在页面上按暂停也停不掉那一路，只能杀进程。
 *
 * 做法：每个播放页在 aboutToAppear 里领一个 ownerId 并登记「被抢占时怎么停」的回调；
 * 真正开始播放时 claim 一次 —— claim 会把**其它**登记过的播放页统统按住。
 * 页面销毁时 release。这样无论哪条路径漏了暂停，都还有一层兜底：
 * 同一时刻只可能有一路在播。
 */
export class PlaybackGuard {
  /** 登记表：ownerId → 抢占回调 */
  private static kickers: Map<string, () => void> = new Map<string, () => void>();
  private static seq: number = 0;
  /** 当前持有播放权的那一页（仅用于排查，不参与逻辑） */
  private static activeId: string = '';

  /** 领一个 id 并登记回调；返回的 id 后续用于 claim / release */
  static acquire(kick: () => void): string {
    PlaybackGuard.seq++;
    const id: string = `muli-player-${PlaybackGuard.seq}-${Date.now()}`;
    PlaybackGuard.kickers.set(id, kick);
    return id;
  }

  /** 页面销毁：撤销登记（回调里引用的对象马上就没用了，不撤会一直留在表里） */
  static release(id: string): void {
    if (id.length === 0) {
      return;
    }
    PlaybackGuard.kickers.delete(id);
    if (PlaybackGuard.activeId === id) {
      PlaybackGuard.activeId = '';
    }
  }

  /** 我这边要（或正在）出声：把其它播放页按住 */
  static claim(id: string): void {
    if (id.length === 0) {
      return;
    }
    PlaybackGuard.activeId = id;
    PlaybackGuard.kickers.forEach((kick: () => void, key: string) => {
      if (key === id) {
        return;
      }
      try {
        kick();
      } catch (err) {
        console.warn(`MuLi PlaybackGuard kick failed: ${String(err)}`);
      }
    });
  }
}
