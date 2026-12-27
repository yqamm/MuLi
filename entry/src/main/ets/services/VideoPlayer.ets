import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BiliHttp } from './BiliHttp';
import { PlayStartupTrace, TraceStage } from './PlayStartupTrace';

const TAG = 'MuLiPlayer';
/**
 * AVPlayer 错误码归一（P0-3，对照 Pilink 的 errText / codeOf）。
 *
 * 系统 / 解码器给的是一串数字码，直接抛给用户既看不懂也没法判断要不要重试；
 * 这里把常见码翻成「用户能理解 + 能决定重试或换源」的短句，未收录的码保留原始数字。
 */
const PLAYER_ERROR_TEXT: Record<number, string> = {
  5400101: '播放器资源不足，请稍后重试',
  5400102: '当前状态不支持该操作，请重试',
  5400103: '网络或数据读写异常，请检查网络后重试',
  5400104: '播放超时，请检查网络后重试',
  5400105: '播放器服务异常，请重新进入播放页',
  5400106: '不支持的音视频格式',
  5400107: '音频输出被其他应用占用',
  5400108: '播放参数无效，请重试',
  5400109: '播放器状态异常，请重试'
};

/** 等首帧的兜底时长（ms）：超过就先出声，宁可早一点响，也不能整段静音 */
const AUDIO_GRACE_MS: number = 1600;
/** 「进度在走、画面没出来」的判定时长（ms）：命中即认为视频轨/画布异常 */
const STALL_MS: number = 8000;
/**
 * 用户拖动进度条后的「音画保护期」（ms，V2.1.7）。
 *
 * 音轨是独立播放器，seek 之后解码器要几百毫秒到一两秒才真正落到目标位置；
 * 这段时间里自动对齐如果继续按「超过 400ms 就 seek」工作，会把刚接上的声音反复拽回去，
 * 用户听到的就是「拖完进度条先静音 2~3 秒，然后断断续续」。
 * 保护期内不做自动对齐，只由 seekDone / 延迟续播把声音接回来。
 */
const SEEK_AUDIO_HOLD_MS: number = 3500;
/** 音轨 seek 完成后延迟起播（ms）：给解码器一点时间真正落到目标位置 */
const AUDIO_RESUME_DELAY_MS: number = 260;
/** 自动音画对齐的最小间隔（ms）：太频繁会让声音一顿一顿 */
const AUDIO_ALIGN_INTERVAL_MS: number = 2000;
/** 自动音画对齐的容差（ms）：超过才纠正，小偏差交给播放器自己追（保留旧口径，用于停帧恢复等场景） */
const AUDIO_ALIGN_TOLERANCE_MS: number = 600;
/**
 * 音频管线时基差补偿（ms，V2.3.0，对照 Pilink 的 150ms 偏置）。
 *
 * 音轨解码 → 音频渲染管线本身约 150ms 延迟，`audio.currentTime` 读到的位置
 * 与耳朵听到的声音有一个系统性的偏移；不补偿就会把正常的声音判成「超前」而反复回拉。
 * 该值先按默认 150ms 落地，后续按机型日志（logDriftSample）标定，不硬写死成别的值。
 */
const AUDIO_PIPELINE_BIAS_MS: number = 150;
/** 非对称死区（ms）：音频超前判定阈值 / 落后判定阈值。超前更容易被听出来，所以更紧 */
const AUDIO_AHEAD_TOLERANCE_MS: number = 450;
const AUDIO_BEHIND_TOLERANCE_MS: number = 600;
/** 连拍确认：连续 N 次同向超阈才真正 seek，避免单次抖动反复拽音轨 */
const AUDIO_ALIGN_CONFIRM_COUNT: number = 3;
/** 连拍确认的采样间隔（ms）：发现超阈后加快采样确认 */
const AUDIO_ALIGN_CONFIRM_MS: number = 300;
/** 漂移采样日志的最小间隔（ms）：避免每 100ms 的 timeUpdate 都刷日志 */
const AUDIO_DRIFT_LOG_INTERVAL_MS: number = 2000;
/**
 * 「视频真的在前进」的判定窗口（ms，V2.2.2 补充）。
 *
 * timeUpdate 默认 100ms 一次，但缓冲 / 解码卡住时它仍按原位置反复上报，
 * 只有**位置变了**才算前进；超过这个窗口没有前进就认为画面停住了。
 */
const VIDEO_ADVANCE_WINDOW_MS: number = 600;
/** 播放途中画面停住的判定时长（ms）：超过就先收声，等画面恢复再对齐接回 */
const FREEZE_DETECT_MS: number = 900;
/** 画面停住后原地自救的间隔（ms）与最多尝试次数 */
const FREEZE_RECOVER_INTERVAL_MS: number = 1500;
const FREEZE_RECOVER_MAX: number = 2;
/** 停住超过该时长仍未恢复：交回页面回落单文件 */
const FREEZE_FALLBACK_MS: number = 6500;
/** 中途卡滞看门狗的轮询间隔（ms） */
const PROGRESS_WATCH_INTERVAL_MS: number = 300;
/**
 * 缓冲提示的延迟显示（ms，V2.2.3 补充）。
 * 起播后 / 恢复播放瞬间播放器可能上报一次极短的 BUFFERING_START，界面转圈一闪而过，
 * 用户看到的就是「音视频都播起来了，还挂着一小段缓冲中」。缓冲持续超过这个时长才通知页面显示。
 */
const BUFFERING_SHOW_DELAY_MS: number = 350;

/**
 * AVPlayer 封装（只负责播放器本身，不碰 UI）。
 *
 * 关键约束：
 * - 必须在 surfaceId 就绪后再 prepare，否则首帧无处输出（黑屏）；
 * - bilibili 的 mp4 直链带时效签名，请求需要 Referer / UA，这里用 setMediaSource 带上自定义头，
 *   若机型拒绝带头的 MediaSource，则回落成 player.url 直连（多数 CDN 允许无 Referer 直取）。
 */
