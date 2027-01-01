import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

/**
 * 播放器设置（V2.0.3）：持久化到 preferences。
 *
 * 设置项与 VideoPage 右侧设置面板一一对应：
 * - 基础四项：默认清晰度 / 终端继续播放（断点续播） / 迷你进度条 / 快捷手势
 * - 长按默认倍速、视频播放模式
 * - 弹幕设置（开关 / 显示区域 / 不透明度 / 字号 / 滚动速度），由播放页的弹幕画布即时读取
 *
 * 设计上保持「静态 load + 逐项 save」：页面 aboutToAppear 读一次到 @State，
 * 下拉菜单点选后改内存值并落盘，不做全局单例，避免多页面状态互相污染。
 */
export class PlayerPrefs {
  private static readonly STORE: string = 'muli_player_prefs';

  /**
   * 默认清晰度档位（对应 playUrl 的 qn）。
   * 参考 Pilihos 的档位口径：自动 / 1080P / 720P / 480P / 360P。
   * 说明：html5 单文件流在未登录时通常只给到 720P，请求更高档位服务端会回落，
   * 实际生效清晰度以 playUrl 返回的 data.quality 为准（不改写用户选择）。
   */
  static readonly QUALITIES: Array<number> = [0, 80, 64, 32, 16];
  static readonly QUALITY_LABELS: Array<string> = ['自动', '1080P', '720P', '480P', '360P'];
  /** 长按默认倍速 */
  static readonly SPEEDS: Array<number> = [0.5, 0.75, 1, 1.25, 1.5, 2];
  /** 弹幕显示区域 / 不透明度（占画面高度比例） */
  static readonly DANMAKU_RATIOS: Array<number> = [0.25, 0.5, 0.75, 1];
  static readonly RATIO_LABELS: Array<string> = ['25%', '50%', '75%', '100%'];
  /**
   * 弹幕字号（vp）。
   *
   * V2.1.6 调整：原来 14 / 18 / 22 / 26 相邻档差 4vp，最大档比最小档大 86%，
   * 一档跨度过大（「标准」看着就像「大」）。现在把原「小」的 14 定为标准档，
   * 四档收敛成 12 / 14 / 16 / 18（相邻 2vp），并且夹在 [12,18] 之间。
   */
  static readonly DANMAKU_SIZES: Array<number> = [12, 14, 16, 18];
  static readonly SIZE_LABELS: Array<string> = ['小', '标准', '大', '特大'];
  /** 标准档字号（老版本存的是 18，加载时会被吸到最近的档位） */
  static readonly DANMAKU_SIZE_DEFAULT: number = 14;
  /** 弹幕滚动速度（相对倍率，越大越快） */
  static readonly DANMAKU_SPEEDS: Array<number> = [0.6, 1, 1.6, 2.4];
  static readonly SPEED_LABELS: Array<string> = ['慢', '中', '快', '极快'];
  /**
   * 弹幕粗细（V2.2.6）：额外描边宽度（vp），0 为当前标准粗细（只 fillText）。
   * 四档逐级上调，最高档 2.4vp（约等于标准字形再加粗一半）。
   */
  static readonly DANMAKU_WEIGHTS: Array<number> = [0, 0.8, 1.6, 2.4];
  static readonly WEIGHT_LABELS: Array<string> = ['标准', '加粗', '粗', '特粗'];

  /** 视频播放模式（横屏）：0 单集循环 / 1 随机连播 / 2 停止推荐 */
  static readonly PLAY_MODE_LABELS: Array<string> = ['单集循环', '随机连播', '停止推荐'];
  /**
   * 竖屏播放模式（V2.1.9）：0 单集循环 / 1 随机连播 / 2 合集连播 / 3 合集循环。
   * 默认 1 随机连播。四项都在设置菜单里显示，否则切到别的模式后无法再切回随机连播。
   * 值通过 PORTRAIT_PLAY_MODE_VALUES 映射，避免下标与枚举错位。
   */
  static readonly PORTRAIT_PLAY_MODE_LABELS: Array<string> = ['单集循环', '随机连播', '合集连播', '合集循环'];
  static readonly PORTRAIT_PLAY_MODE_VALUES: Array<number> = [0, 1, 2, 3];
  /** 全屏模式锁定图标位置（V2.2.3 补充）：0 左侧 / 1 右侧，默认左侧 */
  static readonly LOCK_POS_LABELS: Array<string> = ['左侧', '右侧'];
  /** 直播默认画质档位（P2-2）：对应直播取流的 qn */
  static readonly LIVE_QUALITIES: Array<number> = [0, 80, 150, 400, 10000, 20000];
  static readonly LIVE_QUALITY_LABELS: Array<string> = ['自动', '流畅', '高清', '超清', '蓝光', '原画'];
  /** 音频设置选项（P2-3） */
  static readonly DECODE_LABELS: Array<string> = ['自动', '硬解优先', '软解优先'];
  static readonly CODEC_LABELS: Array<string> = ['自动（AVC 优先）', 'AVC (H.264)', 'HEVC (H.265)'];
  static readonly SYNC_LABELS: Array<string> = ['音画同步', '音频主时钟', '视频主时钟'];
  /** 空降助手分类跳过类型（P1-5，对齐 PiliNara SkipType） */
  static readonly SB_MODE_KEYS: Array<string> = ['always', 'once', 'manual', 'show', 'off'];
  static readonly SB_MODE_LABELS: Array<string> = ['总是跳过', '跳过一次', '手动跳过', '仅显示', '禁用'];

