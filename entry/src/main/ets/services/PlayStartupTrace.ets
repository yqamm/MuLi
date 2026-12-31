import { http } from '@kit.NetworkKit';

/**
 * 起播链路埋点（V2.3.0，对照 Pilink PlayStartupTrace）。
 *
 * 目的：把「点开到出画面、再到出声」从体感变成可量化的阶段耗时，
 * 排障时一条日志就能看出卡在哪一段（取地址 / 初始化解码 / 等首帧 / 等音轨）。
 *
 * 阶段顺序：
 *   entryTap -> sourceReady -> initialized -> prepared -> firstFrame -> audioOut
 * 超时则由播放器内部标 stall（首帧看门狗 / 停帧自救）。
 *
 * 全程只写日志与内存，不上传、不落盘；页面退出后下一次 begin 自动重置。
 */
const TAG = 'MuLiTrace';

/** 阶段名常量（字符串字面量在 ArkTS 里做 Map key 没问题，这里留常量避免拼写漂移） */
export class TraceStage {
  static readonly ENTRY: string = 'entryTap';
  static readonly SOURCE: string = 'sourceReady';
  static readonly INITIALIZED: string = 'initialized';
  static readonly PREPARED: string = 'prepared';
  static readonly FIRST_FRAME: string = 'firstFrame';
  static readonly AUDIO_OUT: string = 'audioOut';
  static readonly STALL: string = 'stall';
  static readonly FALLBACK: string = 'fallback';
}

interface StageMark {
  name: string;
  at: number;
}

/** 单次起播链路（一次 begin 对应一个 traceId） */
export class PlayStartupTrace {
  private static id: number = 0;
  private static traceId: number = 0;
  private static bvid: string = '';
  private static qn: number = 0;
  private static ttfbMs: number = -1;
  private static startedAt: number = 0;
  private static lastAt: number = 0;
  private static marks: Array<StageMark> = [];
  /** 首帧到出声的连续稳态观测：最近一次出声时刻与停帧计数 */
  private static audioOutMs: number = -1;
  private static stallCount: number = 0;
  private static logged: boolean = false;

  /** 开始一次起播链路（页面拿到 bvid 时调用） */
  static begin(bvid: string, qn: number): void {
    PlayStartupTrace.id++;
    PlayStartupTrace.traceId = PlayStartupTrace.id;
    PlayStartupTrace.bvid = bvid;
    PlayStartupTrace.qn = qn;
    PlayStartupTrace.ttfbMs = -1;
    PlayStartupTrace.marks = [];
    PlayStartupTrace.audioOutMs = -1;
    PlayStartupTrace.stallCount = 0;
    PlayStartupTrace.logged = false;
    const now: number = Date.now();
    PlayStartupTrace.startedAt = now;
    PlayStartupTrace.lastAt = now;
    PlayStartupTrace.mark(TraceStage.ENTRY);
  }

  static currentQn(qn: number): void {
    PlayStartupTrace.qn = qn;
  }

  static noteTtfb(ms: number): void {
    if (ms >= 0) {
      PlayStartupTrace.ttfbMs = ms;
    }
  }

  /**
   * 打一个阶段点。重复阶段只保留第一次（例如 prepared 可能因重建再来一次，
   * 起播链路以第一次为准），但 audioOut 允许覆盖为实际出声时刻。
   */
  static mark(stage: string): void {
    const now: number = Date.now();
    PlayStartupTrace.lastAt = now;
    for (let i = 0; i < PlayStartupTrace.marks.length; i++) {
      if (PlayStartupTrace.marks[i].name === stage) {
        return;
      }
    }
    const mark: StageMark = { name: stage, at: now };
    PlayStartupTrace.marks.push(mark);
    if (stage === TraceStage.AUDIO_OUT) {
      PlayStartupTrace.audioOutMs = now;
    } else if (stage === TraceStage.STALL) {
      PlayStartupTrace.stallCount++;
    }
  }

  static traceIdOf(): number {
    return PlayStartupTrace.traceId;
  }

  /** 某阶段的相对耗时（ms）；未发生返回 -1 */
  private static offsetOf(stage: string): number {
    for (let i = 0; i < PlayStartupTrace.marks.length; i++) {
      if (PlayStartupTrace.marks[i].name === stage) {
        return PlayStartupTrace.marks[i].at - PlayStartupTrace.startedAt;
      }
    }
    return -1;
  }

  /** 最近一次阶段点距 begin 的毫秒数（-1 表示还没 begin） */
  static sinceLast(): number {
    if (PlayStartupTrace.startedAt === 0) {
      return -1;
    }
    return PlayStartupTrace.lastAt - PlayStartupTrace.startedAt;
  }

  /**
   * 汇总一行：`MuLiTrace #id bvid=... qn=... ttfb=.. source=.. prepared=.. firstFrame=.. audioOut=.. stall=..`
   * 首帧（audioOut - firstFrame）单独给出，验收口径是 ≤300ms。
   */
  static summary(): string {
    const first: number = PlayStartupTrace.offsetOf(TraceStage.FIRST_FRAME);
    const audio: number = PlayStartupTrace.offsetOf(TraceStage.AUDIO_OUT);
    const gap: number = first >= 0 && audio >= 0 ? audio - first : -1;
    return `#${PlayStartupTrace.traceId} bvid=${PlayStartupTrace.bvid} qn=${PlayStartupTrace.qn} ` +
      `ttfb=${PlayStartupTrace.ttfbMs} source=${PlayStartupTrace.offsetOf(TraceStage.SOURCE)} ` +
      `prepared=${PlayStartupTrace.offsetOf(TraceStage.PREPARED)} firstFrame=${first} ` +
      `audioOut=${audio} audioGap=${gap} stall=${PlayStartupTrace.stallCount}`;
  }

  /** 首帧到达时打一条；日志只打一次（trace 结束后不再刷屏） */
  static logSummary(): void {
    if (PlayStartupTrace.logged || PlayStartupTrace.traceId === 0) {
      return;
    }
    PlayStartupTrace.logged = true;
    console.info(`${TAG} ${PlayStartupTrace.summary()}`);
  }

  /** 对外主动打印（页面在首帧/出声任一事件后在合适时机调一次） */
  static flush(): void {
    PlayStartupTrace.logSummary();
  }
}

/**
 * 播放地址的 TTFB 探测（Pilink probeMediaTtfb 的同口径实现）。
 *
 * 只发一个 `Range: bytes=0-0` 的请求，量「发起到收到响应头」的时间；
 * 超时或非 2xx 返回 -1，由调用方决定是否放弃这条线路。
 * 探测本身不计入 B 站接口风控（打的是 CDN 直链），也不带 cookie。
 */
export async function probeMediaTtfb(url: string, timeoutMs: number = 4000): Promise<number> {
  if (url.length === 0) {
    return -1;
  }
  const request: http.HttpRequest = http.createHttp();
  const startedAt: number = Date.now();
  try {
    await request.request(url, {
      method: http.RequestMethod.GET,
      header: {
        'Range': 'bytes=0-0',
        'Referer': 'https://www.bilibili.com/'
      },
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs,
      expectDataType: http.HttpDataType.STRING
    });
    const cost: number = Date.now() - startedAt;
    PlayStartupTrace.noteTtfb(cost);
    return cost;
  } catch (err) {
    console.warn(`${TAG} probe ttfb failed: ${String(err)}`);
    return -1;
  } finally {
    request.destroy();
  }
}