export class VideoPlayer {
  private player: media.AVPlayer | undefined = undefined;
  /**
   * 音轨播放器（V2.1.5）。
   *
   * b 站的高清档走 DASH：视频轨与音轨是两条独立地址，AVPlayer 一次只能挂一个源。
   * 于是画面交给主播放器，声音交给这条只出声的副播放器，两者按进度对齐 ——
   * 这是「登录后能看 1080P」的前提（单文件 mp4 分支最高只给到 720P）。
   */
  private audioPlayer: media.AVPlayer | undefined = undefined;
  private audioPrepared: boolean = false;
  /** 音轨正在创建 / 设源（V2.1.7）：视频 'prepared' 与并行预挂两处都会调 prepareAudio，靠它去重 */
  private audioStarting: boolean = false;
  /** 上一次音画对齐的时刻（ms）：对齐太频繁会让声音一顿一顿的 */
  private audioSyncedAt: number = 0;
  private pendingAudioUrl: string = '';
  private surfaceId: string = '';
  private prepared: boolean = false;
  /** 正在 prepare 中（onLoad 与兜底轮询可能同时触发 attachSurface，需去重） */
  private preparing: boolean = false;
  private pendingUrl: string = '';
  private disposed: boolean = false;
  private generation: number = 0;
  /**
   * 音轨代次（V2.1.6）。
   *
   * 踩坑：`prepareAudio` 是异步的（releaseAudio → createAVPlayer → setMediaSource 三次 await），
   * 这段时间里如果换集 / 退出页面 / 切清晰度，旧分支醒来后仍会把自己的播放器写进 `audioPlayer`，
   * 把新音轨挤成孤儿 —— 孤儿没有人 release，就一直在后台出声。
   * 用户听到的「退出播放还有一小段声音」「小窗卡死却放着上一个视频的音频」都是它。
   * 因此每次换源 / 释放都让代次自增，异步分支醒来先比对代次，不符就当场把创建出来的播放器销毁。
   */
  private audioGeneration: number = 0;
  /** 首帧是否已送到显示模块：画面没出来之前不启动音轨（V2.1.6） */
  private videoRendering: boolean = false;
  /** 音轨闸门：首帧事件到达（或等满 AUDIO_GRACE_MS）后才开放 */
  private audioGateOpen: boolean = false;
  private audioGraceTimer: number = -1;
  private stallTimer: number = -1;
  /** 音画保护期截止时刻（ms）：用户拖动进度条后的一段时间内不做自动对齐（V2.1.7） */
  private audioAlignHoldUntil: number = 0;
  /**
   * 视频保持窗口截止时刻（ms，V2.3.0）：
   * 用户拖动 / 冷 seek 后，画面位置会短暂停住等待新关键帧；
   * 这段时间内 checkVideoProgress 的停帧判定必须让路，否则会被误判成「画面卡死」并触发自救。
   */
  private videoHoldUntil: number = 0;
  /** seek 看门狗：超过该时长仍未从 seek 中恢复，尝试重新对齐 / 交回页面 */
  private videoSeekTimeoutTimer: number = -1;
  /** 音频预热截止时刻（ms，V2.3.0）：冷 seek 后音轨落地前不开放 audioGateOpen */
  private audioWarmupUntil: number = 0;
  /** 对齐方向：-1 = 音频落后（需向前追），1 = 音频超前（需回拉），0 = 未定；用于连拍确认 */
  private audioAlignDir: number = 0;
  /** 连续同向超阈的采样计数（V2.3.0 连拍确认） */
  private audioAlignStreak: number = 0;
  /** 上一次写漂移采样日志的时刻（ms） */
  private lastDriftLogAt: number = 0;
  /** 稳态观测：最近一次 seek 的目标位置与落地时刻（用于验收「seek 落地偏差 <100ms」） */
  private lastSeekTarget: number = -1;
  private lastSeekAt: number = 0;
  private lastSeekLandingDeviation: number = -1;
  /** 连拍确认的补采样定时器（V2.3.0） */
  private alignConfirmTimer: number = -1;
  /** 延迟续播音轨的定时器：seek 完成后把被播放器停掉的音轨接回来（V2.1.7） */
  private audioResumeTimer: number = -1;
  /** 已在 seek 后的续播里重试过的次数：避免无限重试 */
  private audioResumeRetry: number = 0;
  /**
   * 视频是否真的在前进（V2.2.2 补充）：最近一次「位置发生变化的 timeUpdate」的时刻。
   *
   * 之前音轨闸门只看 startRenderFrame：首帧送到显示模块就开声，可首帧之后画面解码 /
   * 缓冲跟不上时，音频照播、视频卡 2~3 秒，随后自动对齐又把音频 seek 回视频起点 ——
   * 用户听到的就是「声音先出来、重复播两遍」。现在音频只在 lastAdvanceAt 新鲜时起播 / 续播。
   */
  private lastAdvanceAt: number = 0;
  private lastAdvancePos: number = -1;
  /** 首帧送入的时刻：之后若一直没有位置变化（lastAdvanceAt 仍为 0）也要能判定停帧 */
  private renderStartedAt: number = 0;
  /** 播放途中画面停住后，是否已因此收了声 */
  private freezeHeld: boolean = false;
  private freezeSince: number = 0;
  private freezeRecoverTries: number = 0;
  private freezeLastRecoverAt: number = 0;
  /** 中途卡滞看门狗（interval） */
  private progressTimer: number = -1;
  /**
   * 画面是否在等数据（V2.2.2 补充）：起播等首帧、播放中缓冲、停帧自救期间为 true。
   * 页面据此显示「加载中 / 缓冲中」转圈，用户能分清是网络慢还是真卡死。
   */
  private bufferingActive: boolean = false;
  /** 画布重建前的进度：重建播放器后要回到原位，不能跳回 0 秒 */
  private restorePositionMs: number = 0;
  private released: boolean = false;
  /** 实例序号（V2.1.6 诊断用）：日志里区分「哪个播放器在说话」，孤儿实例一眼可见 */
  static seq: number = 0;
  private instId: number = VideoPlayer.seq++;
  /** 已收到的首帧次数（诊断用） */
  private frameCount: number = 0;
  /**
   * 诊断用（2.1.9）：所有还没 release 的播放器实例。
   *
   * 「回桌面后放着很早以前视频的音频」意味着某个实例的音轨还活着，
   * 而它所属的页面可能早就不在树上了。把实例登记下来，日志里能一眼看出
   * 谁在播、谁没释放，而不是靠猜。
   */
  static registry: Array<VideoPlayer> = [];

  /**
   * 诊断 + 兜底用（2.1.9）：所有创建过、还没 release 成功的音轨播放器。
   *
   * 踩坑：`audio.release()` 偶尔会 reject（设备忙）。那条被拒的 AVPlayer 变成孤儿——
   * 没有任何对象引用它，却还在解码出声，用户听到的就是「很早以前那个视频的声音」。
   * 把它登记下来，起播前把所有**不是自己**的音轨摁停，孤儿也就再响不起来了。
   */
  static audioRegistry: Array<media.AVPlayer> = [];

  private static silenceOtherAudio(self: media.AVPlayer | undefined): void {
    VideoPlayer.audioRegistry.forEach((other: media.AVPlayer) => {
      if (other === self) {
        return;
      }
      try {
        if (other.state === 'playing') {
          other.pause().catch(() => {
          });
        }
      } catch (err) {
        // 已释放的实例直接跳过
      }
    });
  }

  constructor() {
    VideoPlayer.registry.push(this);
  }

  /** 诊断用：一个实例当前状态的单行描述 */
  private diagLine(): string {
    const v: string = this.player === undefined ? 'none' : this.player.state;
    const a: media.AVPlayer | undefined = this.audioPlayer;
    const au: string = a === undefined ? 'none' : a.state;
    return `#${this.instId} v=${v} a=${au} pos=${this.positionMs} released=${this.released}`;
  }

  /** 把 AVPlayer 错误码翻成用户可读的一句话（P0-3 错误码归一） */
  static errorText(code: number): string {
    const mapped: string | undefined = PLAYER_ERROR_TEXT[code];
    return mapped !== undefined ? mapped : `播放失败（${code}）`;
  }

  /** 诊断用：当前所有实例的状态 */
  static dumpAll(): string {
    const parts: Array<string> = [];
    VideoPlayer.registry.forEach((p: VideoPlayer) => {
      const line: string = p.diagLine();
      // 只打还挂着播放器的实例，已彻底释放的不用占日志
      if (line.indexOf('v=none a=none') < 0) {
        parts.push(line);
      }
    });
    return parts.length === 0 ? 'none' : parts.join(' | ');
  }

  /** 播放器状态变化（'playing' / 'paused' / 'completed' 等） */
  onStateChange: (state: string) => void = () => {
  };
  /** 进度（毫秒） */
  onProgress: (positionMs: number, durationMs: number) => void = () => {
  };
  onError: (message: string) => void = () => {
  };
  /** 播放自然结束（单集循环 / 随机连播 / 停止推荐 由页面据此决策） */
  onCompleted: () => void = () => {
  };
  /**
   * 音轨起不来（DASH 音轨 403 / 解码失败）：页面收到后回落到单文件 mp4。
   * 宁可降到 720P 也要有声音，不能让「高清」变成「静音」。
   */
  onAudioFailed: () => void = () => {
  };
  /**
   * 进度在走、画面却始终没出来（V2.1.6）。
   *
   * DASH 视频轨起播后 `timeUpdate` 正常推进、但首帧一直没送到显示模块：
   * 表现就是「有声音、没画面」。页面收到后回落单文件 mp4，宁可 720P 也要有画面。
   */
  onVideoStalled: () => void = () => {
  };
  /** 视频真实分辨率（px）：画面容器按这个比例摆，竖屏才不会上下留大片黑边 */
  onVideoSize: (width: number, height: number) => void = () => {
  };
  /** 画面加载 / 缓冲 / 停帧状态变化（V2.2.2 补充）：true=正在等画面，false=画面已恢复 */
  onBufferingChange: (buffering: boolean) => void = () => {
  };

  /**
   * 摘掉挂在播放器上的页面回调（P0-4 交接用）。
   *
   * 页面销毁把小窗交给 PiPHost 后，页面实例马上失效；若不摘掉回调，
   * 后续 stateUpdate / timeUpdate 还会打到已销毁页面的 @State 上，甚至把新页面认领的播放器
   * 再次写回旧页面的状态里。托管方接管时调用一次，新页面认领后自己重新挂回调。
   */
  clearCallbacks(): void {
    this.onStateChange = () => {
    };
    this.onProgress = () => {
    };
    this.onError = () => {
    };
    this.onCompleted = () => {
    };
    this.onAudioFailed = () => {
    };
    this.onVideoStalled = () => {
    };
    this.onVideoSize = () => {
    };
    this.onBufferingChange = () => {
    };
    this.clearBufferingShowTimer();
    this.bufferingActive = false;
  }

  /** 缓冲提示延迟显示的定时器（V2.2.3 补充）：-1 表示未挂起 */
  private bufferingShowTimer: number = -1;

  private setBuffering(value: boolean): void {
    // V2.2.3：即使内部已是 false 也照样通知页面 —— prepare / release 会把 bufferingActive
    // 直接重置，若页面那边还停在 true（上一集的缓冲提示），这里不通知就会一直挂着「缓冲中…」
    if (!value) {
      this.bufferingActive = false;
      if (this.bufferingShowTimer !== -1) {
        clearTimeout(this.bufferingShowTimer);
        this.bufferingShowTimer = -1;
      }
      this.onBufferingChange(false);
      return;
    }
    if (this.bufferingActive) {
      return;
    }
    this.bufferingActive = true;
    // 缓冲开始：延迟一小段再通知页面，短暂的起播缓冲不再闪出「缓冲中…」
    if (this.bufferingShowTimer !== -1) {
      clearTimeout(this.bufferingShowTimer);
    }
    this.bufferingShowTimer = setTimeout(() => {
      this.bufferingShowTimer = -1;
      if (this.bufferingActive && !this.released) {
        this.onBufferingChange(true);
      }
    }, BUFFERING_SHOW_DELAY_MS);
  }