  /** qn → 展示名（自动按实际请求档位显示） */
  static qualityName(qn: number): string {
    switch (qn) {
      case 80:
        return '1080P';
      case 64:
        return '720P';
      case 32:
        return '480P';
      case 16:
        return '360P';
      default:
        return qn > 0 ? `${qn}` : '自动';
    }
  }

  quality: number = 0;
  /** 终端继续播放：上次播放到的位置按 bvid 记录，下次进入自动续播 */
  continuePlay: boolean = true;
  miniProgress: boolean = false;
  quickGestures: boolean = true;
  longPressSpeed: number = 2;
  playMode: number = 2;
  /** 竖屏播放模式，默认 1 随机连播（不显示在菜单里） */
  portraitPlayMode: number = 1;
  /** 全屏模式锁定图标位置：0 左侧 / 1 右侧（V2.2.3 补充） */
  lockPos: number = 0;
  danmakuOn: boolean = true;
  /** 显示 CC 字幕（P0-3）：自动选择中文轨并跟随进度绘制；V2.2.6 起默认关闭 */
  subtitleOn: boolean = false;
  danmakuArea: number = 1;
  danmakuOpacity: number = 1;
  danmakuSize: number = PlayerPrefs.DANMAKU_SIZE_DEFAULT;
  /** 弹幕粗细（V2.2.6）：0 标准，逐级加粗到 2.4vp */
  danmakuWeight: number = 0;
  danmakuSpeed: number = 1;
  /** 弹幕海量模式（V2.2.6）：轨道占满后仍显示，允许重叠而不是丢弃 */
  danmakuMassive: boolean = false;
  /** 推荐视频过滤词：中文逗号分隔，命中标题的推荐视频不再出现在播放页推荐里 */
  filterRecommend: string = '';
  /** 视频弹幕过滤词：中文逗号分隔，命中的弹幕不上屏 */
  filterDanmaku: string = '';
  /** 空降助手启用分类（V2.2.1）：逗号分隔的 category 串，默认三大主流类全开 */
  sbCategories: string = 'sponsor,selfpromo,interaction';
  /** 空降助手每类跳过类型（P1-5）：形如 "sponsor:always,selfpromo:off"，缺省回落到 sbCategories */
  sbModes: string = '';
  /** 空降助手服务器地址（P1-5） */
  sbServer: string = 'https://bsb.prts.cc';
  /** 空降助手用户 ID：上报统计用，首次自动生成 32 位十六进制 */
  sbUserId: string = '';
  /** 空降助手最短片段时长（秒）：短于该值的片段忽略，默认 0 */
  sbLimit: number = 0;
  sbToast: boolean = true;
  sbSkipWhenSeek: boolean = true;
  sbTrack: boolean = true;
  /** 画质设置（P2-2） */
  wifiQuality: number = 0;
  cellQuality: number = 0;
  liveQuality: number = 0;
  noLogin1080: boolean = true;
  autoDownQuality: boolean = true;
  smoothMode: boolean = false;
  /** B 站定向流量支持：自动启用（UI 只读展示） */
  biliTraffic: boolean = true;
  /** 音频设置（P2-3） */
  audioDecodeMode: number = 0;
  audioPreferCodecs: number = 0;
  audioSyncMode: number = 0;
  audioMaxVolume: number = 100;
  audioLoudnorm: boolean = false;
  audioBufferSec: number = 30;
  audioBufferMaxMb: number = 0;
  /** 评论过滤（P1-7） */
  commentFilterOn: boolean = false;
  /** 0 小杯 / 1 标准（默认）/ 2 杀戮 / 3 只屏蔽 @ */
  commentFilterTier: number = 1;
  /** 0 只滤楼中楼 / 1 整楼隐藏 / 2 不管楼中楼 */
  commentFilterSub: number = 0;
  commentFilterWords: string = '';
  commentFilterNames: string = '';

