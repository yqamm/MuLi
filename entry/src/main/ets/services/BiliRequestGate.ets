/**
 * 集中式请求门控（V2.3.0，对照 Pilink BiliRequestGate）。
 *
 * 目的：把散落在各 Service 里的「1.6s 退避 / 重试」收拢到一处，
 * 给所有 B 站接口统一套上：
 *   1) 并发上限（MAX_CONCURRENCY）—— 列表页一次并发太多接口会被 -352 风控；
 *   2) 最小请求间隔（MIN_INTERVAL_MS）—— 避免瞬时突发；
 *   3) 风控冷却期（noteRisk）—— 命中 -352 / -412 / -799 后指数退避；
 *   4) 高优先级插队（markStartupBurst）—— 起播链路（playurl / 详情 / 字幕）优先放行。
 *
 * 实现是无依赖的纯队列：acquire() 拿到令牌才发请求，release() 归还。
 * 调用方用 try/finally 保证归还；就算抛异常也不会把并发槽位泄漏。
 */
const TAG = 'MuLiGate';

/** 同时最多几个在途请求 */
const MAX_CONCURRENCY: number = 6;
/** 两次请求之间的最小间隔（ms） */
const MIN_INTERVAL_MS: number = 80;
/** 风控冷却基数（ms）：第一次命中冷却 1.5s，之后每次翻倍，封顶 15s */
const RISK_COOLDOWN_BASE_MS: number = 1500;
const RISK_COOLDOWN_MAX_MS: number = 15000;

/** 请求优先级：数值越大越先放行 */
export class RequestPriority {
  static readonly LOW: number = 0;
  static readonly NORMAL: number = 1;
  static readonly HIGH: number = 2;
}

interface Waiter {
  priority: number;
  resolve: () => void;
}

export class BiliRequestGate {
  private static active: number = 0;
  private static waiters: Array<Waiter> = [];
  private static lastReleaseAt: number = 0;
  private static cooldownUntil: number = 0;
  private static riskStreak: number = 0;
  /** 起播突发：短窗口内允许更多高优先级请求（对照 Pilink markStartupBurst） */
  private static startupBurstUntil: number = 0;
  private static burstLimit: number = MAX_CONCURRENCY;

  /**
   * 申请一个并发槽位。返回的 Promise resolve 后即可发请求，用完必须 release()。
   * 如果当前在风控冷却期内，会等到冷却结束再放行（不直接失败）。
   */
  static acquire(priority: number = RequestPriority.NORMAL): Promise<void> {
    const now: number = Date.now();
    if (now < BiliRequestGate.cooldownUntil) {
      // 冷却期内：排队等冷却结束，而不是立刻放行
      return new Promise<void>((resolve: () => void) => {
        const waitMs: number = BiliRequestGate.cooldownUntil - now;
        const wait: Waiter = {
          priority: priority,
          resolve: () => {
            BiliRequestGate.enqueue(priority, resolve);
          }
        };
        setTimeout(() => {
          BiliRequestGate.waiters.push(wait);
          BiliRequestGate.pump();
        }, waitMs);
      });
    }
    return new Promise<void>((resolve: () => void) => {
      BiliRequestGate.enqueue(priority, resolve);
    });
  }

  private static enqueue(priority: number, resolve: () => void): void {
    // 高优先级插到队首（保持同优先级 FIFO）
    if (priority > RequestPriority.NORMAL) {
      let insertAt: number = 0;
      while (insertAt < BiliRequestGate.waiters.length &&
        BiliRequestGate.waiters[insertAt].priority >= priority) {
        insertAt++;
      }
      BiliRequestGate.waiters.splice(insertAt, 0, { priority: priority, resolve: resolve });
    } else {
      BiliRequestGate.waiters.push({ priority: priority, resolve: resolve });
    }
    BiliRequestGate.pump();
  }

  /** 归还槽位：唤醒下一个等待者 */
  static release(): void {
    if (BiliRequestGate.active > 0) {
      BiliRequestGate.active--;
    }
    BiliRequestGate.lastReleaseAt = Date.now();
    BiliRequestGate.pump();
  }

  private static limitNow(): number {
    const now: number = Date.now();
    if (now < BiliRequestGate.startupBurstUntil) {
      return BiliRequestGate.burstLimit;
    }
    return MAX_CONCURRENCY;
  }

  private static pump(): void {
    const now: number = Date.now();
    if (now < BiliRequestGate.cooldownUntil) {
      return;
    }
    while (BiliRequestGate.waiters.length > 0 && BiliRequestGate.active < BiliRequestGate.limitNow()) {
      const sinceLast: number = now - BiliRequestGate.lastReleaseAt;
      if (BiliRequestGate.lastReleaseAt > 0 && sinceLast < MIN_INTERVAL_MS) {
        // 还没到最小间隔：稍后再试，不阻塞队列
        const delay: number = MIN_INTERVAL_MS - sinceLast;
        setTimeout(() => {
          BiliRequestGate.pump();
        }, delay);
        return;
      }
      const waiter: Waiter | undefined = BiliRequestGate.waiters.shift();
      if (waiter === undefined) {
        return;
      }
      BiliRequestGate.active++;
      waiter.resolve();
    }
  }

  /**
   * 记录一次风控命中（-352 / -412 / -799 等）：进入指数退避冷却。
   * 冷却期内的 acquire 会等到冷却结束再放行，避免越撞越死。
   */
  static noteRisk(code: number): void {
    if (!BiliRequestGate.isRiskCode(code)) {
      return;
    }
    BiliRequestGate.riskStreak++;
    const backoff: number = Math.min(
      RISK_COOLDOWN_BASE_MS * Math.pow(2, Math.min(BiliRequestGate.riskStreak - 1, 4)),
      RISK_COOLDOWN_MAX_MS);
    BiliRequestGate.cooldownUntil = Date.now() + backoff;
    console.warn(`${TAG} risk ${code} streak=${BiliRequestGate.riskStreak} cooldown=${backoff}ms`);
  }

  /** 一次成功响应：风控连击清零 */
  static noteSuccess(): void {
    if (BiliRequestGate.riskStreak > 0) {
      BiliRequestGate.riskStreak = 0;
    }
    BiliRequestGate.cooldownUntil = 0;
  }

  /** 是否属于风控错误码 */
  static isRiskCode(code: number): boolean {
    return code === -352 || code === -412 || code === -799 || code === -509 || code === -500;
  }

  /**
   * 起播突发窗口（对照 Pilink markStartupBurst）：
   * 播放页起播阶段（详情 / playurl / 字幕）需要一口气发几个请求，
   * 这里临时放宽并发上限，窗口过期自动恢复。
   */
  static markStartupBurst(ms: number = 2000): void {
    BiliRequestGate.startupBurstUntil = Date.now() + Math.max(0, ms);
    BiliRequestGate.burstLimit = MAX_CONCURRENCY + 4;
  }

  /** 当前是否在冷却期（诊断用） */
  static inCooldown(): boolean {
    return Date.now() < BiliRequestGate.cooldownUntil;
  }
}