  /** 清掉挂起的缓冲提示定时器（释放 / 换源时调用） */
  private clearBufferingShowTimer(): void {
    if (this.bufferingShowTimer !== -1) {
      clearTimeout(this.bufferingShowTimer);
      this.bufferingShowTimer = -1;
    }
  }

  /** 当前倍速（0.5 / 0.75 / 1 / 1.25 / 1.5 / 2） */
  private speed: number = 1;
  /**
   * V2.1.9：用户主动暂停意图（由页面在用户显式暂停/播放时同步）。
   * 播放器重建（换画布 / 切清晰度 / 锁屏进小窗）后的 prepared 自动播必须尊重它，
   * 否则「用户暂停 → 锁屏 → 重建播放器」会被自动播覆盖。
   */
  private userPausedByIntent: boolean = false;

  /** 页面在用户显式暂停/播放时同步意图，供 prepared 自动播判断 */
  setUserPausedByIntent(paused: boolean): void {
    this.userPausedByIntent = paused;
  }

  /** 当前播放器上记录的「用户主动暂停」意图（小窗还原交接给新页时沿用） */
  get pausedByIntent(): boolean {
    return this.userPausedByIntent;
  }

  get isPlaying(): boolean {
    return this.player !== undefined && this.player.state === 'playing';
  }

  get positionMs(): number {
    return this.player === undefined ? 0 : Math.max(0, this.player.currentTime);
  }

  get durationMs(): number {
    return this.player === undefined ? 0 : Math.max(0, this.player.duration);
  }

  /** 画布就绪后再调用；若已有待播地址则立刻开始准备 */
  async attachSurface(surfaceId: string): Promise<void> {
    if (surfaceId === undefined || surfaceId === null || surfaceId.length === 0) {
      return;
    }
    const changed: boolean = surfaceId !== this.surfaceId;
    this.surfaceId = surfaceId;
    console.info(`${TAG}[${this.instId}] attachSurface tail=${surfaceId.slice(-6)} changed=${changed} preparing=${this.preparing} prepared=${this.prepared} pending=${this.pendingUrl.length > 0}`);
    if (this.pendingUrl.length === 0) {
      return;
    }
    // onLoad 与兜底轮询可能同时触发，正在准备时只需更新 surfaceId，别重复 prepare（否则会互相 release）
    if (this.preparing) {
      return;
    }
    if (!this.prepared) {
      await this.prepare(this.pendingUrl);
      return;
    }
    // 画布迟到 / 换了画布：prepared 之后已不能改 surfaceId，只能重建播放器把画面接上新画布
    if (changed && this.player !== undefined) {
      // 重建会回到 0 秒，先把进度记下来（V2.1.6：换画布 / 进出小窗不再「重播」）
      this.restorePositionMs = this.positionMs;
      await this.prepare(this.pendingUrl);
    }
  }

  /** 设置播放源并准备（画布未就绪时先记下，等 attachSurface）。audioUrl 非空时同时挂一条音轨 */
  async setSource(url: string, audioUrl: string = ''): Promise<void> {
    // 换源即刻作废旧音轨：任何在途的 createAVPlayer / play 醒来后都会因代次不符而自杀
    this.audioGeneration++;
    this.releaseAudio();
    this.pendingUrl = url;
    this.pendingAudioUrl = audioUrl;
    PlayStartupTrace.mark(TraceStage.SOURCE);
    if (this.surfaceId.length === 0 || this.preparing) {
      return;
    }
    await this.prepare(url);
  }

  private mediaHeaders(): Record<string, string> {
    return {
      'User-Agent': BiliHttp.UA,
      'Referer': 'https://www.bilibili.com/',
      'Origin': 'https://www.bilibili.com'
    };
  }