  static async load(context: common.UIAbilityContext): Promise<PlayerPrefs> {
    const result: PlayerPrefs = new PlayerPrefs();
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PlayerPrefs.STORE);
      result.quality = store.getSync('quality', 0) as number;
      result.continuePlay = store.getSync('continue_play', true) as boolean;
      result.miniProgress = store.getSync('mini_progress', false) as boolean;
      result.quickGestures = store.getSync('quick_gestures', true) as boolean;
      result.longPressSpeed = store.getSync('long_press_speed', 2) as number;
      result.playMode = store.getSync('play_mode', 2) as number;
      result.portraitPlayMode = store.getSync('portrait_play_mode', 1) as number;
      result.lockPos = store.getSync('lock_pos', 0) as number;
      result.danmakuOn = store.getSync('danmaku_on', true) as boolean;
      result.subtitleOn = store.getSync('subtitle_on', false) as boolean;
      result.danmakuArea = store.getSync('danmaku_area', 1) as number;
      result.danmakuOpacity = store.getSync('danmaku_opacity', 1) as number;
      result.danmakuSize = PlayerPrefs.snapSize(store.getSync('danmaku_size', PlayerPrefs.DANMAKU_SIZE_DEFAULT) as number);
      result.danmakuWeight = PlayerPrefs.snapWeight(store.getSync('danmaku_weight', 0) as number);
      result.danmakuSpeed = store.getSync('danmaku_speed', 1) as number;
      result.danmakuMassive = store.getSync('danmaku_massive', false) as boolean;
      result.filterRecommend = store.getSync('filter_recommend', '') as string;
      result.filterDanmaku = store.getSync('filter_danmaku', '') as string;
      result.sbCategories = store.getSync('sb_categories', 'sponsor,selfpromo,interaction') as string;
      result.sbModes = store.getSync('sb_modes', '') as string;
      result.sbServer = store.getSync('sb_server', 'https://bsb.prts.cc') as string;
      result.sbUserId = store.getSync('sb_user_id', '') as string;
      result.sbLimit = store.getSync('sb_limit', 0) as number;
      result.sbToast = store.getSync('sb_toast', true) as boolean;
      result.sbSkipWhenSeek = store.getSync('sb_skip_when_seek', true) as boolean;
      result.sbTrack = store.getSync('sb_track', true) as boolean;
      result.wifiQuality = store.getSync('wifi_quality', 0) as number;
      result.cellQuality = store.getSync('cell_quality', 0) as number;
      result.liveQuality = store.getSync('live_quality', 0) as number;
      result.noLogin1080 = store.getSync('no_login_1080', true) as boolean;
      result.autoDownQuality = store.getSync('auto_down_quality', true) as boolean;
      result.smoothMode = store.getSync('smooth_mode', false) as boolean;
      result.biliTraffic = true;
      result.audioDecodeMode = store.getSync('audio_decode_mode', 0) as number;
      result.audioPreferCodecs = store.getSync('audio_prefer_codecs', 0) as number;
      result.audioSyncMode = store.getSync('audio_sync_mode', 0) as number;
      result.audioMaxVolume = store.getSync('audio_max_volume', 100) as number;
      result.audioLoudnorm = store.getSync('audio_loudnorm', false) as boolean;
      result.audioBufferSec = store.getSync('audio_buffer_sec', 30) as number;
      result.audioBufferMaxMb = store.getSync('audio_buffer_max_mb', 0) as number;
      result.commentFilterOn = store.getSync('comment_filter_on', false) as boolean;
      result.commentFilterTier = store.getSync('comment_filter_tier', 1) as number;
      result.commentFilterSub = store.getSync('comment_filter_sub', 0) as number;
      result.commentFilterWords = store.getSync('comment_filter_words', '') as string;
      result.commentFilterNames = store.getSync('comment_filter_names', '') as string;
      if (result.sbUserId.length === 0) {
        result.sbUserId = PlayerPrefs.newSbUserId();
        store.putSync('sb_user_id', result.sbUserId);
        await store.flush();
      }
    } catch (err) {
      console.warn(`MuLiPrefs load failed: ${String(err)}`);
    }
    return result;
  }

  async save(context: common.UIAbilityContext, key: string, value: number | boolean | string): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PlayerPrefs.STORE);
      // 调用方传的是内存字段名（驼峰，如 miniProgress），load() 读的是磁盘字段名（下划线），
      // 必须在这里统一映射，否则写进去读不出来、每次重启都回默认值。
      store.putSync(PlayerPrefs.diskKey(key), value);
      await store.flush();
    } catch (err) {
      console.warn(`MuLiPrefs save ${key} failed: ${String(err)}`);
    }
  }

  /** 内存字段名 → 磁盘字段名（与 load() 中 getSync 的 key 一一对应） */
  private static diskKey(key: string): string {
    switch (key) {
      case 'quality':
        return 'quality';
      case 'continuePlay':
        return 'continue_play';
      case 'miniProgress':
        return 'mini_progress';
      case 'quickGestures':
        return 'quick_gestures';
      case 'longPressSpeed':
        return 'long_press_speed';
      case 'playMode':
        return 'play_mode';
      case 'portraitPlayMode':
        return 'portrait_play_mode';
      case 'lockPos':
        return 'lock_pos';
      case 'danmakuOn':
        return 'danmaku_on';
      case 'subtitleOn':
        return 'subtitle_on';
      case 'danmakuArea':
        return 'danmaku_area';
      case 'danmakuOpacity':
        return 'danmaku_opacity';
      case 'danmakuSize':
        return 'danmaku_size';
      case 'danmakuWeight':
        return 'danmaku_weight';
      case 'danmakuSpeed':
        return 'danmaku_speed';
      case 'danmakuMassive':
        return 'danmaku_massive';
      case 'filterRecommend':
        return 'filter_recommend';
      case 'filterDanmaku':
        return 'filter_danmaku';
      case 'sbCategories':
        return 'sb_categories';
      case 'sbModes':
        return 'sb_modes';
      case 'sbServer':
        return 'sb_server';
      case 'sbUserId':
        return 'sb_user_id';
      case 'sbLimit':
        return 'sb_limit';
      case 'sbToast':
        return 'sb_toast';
      case 'sbSkipWhenSeek':
        return 'sb_skip_when_seek';
      case 'sbTrack':
        return 'sb_track';
      case 'wifiQuality':
        return 'wifi_quality';
      case 'cellQuality':
        return 'cell_quality';
      case 'liveQuality':
        return 'live_quality';
      case 'noLogin1080':
        return 'no_login_1080';
      case 'autoDownQuality':
        return 'auto_down_quality';
      case 'smoothMode':
        return 'smooth_mode';
      case 'audioDecodeMode':
        return 'audio_decode_mode';
      case 'audioPreferCodecs':
        return 'audio_prefer_codecs';
      case 'audioSyncMode':
        return 'audio_sync_mode';
      case 'audioMaxVolume':
        return 'audio_max_volume';
      case 'audioLoudnorm':
        return 'audio_loudnorm';
      case 'audioBufferSec':
        return 'audio_buffer_sec';
      case 'audioBufferMaxMb':
        return 'audio_buffer_max_mb';
      case 'commentFilterOn':
        return 'comment_filter_on';
      case 'commentFilterTier':
        return 'comment_filter_tier';
      case 'commentFilterSub':
        return 'comment_filter_sub';
      case 'commentFilterWords':
        return 'comment_filter_words';
      case 'commentFilterNames':
        return 'comment_filter_names';
      default:
        return key;
    }
  }

  /**
   * 把磁盘上的字号吸到当前档位表里（V2.1.6 改过档位：老值 18/22/26 不能直接用）。
   * 取最近的档位，宁可小一点也不要突然变大。
   */
  static snapSize(value: number): number {
    let best: number = PlayerPrefs.DANMAKU_SIZE_DEFAULT;
    let bestGap: number = Number.MAX_VALUE;
    for (let i = 0; i < PlayerPrefs.DANMAKU_SIZES.length; i++) {
      const size: number = PlayerPrefs.DANMAKU_SIZES[i];
      const gap: number = Math.abs(size - value);
      if (gap < bestGap) {
        bestGap = gap;
        best = size;
      }
    }
    return best;
  }

  /**
   * 弹幕粗细吸到档位表（V2.2.6）：旧值或非法值回落到最接近的档位。
   */
  static snapWeight(value: number): number {
    let best: number = 0;
    let bestGap: number = Number.MAX_VALUE;
    for (let i = 0; i < PlayerPrefs.DANMAKU_WEIGHTS.length; i++) {
      const weight: number = PlayerPrefs.DANMAKU_WEIGHTS[i];
      const gap: number = Math.abs(weight - value);
      if (gap < bestGap) {
        bestGap = gap;
        best = weight;
      }
    }
    return best;
  }

  /**
   * 过滤词解析：支持中文逗号 / 英文逗号 / 顿号 / 空格分隔，去空、去重。
   * 设置页与播放页共用同一套口径，避免两边理解不一致。
   */
  static keywords(text: string): Array<string> {
    const result: Array<string> = [];
    const parts: Array<string> = text.split(/[，,、\s]+/);
    for (let i = 0; i < parts.length; i++) {
      const word: string = parts[i].trim();
      if (word.length > 0 && result.indexOf(word) < 0) {
        result.push(word);
      }
    }
    return result;
  }

  /** text 是否命中任一关键词（包含即命中） */
  static hitKeyword(text: string, words: Array<string>): boolean {
    if (text.length === 0 || words.length === 0) {
      return false;
    }
    const lower: string = text.toLowerCase();
    for (let i = 0; i < words.length; i++) {
      if (lower.indexOf(words[i].toLowerCase()) >= 0) {
        return true;
      }
    }
    return false;
  }

  /** 空降分类串 → 启用列表（V2.2.1）：英文逗号分隔，去空 */
  static sbCategoryList(text: string): Array<string> {
    const out: Array<string> = [];
    const parts: Array<string> = text.split(',');
    for (let i = 0; i < parts.length; i++) {
      const c: string = parts[i].trim();
      if (c.length > 0 && out.indexOf(c) < 0) {
        out.push(c);
      }
    }
    return out;
  }

  /** 生成空降助手用户 ID（32 位十六进制，对齐 PiliNara 的 Digest(16 随机字节)） */
  static newSbUserId(): string {
    const chars: string = '0123456789abcdef';
    let out: string = '';
    for (let i = 0; i < 32; i++) {
      out += chars.charAt(Math.floor(Math.random() * 16));
    }
    return out;
  }

  /**
   * 取某分类的跳过类型（P1-5）。
   * 优先读 sbModes 的 "cat:mode" 映射；没有映射时回落到旧的 sbCategories（命中 = always，否则 off）。
   */
  static sbMode(modes: string, categories: string, category: string): string {
    const parts: Array<string> = modes.split(',');
    for (let i = 0; i < parts.length; i++) {
      const pair: Array<string> = parts[i].trim().split(':');
      if (pair.length === 2 && pair[0].trim() === category) {
        const mode: string = pair[1].trim();
        if (PlayerPrefs.SB_MODE_KEYS.indexOf(mode) >= 0) {
          return mode;
        }
      }
    }
    return PlayerPrefs.sbCategoryList(categories).indexOf(category) >= 0 ? 'always' : 'off';
  }

  /** 写某分类的跳过类型（P1-5）：更新 sbModes 映射，并把非 off 的分类同步进 sbCategories */
  static sbModesSet(modes: string, categories: string, category: string, mode: string): string {
    const map: Map<string, string> = new Map<string, string>();
    const parts: Array<string> = modes.split(',');
    for (let i = 0; i < parts.length; i++) {
      const pair: Array<string> = parts[i].trim().split(':');
      if (pair.length === 2 && pair[0].trim().length > 0) {
        map.set(pair[0].trim(), pair[1].trim());
      }
    }
    map.set(category, mode);
    const out: Array<string> = [];
    map.forEach((value: string, key: string) => {
      out.push(`${key}:${value}`);
    });
    return out.join(',');
  }

  /** 进度按 bvid 存储：key 形如 progress_BV1xx，仅断点续播开启时读写 */
  static async loadProgress(context: common.UIAbilityContext, bvid: string): Promise<number> {
    if (bvid.length === 0) {
      return 0;
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PlayerPrefs.STORE);
      return store.getSync(`progress_${bvid}`, 0) as number;
    } catch (err) {
      return 0;
    }
  }

  static async saveProgress(context: common.UIAbilityContext, bvid: string, positionMs: number): Promise<void> {
    if (bvid.length === 0) {
      return;
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PlayerPrefs.STORE);
      store.putSync(`progress_${bvid}`, Math.max(0, Math.floor(positionMs)));
      await store.flush();
    } catch (err) {
      console.warn(`MuLiPrefs save progress failed: ${String(err)}`);
    }
  }
}