  private async prepare(url: string): Promise<void> {
    // 音轨地址要在 release 之前抓住：release 会把音轨播放器清掉（pendingAudioUrl 本身保留）
    const audioUrl: string = this.pendingAudioUrl;
    // 重建画布时要回到的进度：release() 会清掉这个字段，先抓在局部
    const restoreTarget: number = this.restorePositionMs;
    await this.release();
    this.preparing = true;
    this.disposed = false;
    this.released = false;
    this.generation++;
    const generation: number = this.generation;
    // release() 已经让音轨代次自增过：这条音轨只属于这次的 generation
    const audioGeneration: number = this.audioGeneration;
    this.videoRendering = false;
    this.audioGateOpen = false;
    this.audioStarting = false;
    this.lastAdvanceAt = 0;
    this.lastAdvancePos = -1;
    this.renderStartedAt = 0;
    this.freezeHeld = false;
    this.freezeSince = 0;
    this.freezeRecoverTries = 0;
    this.freezeLastRecoverAt = 0;
    this.bufferingActive = false;
    // V2.2.3：换源 / 重建时把页面的缓冲提示一并收掉（旧 player 的提示可能还挂着）
    this.onBufferingChange(false);
    this.clearTimers();
    /**
     * 音轨与视频轨**同时**开始准备（V2.1.9）。
     *
     * 之前音轨是在视频 'prepared' 里才 createAVPlayer + setMediaSource，这两步本身要 1~2 秒，
     * 于是「首帧已经出来、闸门也开了，音轨还在建」——用户听到的就是新视频开头一两秒没声音。
     * 2.1.8 只是把调用挪到「视频设完源之后」，仍然排在视频 prepare 后面；
     * 现在放到 release 之后、创建视频播放器之前，两条链并行跑，起播时机仍由首帧闸门控制
     * （见 maybeStartAudio / armAudioGate），不会先出声后出画。
     */
    if (audioUrl.length > 0) {
      this.prepareAudio(audioUrl, audioGeneration);
    }
    let player: media.AVPlayer;
    try {
      player = await media.createAVPlayer();
    } catch (err) {
      this.preparing = false;
      console.error(`${TAG} createAVPlayer failed: ${String(err)}`);
      this.onError('播放器初始化失败');
      return;
    }
    this.player = player;

    // 关键时序（踩过坑）：
    // - surfaceId 只能在 initialized 状态设置；
    // - videoScaleType 只能在 prepared/playing/paused/completed 状态设置，在 initialized 设会报
    //   5400102 "unsupport video scale operation"（该错误经由 error 回调冒泡，会误报成播放失败）。
    // 因此必须「先设源 → 等 initialized 挂画布 → prepare → prepared 时再设缩放模式」。
    player.on('stateChange', (state: media.AVPlayerState) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      console.info(`${TAG} state=${state}`);
      if (state === 'initialized') {
        PlayStartupTrace.mark(TraceStage.INITIALIZED);
        if (this.surfaceId.length > 0) {
          try {
            player.surfaceId = this.surfaceId;
          } catch (err) {
            console.warn(`${TAG} attach surface at initialized failed: ${String(err)}`);
          }
        }
        player.prepare().then(() => {
          console.info(`${TAG} prepare resolved`);
        }).catch((err: BusinessError) => {
          console.error(`${TAG} prepare failed: ${err.code} ${err.message}`);
          this.onError(VideoPlayer.errorText(err.code));
        });
      } else if (state === 'prepared') {
        PlayStartupTrace.mark(TraceStage.PREPARED);
        this.prepared = true;
        this.preparing = false;
        this.applyScaleType(player);
        this.reportVideoSize(player);
        this.onProgress(player.currentTime, player.duration);
        this.onStateChange(state);
        // V2.2.2 补充：已 prepared 但首帧还没送到屏幕 —— 这期间页面显示「加载中」转圈
        if (!this.videoRendering) {
          this.setBuffering(true);
        }
        // 新建的 player 默认是 1.0x，若页面此前设过倍速需重新应用（切清晰度/挂画布会重建 player）
        if (this.speed !== 1) {
          this.applySpeed(player, this.speed);
        }
        // 换画布重建的播放器：回到原来的位置，别让用户以为「重播了」
        // （seek 在本 SDK 里返回 void，不能接 .catch）
        if (restoreTarget > 300) {
          player.seek(Math.max(0, Math.floor(restoreTarget)));
        }
        // V2.1.9：重建播放器后的自动播不能覆盖用户主动暂停
        if (!this.userPausedByIntent) {
          player.play().catch((err: BusinessError) => {
            console.warn(`${TAG} autoplay ignored: ${String(err)}`);
          });
        }
        this.armStallWatchdog(generation, player);
      } else if (state === 'completed') {
        // 播完先把音轨收住，再把决策交给页面（循环 / 连播 / 停止推荐）
        this.pauseAudio();
        this.onStateChange(state);
        this.onCompleted();
      } else if (state === 'playing' || state === 'paused' || state === 'stopped') {
        // 暂停 / 停止时音轨必须立刻闭嘴：它是独立播放器，不会跟着主播放器自己停
        if (state !== 'playing') {
          this.pauseAudio();
          // 用户暂停 / 停止时收起加载提示，别让转圈一直挂在那儿
          if (state === 'paused' || state === 'stopped') {
            this.setBuffering(false);
          }
        } else {
          /**
           * 首帧事件常常比 'playing' 早到几毫秒（startRenderFrame → state=playing）。
           * 那一刻 maybeStartAudio 会因为「主播放器还没进 playing」直接返回，
           * 之后没有别的地方再拉音轨，就成了「画面在动、一直没声音」。
           * 这里补一次，起播时机仍然受首帧闸门约束。
           */
          // V2.2.2 补充：进入 playing 先给一个前进窗口（暂停后恢复时能立刻接声），
          // 并启动「播放途中画面卡住」的看门狗；之后每次位置变化的 timeUpdate 都会刷新窗口。
          // 注意：只有已经渲染过（=暂停后恢复 / 拖动后恢复）才给这个窗口；
          // 首次起播必须等真正的「位置变化 timeUpdate」，否则又会变成音频抢跑。
          if (this.videoRendering) {
            this.lastAdvanceAt = Date.now();
          }
          this.freezeHeld = false;
          this.freezeSince = 0;
          this.armProgressWatch(generation, player);
          this.maybeStartAudio();
        }
        this.onStateChange(state);
      }
    });
    // 首帧真正送到显示模块才算「有画面」：音轨闸门在这里打开（V2.1.6）
    player.on('startRenderFrame', () => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      this.videoRendering = true;
      this.audioGateOpen = true;
      PlayStartupTrace.mark(TraceStage.FIRST_FRAME);
      // V2.2.2 补充：首帧到了，收起「加载中」转圈
      this.setBuffering(false);
      this.renderStartedAt = Date.now();
      this.frameCount++;
      if (this.frameCount <= 3) {
        console.info(`${TAG}[${this.instId}] startRenderFrame #${this.frameCount} gen=${generation} pos=${player.currentTime}`);
      }
      if (this.stallTimer !== -1) {
        clearTimeout(this.stallTimer);
        this.stallTimer = -1;
      }
      this.maybeStartAudio();
    });
    /**
     * 网络缓冲（V2.2.2 补充）：播放器自己会暂停 / 恢复解码，但界面之前毫无表示，
     * 用户分不清是在加载还是卡死了。这里把缓冲状态转给页面画转圈，同时先把独立音轨摁停，
     * 画面恢复前进后由 timeUpdate 的闸门再把它对齐接回来。
     */
    player.on('bufferingUpdate', (infoType: media.BufferingInfoType, value: number) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      if (infoType === media.BufferingInfoType.BUFFERING_START) {
        this.setBuffering(true);
        // V2.2.4：缓冲开始后撤销所有待续播任务，避免延迟回调把音轨重新拉起来
        this.clearAudioResume();
        this.audioResumeRetry = 0;
        this.pauseAudio();
        console.info(`${TAG}[${this.instId}] buffering start pos=${player.currentTime}`);
      } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
        console.info(`${TAG}[${this.instId}] buffering end value=${value}`);
        this.setBuffering(false);
        // V2.2.4：画面缓冲结束、位置恢复前进后，按闸门条件重新起播音轨（仍要求视频在前进）
        this.maybeStartAudio();
      }
    });
    player.on('timeUpdate', (positionMs: number) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      const now: number = Date.now();
      // 只有位置真的变了才算「画面在前进」：缓冲 / 卡滞时 timeUpdate 仍会按原位置反复上报
      if (Math.abs(positionMs - this.lastAdvancePos) >= 1) {
        this.lastAdvancePos = positionMs;
        this.lastAdvanceAt = now;
        // 位置真的在前进：即使没等到 BUFFERING_END，也要把转圈收掉（首帧前交给 startRenderFrame）
        if (this.bufferingActive && this.videoRendering) {
          this.setBuffering(false);
        }
        if (this.freezeHeld) {
          // 画面恢复前进了：把刚才为停帧收掉的音轨对齐接回来
          this.resumeAfterFreeze();
        }
      }
      this.onProgress(Math.max(0, positionMs), Math.max(0, player.duration));
      // 画面在走、音轨却没响（等闸门开放 / 音轨刚 prepared / 停滞后恢复）：此刻才开声
      if (this.audioGateOpen && this.videoRendering && !this.freezeHeld) {
        const pending: media.AVPlayer | undefined = this.audioPlayer;
        if (pending !== undefined && this.audioPrepared && pending.state !== 'playing') {
          this.maybeStartAudio();
        }
      }
      /**
       * 音画对齐（V2.1.7 收紧，V2.3.0 精细化）。
       *
       * 旧实现「每秒一次、偏差超过 400ms 就 seek」在拖动进度条后会连续触发：
       * 音轨的 seek 还没落地，下一次采样又按旧位置算出差值，于是 seek 叠着 seek，
       * 声音听起来就是「先没声、再一顿一顿」。
       * V2.3.0 起改为：保护期内完全不动；之后 2 秒一次采样，带符号偏差 + 管线时基差补偿
       * + 非对称死区 + 连续确认才 seek（见 sampleAudioAlign）。
       */
      this.sampleAudioAlign(positionMs, now);
    });
    player.on('durationUpdate', (durationMs: number) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      this.onProgress(Math.max(0, player.currentTime), Math.max(0, durationMs));
    });
    /**
     * seek 落地（V2.3.0 稳态观测）：记录「seek 落地偏差」，用于验收口径 <100ms，
     * 同时解除视频保持窗口（对照 Pilink 的 enterSeeking → 落地退出）。
     */
    player.on('seekDone', (positionMs: number) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      const landed: number = Math.max(0, positionMs);
      this.videoHoldUntil = 0;
      this.audioAlignHoldUntil = Date.now() + SEEK_AUDIO_HOLD_MS;
      if (this.lastSeekTarget >= 0) {
        this.lastSeekLandingDeviation = Math.abs(landed - this.lastSeekTarget);
        console.info(`${TAG}[${this.instId}] seek done target=${this.lastSeekTarget} landed=${Math.floor(landed)} ` +
          `deviation=${Math.floor(this.lastSeekLandingDeviation)} cost=${Date.now() - this.lastSeekAt}ms`);
      }
    });
    player.on('error', (error: BusinessError) => {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      console.error(`${TAG} error ${error.code} ${error.message}`);
      // 主播放器出错时音轨还在响：那是「只闻其声」的来源，先掐掉
      this.pauseAudio();
      this.onError(VideoPlayer.errorText(error.code));
    });

    // 设源：先用带 Referer/UA 的 MediaSource，被拒则退回直链（多数 CDN 允许无 Referer 直取）
    let sourced: boolean = false;
    try {
      const source: media.MediaSource = media.createMediaSourceWithUrl(url, this.mediaHeaders());
      await player.setMediaSource(source);
      sourced = true;
      console.info(`${TAG} media source accepted`);
    } catch (err) {
      console.warn(`${TAG} media source rejected, fallback to direct url: ${String(err)}`);
    }
    if (!sourced) {
      player.url = url;
    }
  }

  /**
   * 挂音轨（DASH 专用）。
   *
   * 只出声、不接 surface；起播时机与主播放器对齐：主播放器在播就跟着播，
   * 否则等 play() 时一起起。任何一步失败都只降级成「无声」，不影响画面。
   */
  private async prepareAudio(url: string, generation: number): Promise<void> {
    // 视频 'prepared' 分支还会再叫一次：已经在准备就不要再开一条（会互相 release）
    if (this.audioStarting) {
      return;
    }
    this.audioStarting = true;
    await this.releaseAudio();
    // releaseAudio 有 await：醒来先确认「还是我这一代」，否则直接放弃（见 audioGeneration 注释）
    if (url.length === 0 || this.released || generation !== this.audioGeneration) {
      this.audioStarting = false;
      return;
    }
    let audio: media.AVPlayer;
    try {
      audio = await media.createAVPlayer();
    } catch (err) {
      this.audioStarting = false;
      console.warn(`${TAG} create audio player failed: ${String(err)}`);
      return;
    }
    // createAVPlayer 期间可能已经换集 / 退出：这条音轨已经没人认领，必须当场销毁，
    // 否则它就是「退到桌面还在响的上一个视频」
    if (this.released || generation !== this.audioGeneration) {
      this.audioStarting = false;
      try {
        await audio.release();
      } catch (err) {
        console.warn(`${TAG} stale audio release ignored: ${String(err)}`);
      }
      return;
    }
    this.audioPlayer = audio;
    VideoPlayer.audioRegistry.push(audio);
    this.audioPrepared = false;
    audio.on('stateChange', (state: media.AVPlayerState) => {
      if (this.audioPlayer !== audio || this.released || generation !== this.audioGeneration) {
        return;
      }
      if (state === 'initialized') {
        audio.prepare().catch((err: BusinessError) => {
          console.warn(`${TAG} audio prepare failed: ${err.code} ${err.message}`);
        });
        return;
      }
      if (state === 'prepared') {
        this.audioPrepared = true;
        if (this.speed !== 1) {
          this.applySpeed(audio, this.speed);
        }
        // 画面可能已经走到几秒了（音轨建得比画面晚）：先对齐，再决定要不要起播
        const target: number = this.positionMs;
        if (target > 300) {
          this.audioSyncedAt = Date.now();
          this.audioAlignHoldUntil = Date.now() + SEEK_AUDIO_HOLD_MS;
          try {
            audio.seek(target);
          } catch (err) {
            // 音轨还没真正进入可 seek 状态：交给后面的自动对齐
          }
        }
        // 起播交给闸门：首帧出来了（或等满兜底时长）才出声，避免「有声音没画面」
        this.maybeStartAudio();
      }
    });
    audio.on('error', (err: BusinessError) => {
      if (this.audioPlayer !== audio) {
        return;
      }
      console.warn(`${TAG} audio error ${err.code} ${err.message}`);
      this.onAudioFailed();
    });
    /**
     * 音轨 seek 完成（V2.1.7）。
     *
     * 拖进度条 / 小窗快进后，部分机型会把音轨停在 seek 后的 paused 状态且不再自动续播，
     * 表现就是「拖完进度条没声音」。这里在 seekDone 后把音轨接回来；
     * 即使 seekDone 没来，seekAudio 里也会按 AUDIO_RESUME_DELAY_MS 兜底一次。
     */
    audio.on('seekDone', (positionMs: number) => {
      if (this.audioPlayer !== audio || this.released) {
        return;
      }
      this.audioSyncedAt = Date.now();
      this.audioAlignHoldUntil = Date.now() + SEEK_AUDIO_HOLD_MS;
      if (this.isPlaying) {
        this.scheduleAudioResume(0);
      }
    });
    try {
      const source: media.MediaSource = media.createMediaSourceWithUrl(url, this.mediaHeaders());
      await audio.setMediaSource(source);
    } catch (err) {
      try {
        audio.url = url;
      } catch (nested) {
        console.warn(`${TAG} audio source rejected: ${String(nested)}`);
      }
    }
    this.audioStarting = false;
  }

  /**
   * 一次音画对齐采样（V2.3.0，对照 Pilink checkDrift / measureAndResync）。
   *
   * 返回是否已经真正执行了 seek。调用方（timeUpdate / 连拍确认定时器）共用。
   */
  private sampleAudioAlign(positionMs: number, now: number, force: boolean = false): boolean {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared || audio.state !== 'playing') {
      return false;
    }
    if (this.bufferingActive || this.freezeHeld) {
      return false;
    }
    if (now < this.audioAlignHoldUntil) {
      return false;
    }
    if (!force && now - this.audioSyncedAt <= AUDIO_ALIGN_INTERVAL_MS) {
      return false;
    }
    this.audioSyncedAt = now;
    const signedDiff: number = audio.currentTime - positionMs - AUDIO_PIPELINE_BIAS_MS;
    const dir: number = signedDiff > 0 ? 1 : (signedDiff < 0 ? -1 : 0);
    const threshold: number = dir > 0 ? AUDIO_AHEAD_TOLERANCE_MS : AUDIO_BEHIND_TOLERANCE_MS;
    const over: boolean = Math.abs(signedDiff) > threshold;
    this.logDriftSample('interval', signedDiff, positionMs, audio.currentTime);
    if (this.audioAlignDir === dir && dir !== 0) {
      this.audioAlignStreak++;
    } else {
      this.audioAlignDir = dir;
      this.audioAlignStreak = over ? 1 : 0;
    }
    if (over && this.audioAlignStreak >= AUDIO_ALIGN_CONFIRM_COUNT) {
      // 对齐本身也算一次 seek：同样进入保护期，别让下一次采样立刻又拽一遍
      this.audioAlignHoldUntil = now + SEEK_AUDIO_HOLD_MS;
      this.audioAlignDir = 0;
      this.audioAlignStreak = 0;
      try {
        audio.seek(Math.max(0, Math.floor(positionMs)));
        this.lastSeekTarget = Math.max(0, Math.floor(positionMs));
        this.lastSeekAt = now;
      } catch (err) {
        // 个别机型 seek 中会抛，下次再对齐
      }
      return true;
    }
    if (over && this.audioAlignStreak === 1) {
      // 发现超阈：加快采样节奏做连拍确认（等下一次 timeUpdate 太慢，这里用定时器补采样）
      this.armAudioAlignConfirm();
    }
    return false;
  }

  /** 连拍确认的补采样：发现超阈后按 AUDIO_ALIGN_CONFIRM_COUNT 的间隔再做 N-1 次采样 */
  private armAudioAlignConfirm(): void {
    if (this.alignConfirmTimer !== -1) {
      return;
    }
    const generation: number = this.generation;
    let left: number = AUDIO_ALIGN_CONFIRM_COUNT - 1;
    const tick = (): void => {
      this.alignConfirmTimer = -1;
      if (generation !== this.generation || this.released || left <= 0) {
        return;
      }
      left--;
      const player: media.AVPlayer | undefined = this.player;
      if (player === undefined || player.state !== 'playing') {
        return;
      }
      const seeked: boolean = this.sampleAudioAlign(Math.max(0, player.currentTime), Date.now(), true);
      if (!seeked && left > 0) {
        this.alignConfirmTimer = setTimeout(tick, AUDIO_ALIGN_CONFIRM_MS);
      }
    };
    this.alignConfirmTimer = setTimeout(tick, AUDIO_ALIGN_CONFIRM_MS);
  }

  /**
   * 漂移采样日志（V2.3.0）：字段口径与 Pilink logDriftSample 对齐，
   * 含 instId / generation / pos / audioPos / signedDiff / alignHold / vState / aState / buffering。
   */
  private logDriftSample(reason: string, signedDiff: number, pos: number, audioPos: number): void {
    const now: number = Date.now();
    if (now - this.lastDriftLogAt < AUDIO_DRIFT_LOG_INTERVAL_MS) {
      return;
    }
    this.lastDriftLogAt = now;
    const v: string = this.player === undefined ? 'none' : this.player.state;
    const a: string = this.audioPlayer === undefined ? 'none' : this.audioPlayer.state;
    console.info(`${TAG}[${this.instId}] drift reason=${reason} gen=${this.generation} pos=${Math.floor(pos)} ` +
      `audioPos=${Math.floor(audioPos)} signedDiff=${Math.floor(signedDiff)} alignHold=${this.audioAlignHoldUntil > now} ` +
      `vState=${v} aState=${a} buffering=${this.bufferingActive} freeze=${this.freezeHeld}`);
  }

  /**
   * 视频保持窗口（V2.3.0，对照 Pilink holdVideoFor）：
   * seek 落地前冻结停帧判定，避免拖动过程中被 checkVideoProgress 误判成卡死。
   */
  private holdVideoFor(ms: number): void {
    this.videoHoldUntil = Math.max(this.videoHoldUntil, Date.now() + Math.max(0, ms));
  }

  /**
   * seek 看门狗（V2.3.0，对照 armVideoSeekTimeout）：
   * 超时仍未收到 seekDone / 位置变化，就再踢一脚并交回页面自救。
   */
  private armVideoSeekTimeout(ms: number): void {
    if (this.videoSeekTimeoutTimer !== -1) {
      clearTimeout(this.videoSeekTimeoutTimer);
    }
    const generation: number = this.generation;
    this.videoSeekTimeoutTimer = setTimeout(() => {
      this.videoSeekTimeoutTimer = -1;
      if (generation !== this.generation || this.released) {
        return;
      }
      const player: media.AVPlayer | undefined = this.player;
      if (player === undefined || player.state !== 'playing') {
        return;
      }
      const now: number = Date.now();
      if (now < this.videoHoldUntil) {
        // 还在保持期内：重新挂一次看门狗，不打断
        this.armVideoSeekTimeout(ms);
        return;
      }
      if (this.lastSeekTarget >= 0 && Math.abs(player.currentTime - this.lastSeekTarget) > 400) {
        console.warn(`${TAG}[${this.instId}] seek timeout: target=${this.lastSeekTarget} pos=${player.currentTime}`);
        try {
          player.seek(this.lastSeekTarget);
        } catch (err) {
          console.warn(`${TAG} seek timeout retry ignored: ${String(err)}`);
        }
        this.lastSeekAt = now;
      }
    }, Math.max(100, ms));
  }

  /**
   * 音频预热（V2.3.0，对照 Pilink armAudioWarmup）：
   * 冷 seek 后音轨要重新解码落位，落地前不开放 audioGateOpen 并进入对齐保护期，
   * 避免「刚拖完声音先响一截、又被拽回去」。
   */
  private armAudioWarmup(ms: number): void {
    this.audioWarmupUntil = Date.now() + Math.max(0, ms);
    this.audioAlignHoldUntil = Math.max(this.audioAlignHoldUntil, this.audioWarmupUntil);
    this.audioGateOpen = false;
    const generation: number = this.generation;
    const timer: number = setTimeout(() => {
      if (generation !== this.generation || this.released) {
        return;
      }
      if (Date.now() >= this.audioWarmupUntil && this.videoRendering) {
        this.audioGateOpen = true;
        this.maybeStartAudio();
      }
    }, Math.max(0, ms));
    // 预热定时器不长期持有：过了就过了
    void timer;
  }

  private async releaseAudio(): Promise<void> {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    this.audioPlayer = undefined;
    this.audioPrepared = false;
    if (audio === undefined) {
      return;
    }
    console.info(`${TAG}[${this.instId}] releaseAudio state=${audio.state} stack=${this.callerHint()}`);
    this.clearAudioResume();
    try {
      if (audio.state === 'playing') {
        // 先停再解：直接 release 在个别机型上会留一小段正在解码的音频
        await audio.pause();
      }
    } catch (err) {
      console.warn(`${TAG} audio pause ignored: ${String(err)}`);
    }
    try {
      audio.off('stateChange');
      audio.off('error');
      audio.off('seekDone');
      await audio.release();
    } catch (err) {
      // 解不掉的音轨会变孤儿：留着登记，起播时由 silenceOtherAudio 摁停，不至于一直响
      console.warn(`${TAG}[${this.instId}] audio release ignored: ${String(err)}`);
      return;
    }
    const regIndex: number = VideoPlayer.audioRegistry.indexOf(audio);
    if (regIndex >= 0) {
      VideoPlayer.audioRegistry.splice(regIndex, 1);
    }
  }

  /**
   * 画面填充方式。
   *
   * 默认的 `VIDEO_SCALE_TYPE_FIT` 注释写的是「拉伸到与窗口一致」——不保比例，画面会被压扁/拉长；
   * `VIDEO_SCALE_TYPE_FIT_CROP` 则是裁掉长边。两者都会让画面「看起来少一块」。
   * 这里优先用 API 20 起的 SCALED_ASPECT：保持比例、短边留黑，画面不会被裁。
   */
  private applyScaleType(player: media.AVPlayer): void {
    try {
      player.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT;
    } catch (err) {
      try {
        player.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
      } catch (nested) {
        console.warn(`${TAG} scale type ignored: ${String(nested)}`);
      }
    }
  }

  /** 把视频真实宽高报给页面：竖屏连播要按它算画面容器高度（AVPlayer 只在 prepared 之后才有值） */
  private reportVideoSize(player: media.AVPlayer): void {
    try {
      const width: number = player.width;
      const height: number = player.height;
      if (width > 0 && height > 0) {
        this.onVideoSize(width, height);
      }
    } catch (err) {
      console.warn(`${TAG} read video size failed: ${String(err)}`);
    }
  }

  /** 映射倍速浮点数到 AVPlayer 的 PlaybackSpeed 枚举（部分倍速 SDK 无精确枚举则回落最接近值） */
  private static toPlaybackSpeed(speed: number): media.PlaybackSpeed {
    if (speed <= 0.5) {
      return media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
    }
    if (speed <= 0.75) {
      return media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
    }
    if (speed <= 1) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
    }
    if (speed <= 1.25) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
    }
    if (speed <= 1.5) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
    }
    return media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
  }

  private applySpeed(player: media.AVPlayer, speed: number): void {
    try {
      player.setSpeed(VideoPlayer.toPlaybackSpeed(speed));
    } catch (err) {
      console.warn(`${TAG} setSpeed ignored: ${String(err)}`);
    }
  }

  /** 设置倍速：0.5 / 0.75 / 1 / 1.25 / 1.5 / 2，可在播放中调用 */
  setSpeed(speed: number): void {
    this.speed = speed;
    if (this.player !== undefined && this.prepared) {
      this.applySpeed(this.player, speed);
    }
    if (this.audioPlayer !== undefined && this.audioPrepared) {
      this.applySpeed(this.audioPlayer, speed);
    }
  }

  getSpeed(): number {
    return this.speed;
  }

  async play(): Promise<void> {
    if (this.player === undefined) {
      return;
    }
    try {
      await this.player.play();
    } catch (err) {
      console.warn(`${TAG} play ignored: ${String(err)}`);
    }
    // V2.2.2 补充：不再无条件 playAudio —— 走闸门，等画面真的在前进了才出声
    this.maybeStartAudio();
  }

  private playAudio(): void {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared || this.released) {
      return;
    }
    // V2.2.4：缓冲期间不直接起播（重播 / 回落等路径统一走缓冲闸门）
    if (this.bufferingActive) {
      return;
    }
    // 全球只允许一条音轨出声：任何孤儿音轨（release 被拒、异步分支遗留）在这一刻被摁停
    VideoPlayer.silenceOtherAudio(audio);
    this.audioSyncedAt = Date.now();
    audio.play().then(() => {
      PlayStartupTrace.mark(TraceStage.AUDIO_OUT);
      PlayStartupTrace.logSummary();
    }).catch(() => {
    });
  }

  /** 主播放器在播时把音轨真正拉起来（调用方已确认 audioPrepared） */
  private startAudioNow(): void {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared || this.released) {
      return;
    }
    if (this.player === undefined || this.player.state !== 'playing') {
      return;
    }
    if (audio.state === 'playing') {
      return;
    }
    // V2.2.4：画面正在缓冲时绝不能起声音 —— 否则音频变成独立于画面继续走的「抢跑」
    if (this.bufferingActive) {
      return;
    }
    console.info(`${TAG}[${this.instId}] start audio now: state=${audio.state} pos=${audio.currentTime}`);
    VideoPlayer.silenceOtherAudio(audio);
    this.audioSyncedAt = Date.now();
    audio.play().then(() => {
      PlayStartupTrace.mark(TraceStage.AUDIO_OUT);
      PlayStartupTrace.logSummary();
    }).catch((err: BusinessError) => {
      console.warn(`${TAG} audio play ignored: ${String(err)}`);
    });
  }

  /**
   * 兜底确保音轨在响（V2.1.7）。
   *
   * 小窗 STARTED / STOPPED、回前台这些时刻，音轨可能因为另一份页面实例的 play/pause、
   * 或者 seek 后被系统停住而不再出声；画面在走却没有声音，用户就会觉得「进/出小窗没声响」。
   * 页面在这些时刻调用一次：只要主播放器在播，就把闸门强制打开并把音轨接回来。
   */
  ensureAudio(): void {
    if (this.released || !this.prepared) {
      return;
    }
    if (this.player === undefined || this.player.state !== 'playing') {
      return;
    }
    if (this.audioPlayer === undefined || !this.audioPrepared) {
      return;
    }
    if (this.bufferingActive) {
      return;
    }
    this.audioGateOpen = true;
    this.audioAlignHoldUntil = Date.now() + 800;
    this.audioResumeRetry = 0;
    if (this.freezeHeld || !this.videoAdvancing(Date.now())) {
      return;
    }
    this.startAudioNow();
  }

  /**
   * seek 之后把音轨接回来（V2.1.7）。
   *
   * 用户拖动进度条时，音轨的 seek 是异步落地的：部分机型会把它停在 paused，
   * 之后没有任何路径再调 play，用户就一直听不到声音（要等下一次 play() 才恢复）。
   * 这里在 seekDone 或延迟到期后检查一次，必要时补一次 play；最多重试 2 次。
   */
  private scheduleAudioResume(delayMs: number): void {
    if (this.audioResumeTimer !== -1) {
      return;
    }
    const generation: number = this.generation;
    this.audioResumeTimer = setTimeout(() => {
      this.audioResumeTimer = -1;
      if (generation !== this.generation || this.released || !this.isPlaying) {
        return;
      }
      const audio: media.AVPlayer | undefined = this.audioPlayer;
      if (audio === undefined || !this.audioPrepared) {
        return;
      }
      if (audio.state === 'playing') {
        return;
      }
      if (this.freezeHeld || this.bufferingActive || !this.audioGateOpen || !this.videoAdvancing(Date.now())) {
        return;
      }
      this.startAudioNow();
      if (this.audioResumeRetry < 2) {
        this.audioResumeRetry++;
        this.scheduleAudioResume(400);
      }
    }, Math.max(0, delayMs));
  }

  /**
   * 自动起播用的音轨闸门（V2.1.6，2.1.7 收紧）。
   *
   * 唯一开闸条件是**首帧已经出来**（startRenderFrame）。2.1.6 曾在等满 AUDIO_GRACE_MS 后
   * 无条件开闸，结果是「画面一帧都没出、声音先响起来」—— 用户报的
   * 「音频已经开启，但是视频未播放」就是这条路径。宁可晚半秒出声，也不能只出声不出画。
   *
   * 真遇到视频轨解不出画面的片子，由 armStallWatchdog 在 STALL_MS 后收声并回落单文件，
   * 回落后的新播放器会重新走一遍首帧 → 开闸。
   *
   * 用户手动点播放走 playAudio（不设闸）：那时画面就在眼前，用户要的是立刻有声音。
   */
  private maybeStartAudio(): void {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared || this.released) {
      return;
    }
    if (this.player === undefined || this.player.state !== 'playing') {
      return;
    }
    if (!this.audioGateOpen) {
      this.armAudioGate();
      return;
    }
    // V2.2.4：缓冲 / 停帧期间不起播；等 BUFFERING_END 或画面恢复前进后的 timeUpdate 再来
    if (this.bufferingActive || this.freezeHeld || !this.videoAdvancing(Date.now())) {
      return;
    }
    console.info(`${TAG}[${this.instId}] audio play: gate=${this.audioGateOpen} rendered=${this.videoRendering}`);
    VideoPlayer.silenceOtherAudio(audio);
    audio.play().then(() => {
      PlayStartupTrace.mark(TraceStage.AUDIO_OUT);
      PlayStartupTrace.logSummary();
    }).catch(() => {
    });
  }

  private armAudioGate(): void {
    if (this.audioGraceTimer !== -1) {
      return;
    }
    const generation: number = this.generation;
    this.audioGraceTimer = setTimeout(() => {
      this.audioGraceTimer = -1;
      if (generation !== this.generation || this.released) {
        return;
      }
      // 首帧到了才开闸；没到就继续等（首帧事件会再调 maybeStartAudio，超时则由停帧看门狗收场）
      if (!this.videoRendering) {
        console.warn(`${TAG}[${this.instId}] audio gate held: no render frame yet`);
        return;
      }
      this.audioGateOpen = true;
      this.maybeStartAudio();
    }, AUDIO_GRACE_MS);
  }

  /** 画面看门狗：始终没有首帧，就判定视频轨 / 画布异常，先收声再交回页面回落 */
  private armStallWatchdog(generation: number, player: media.AVPlayer): void {
    if (this.stallTimer !== -1) {
      clearTimeout(this.stallTimer);
    }
    this.stallTimer = setTimeout(() => {
      this.stallTimer = -1;
      if (generation !== this.generation || this.player !== player || this.released) {
        return;
      }
      if (this.videoRendering) {
        return;
      }
      // 用户自己暂停、或已经播完，就不要判成「画面卡住」：那不是故障
      if (player.state !== 'playing') {
        return;
      }
      /**
       * 不再要求「进度已经走起来了」（2.1.7）。
       *
       * 2.1.6 的条件是 `currentTime > 800`，可真正卡住的片子往往是解码器连第一帧都不出、
       * currentTime 一直停在 0 —— 条件不成立就永远不兜底，用户看到的就是「声音有、画面全黑」。
       * 现在只要「在播 + 一帧都没渲染过」就认定异常。
       */
      console.warn(`${TAG}[${this.instId}] no render frame: pos=${player.currentTime} state=${player.state}`);
      PlayStartupTrace.mark(TraceStage.STALL);
      PlayStartupTrace.flush();
      // 这时声音对用户就是「凭空冒出来的声音」，先收掉再交给页面补救
      this.audioGateOpen = false;
      this.pauseAudio();
      this.onVideoStalled();
    }, STALL_MS);
  }

  private clearTimers(): void {
    this.clearBufferingShowTimer();
    if (this.alignConfirmTimer !== -1) {
      clearTimeout(this.alignConfirmTimer);
      this.alignConfirmTimer = -1;
    }
    if (this.videoSeekTimeoutTimer !== -1) {
      clearTimeout(this.videoSeekTimeoutTimer);
      this.videoSeekTimeoutTimer = -1;
    }
    if (this.audioGraceTimer !== -1) {
      clearTimeout(this.audioGraceTimer);
      this.audioGraceTimer = -1;
    }
    if (this.stallTimer !== -1) {
      clearTimeout(this.stallTimer);
      this.stallTimer = -1;
    }
    this.stopProgressWatch();
    this.clearAudioResume();
  }

  /** 视频是否真的在前进：最近一次位置变化的 timeUpdate 还在窗口内 */
  private videoAdvancing(now: number): boolean {
    return this.videoRendering && this.lastAdvanceAt > 0 && now - this.lastAdvanceAt < VIDEO_ADVANCE_WINDOW_MS;
  }

  /** 播放途中画面停住的看门狗（V2.2.2 补充）：只在首帧之后工作，首帧前交给 armStallWatchdog */
  private armProgressWatch(generation: number, player: media.AVPlayer): void {
    if (this.progressTimer !== -1) {
      return;
    }
    this.progressTimer = setInterval(() => {
      if (generation !== this.generation || this.player !== player || this.released) {
        this.stopProgressWatch();
        return;
      }
      this.checkVideoProgress(player);
    }, PROGRESS_WATCH_INTERVAL_MS);
  }

  private stopProgressWatch(): void {
    if (this.progressTimer !== -1) {
      clearInterval(this.progressTimer);
      this.progressTimer = -1;
    }
  }

  /**
   * 播放途中「画面停住、声音还在走」的处理（V2.2.2 补充）。
   *
   * - 画面位置超过 FREEZE_DETECT_MS 没变化 → 先把音轨摁停（不再是画面卡住、声音继续）；
   * - 每隔 FREEZE_RECOVER_INTERVAL_MS 原地 seek 回当前进度并重新 play，最多 FREEZE_RECOVER_MAX 次；
   * - 仍不恢复 → 交回页面回落单文件 mp4（页面会从当前位置重进，修掉 seek 丢失后不再从头播）。
   * 画面一恢复前进，timeUpdate 会走 resumeAfterFreeze 把声音对齐接回来。
   */
  private checkVideoProgress(player: media.AVPlayer): void {
    if (player.state !== 'playing') {
      this.freezeHeld = false;
      this.freezeSince = 0;
      return;
    }
    // 首帧之前由 armStallWatchdog（STALL_MS）负责，这里不抢
    if (!this.videoRendering || this.userPausedByIntent) {
      return;
    }
    const now: number = Date.now();
    // V2.3.0：seek 保持窗口内不做停帧判定（对照 Pilink enterSeeking / enterPreroll）
    if (now < this.videoHoldUntil) {
      this.lastAdvanceAt = now;
      return;
    }
    // 正常等待网络缓冲（播放器已自行暂停解码）：不算画面卡死，不做停帧自救
    if (this.bufferingActive && !this.freezeHeld) {
      this.lastAdvanceAt = now;
      return;
    }
    const idle: number = now - Math.max(this.lastAdvanceAt, this.renderStartedAt);
    if (idle < FREEZE_DETECT_MS) {
      return;
    }
    if (!this.freezeHeld) {
      this.freezeHeld = true;
      this.freezeSince = now;
      this.freezeRecoverTries = 0;
      this.freezeLastRecoverAt = 0;
      console.warn(`${TAG}[${this.instId}] video freeze: idle=${idle} pos=${this.lastAdvancePos} state=${player.state}`);
      // 画面停了声音必须先停：等画面恢复前进再对齐接回
      this.pauseAudio();
      // 界面给出「缓冲中」提示，用户知道此时画面停了、正在自救
      this.setBuffering(true);
    }
    if (this.freezeRecoverTries < FREEZE_RECOVER_MAX && now - this.freezeLastRecoverAt >= FREEZE_RECOVER_INTERVAL_MS) {
      this.freezeRecoverTries++;
      this.freezeLastRecoverAt = now;
      console.warn(`${TAG}[${this.instId}] video freeze recover #${this.freezeRecoverTries} pos=${player.currentTime}`);
      try {
        player.seek(Math.max(0, Math.floor(player.currentTime)));
      } catch (err) {
        console.warn(`${TAG} freeze recover seek ignored: ${String(err)}`);
      }
      player.play().catch((err: BusinessError) => {
        console.warn(`${TAG} freeze recover play ignored: ${String(err)}`);
      });
      return;
    }
    if (now - this.freezeSince > FREEZE_FALLBACK_MS) {
      console.warn(`${TAG}[${this.instId}] video freeze unrecovered: fallback to single file`);
      this.freezeHeld = false;
      this.freezeSince = 0;
      this.stopProgressWatch();
      this.audioGateOpen = false;
      this.pauseAudio();
      this.onVideoStalled();
    }
  }

  /** 画面从停帧中恢复：把之前摁停的音轨对齐到当前进度再接回来 */
  private resumeAfterFreeze(): void {
    this.freezeHeld = false;
    this.freezeSince = 0;
    this.freezeRecoverTries = 0;
    this.setBuffering(false);
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared || this.released) {
      return;
    }
    if (this.player === undefined || this.player.state !== 'playing') {
      return;
    }
    if (audio.state === 'playing') {
      return;
    }
    const target: number = Math.max(0, Math.floor(this.lastAdvancePos));
    console.info(`${TAG}[${this.instId}] video resumed after freeze: align audio to ${target}`);
    this.audioGateOpen = true;
    if (Math.abs(audio.currentTime - target) > AUDIO_ALIGN_TOLERANCE_MS) {
      this.audioSyncedAt = Date.now();
      this.audioAlignHoldUntil = Date.now() + SEEK_AUDIO_HOLD_MS;
      this.audioResumeRetry = 0;
      try {
        audio.seek(target);
      } catch (err) {
        console.warn(`${TAG} resume align seek ignored: ${String(err)}`);
      }
    }
    this.startAudioNow();
    this.scheduleAudioResume(AUDIO_RESUME_DELAY_MS);
  }

  /** 取消「seek 后把音轨接回来」的延迟任务 */
  private clearAudioResume(): void {
    if (this.audioResumeTimer !== -1) {
      clearTimeout(this.audioResumeTimer);
      this.audioResumeTimer = -1;
    }
  }

  /** 诊断用：谁在暂停音轨（日志里定位「退出后还有声音」是哪条路径没收干净） */
  private callerHint(): string {
    try {
      const stack: string | undefined = new Error().stack;
      if (stack === undefined) {
        return '';
      }
      const lines: string[] = stack.split('\n');
      return lines.length > 2 ? lines[2].trim().slice(0, 70) : '';
    } catch (err) {
      return '';
    }
  }

  private pauseAudio(): void {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined) {
      return;
    }
    console.info(`${TAG}[${this.instId}] pauseAudio state=${audio.state} stack=${this.callerHint()}`);
    // 不要求 audioPrepared：状态回调有延迟，宁可多叫一次 pause 也不能让它继续响
    audio.pause().catch(() => {
    });
  }

  async pause(): Promise<void> {
    // 用户主动暂停：撤销 seek 后的延迟续播，别过 260ms 又把声音放出来
    this.clearAudioResume();
    this.audioResumeRetry = 0;
    // 先收声音：主播放器已经被销毁 / 还没建好时，音轨照样可能还在响，
    // 早期版本在这里 return 得太早，是「退出播放还剩一小段声音」的一个来源
    this.pauseAudio();
    if (this.player === undefined) {
      return;
    }
    try {
      await this.player.pause();
    } catch (err) {
      console.warn(`${TAG} pause ignored: ${String(err)}`);
    }
  }

  async toggle(): Promise<void> {
    if (this.isPlaying) {
      await this.pause();
      return;
    }
    // 播完后再点播放键：走「从头重播」的串行实现，否则部分机型直接 play 无效
    if (this.player !== undefined && this.player.state === 'completed') {
      await this.replay();
      return;
    }
    await this.play();
  }

  /**
   * 从头重播（播完再播 / 单集循环 / 点「重播视频」）。
   *
   * 踩坑记录：completed 是「终态」，此时 seek() 与紧跟的 play() 会互相抢时序——
   * seek 的 Promise 还没落地，play() 已经发出，播放器把这次 seek 丢掉，
   * 表现就是「点重播后画面在播、进度却仍停在接近结尾的位置」（实测停在 3:37/3:53）。
   * 因此这里改成串行：先把播放器拉出终态 → await seek(0) → 确认回到开头再 play()。
   */
  async replay(): Promise<void> {
    const player: media.AVPlayer | undefined = this.player;
    if (player === undefined || !this.prepared) {
      return;
    }
    console.info(`${TAG} replay begin state=${player.state} pos=${player.currentTime} dur=${player.duration}`);
    try {
      if (player.state === 'completed' || player.state === 'stopped') {
        // 先离开终态：部分机型在 completed 下直接 seek 会被忽略
        await player.play();
      }
      await player.seek(0);
      console.info(`${TAG} replay seeked state=${player.state} pos=${player.currentTime}`);
      if (player.state !== 'playing') {
        await player.play();
      }
      this.seekAudio(0);
      this.playAudio();
      console.info(`${TAG} replay end state=${player.state} pos=${player.currentTime}`);
    } catch (err) {
      // 兜底：实在回不去就重建播放源从头放（宁可重新缓冲，也不要停在结尾）
      console.error(`${TAG} replay failed: ${String(err)}`);
      if (this.pendingUrl.length > 0) {
        await this.prepare(this.pendingUrl);
      }
    }
  }

  seek(positionMs: number): void {
    if (this.player === undefined || !this.prepared) {
      return;
    }
    const target: number = Math.max(0, Math.floor(positionMs));
    const now: number = Date.now();
    // 换画布重建播放器时要回到这里；拖进度条本身也更新它，避免中途重建跳回旧位置
    this.restorePositionMs = target;
    // 用户主动 seek：给「前进窗口」续一口气，避免拖动/seek 落地期间被误判成停帧
    this.lastAdvanceAt = now;
    // V2.3.0：冷 seek 的视频保持 + seek 看门狗（对照 Pilink holdVideoFor / armVideoSeekTimeout）
    this.lastSeekTarget = target;
    this.lastSeekAt = now;
    this.holdVideoFor(1800);
    this.armVideoSeekTimeout(4000);
    try {
      this.player.seek(target);
    } catch (err) {
      console.warn(`${TAG} seek ignored: ${String(err)}`);
    }
    this.seekAudio(target);
    // V2.3.0：音频预热（对照 Pilink armAudioWarmup），落地前不开放音轨闸门
    this.armAudioWarmup(800);
  }

  /**
   * 预设「下次 prepare 完成后要回到的位置」（V2.2.2 补充）。
   * 页面在 setSource 之前调用：回落单文件 / 换清晰度时若 prepare 还在路上，
   * 直接 seek() 会因 !prepared 被丢弃，进度就丢了（表现为「从头重播」）。
   */
  setRestorePosition(positionMs: number): void {
    this.restorePositionMs = Math.max(0, Math.floor(positionMs));
  }

  /**
   * 音轨跟随 seek（V2.1.7）。
   *
   * 关键点：seek 完成后必须确认音轨还在播 —— 部分机型会把音轨停在 paused，
   * 而且不会自动恢复，用户听到的就是「拖完进度条没有声音」。
   * 同时进入保护期，避免自动对齐在 seek 还没落地时反复补刀（断断续续的来源）。
   */
  private seekAudio(positionMs: number): void {
    const audio: media.AVPlayer | undefined = this.audioPlayer;
    if (audio === undefined || !this.audioPrepared) {
      return;
    }
    const target: number = Math.max(0, Math.floor(positionMs));
    this.audioSyncedAt = Date.now();
    this.audioAlignHoldUntil = Date.now() + SEEK_AUDIO_HOLD_MS;
    this.audioResumeRetry = 0;
    try {
      audio.seek(target);
    } catch (err) {
      // seek 失败不影响画面播放；seekDone 不会来，交给下一次 play/对齐
      return;
    }
    // seekDone 一般会先到；这个延迟任务是兜底（seekDone 丢失 / 被系统吞掉的机型）
    if (this.isPlaying) {
      this.scheduleAudioResume(AUDIO_RESUME_DELAY_MS);
    }
  }

  /**
   * 画面停住时的小窗自救（V2.1.7）：回到当前进度重新 play，不动 surface、不重建播放器。
   *
   * 小窗里换源 / 回落单文件会重新走一遍 prepare：窗口画面会黑一下、声音断一截，
   * 比「先原地踢一脚」的收益低得多，所以页面在小窗态先试这个。
   */
  recoverStall(): void {
    if (this.released || !this.prepared || this.player === undefined) {
      return;
    }
    const target: number = Math.max(0, Math.floor(this.positionMs));
    console.info(`${TAG}[${this.instId}] recover stall: state=${this.player.state} pos=${target} rendered=${this.videoRendering}`);
    this.freezeHeld = false;
    this.freezeSince = 0;
    this.lastAdvanceAt = Date.now();
    try {
      this.player.seek(target);
    } catch (err) {
      console.warn(`${TAG} recover seek ignored: ${String(err)}`);
    }
    this.player.play().catch((err: BusinessError) => {
      console.warn(`${TAG} recover play ignored: ${String(err)}`);
    });
    // 停帧看门狗命中时已经把音轨摁停了：原地自救也要把声音接回来，否则就是「画面回来了但没声」
    this.audioGateOpen = true;
    this.startAudioNow();
    this.armStallWatchdog(this.generation, this.player);
  }

  async release(): Promise<void> {
    const player: media.AVPlayer | undefined = this.player;
    this.player = undefined;
    this.prepared = false;
    this.preparing = false;
    this.released = true;
    this.generation++;
    this.freezeHeld = false;
    this.freezeSince = 0;
    // 先让音轨代次失效并收声，再去做任何 await：晚到的异步分支不会再把声音接回来
    this.audioGeneration++;
    this.videoRendering = false;
    this.renderStartedAt = 0;
    this.bufferingActive = false;
    // V2.2.3：释放时把页面的缓冲提示一并收掉（否则旧提示会挂到下一次播放）
    this.onBufferingChange(false);
    this.audioGateOpen = false;
    this.audioStarting = false;
    this.restorePositionMs = 0;
    this.clearTimers();
    console.info(`${TAG}[${this.instId}] release state=${player === undefined ? 'none' : player.state} stack=${this.callerHint()}`);
    await this.releaseAudio();
    // V2.1.8：登记表里也要摘掉。之前只 push 不 splice，连播越多实例越攒，
    // dumpAll() 与 silenceOtherAudio 每次都要遍历一堆尸体，长时播放会越来越慢。
    const regIndex: number = VideoPlayer.registry.indexOf(this);
    if (regIndex >= 0) {
      VideoPlayer.registry.splice(regIndex, 1);
    }
    if (player === undefined) {
      return;
    }
    try {
      player.off('stateChange');
      player.off('timeUpdate');
      player.off('durationUpdate');
      player.off('seekDone');
      player.off('startRenderFrame');
      player.off('bufferingUpdate');
      player.off('error');
      await player.release();
      console.info(`${TAG} released`);
    } catch (err) {
      console.warn(`${TAG} release ignored: ${String(err)}`);
    }
  }
}
