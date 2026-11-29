import { avSession } from '@kit.AVSessionKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';

/**
 * 一次播放状态同步的参数。
 *
 * 用类而不是匿名对象：ArkTS 不允许把字面量对象当「结构化类型」传参，
 * 所以这里显式声明字段与初值，调用方 new 一个填好再交给 sync()。
 */
export class PlaybackSnapshot {
  /** 当前视频的 bvid：变了才重发元数据（标题 / UP 主 / 时长） */
  assetId: string = '';
  title: string = '';
  artist: string = '';
  /** 封面（远端 https 地址），交给系统试着取，取不到就用应用图标 */
  cover: string = '';
  playing: boolean = false;
  positionMs: number = 0;
  durationMs: number = 0;
  /** 画面宽高（px）：播控中心用它算画面比例 */
  width: number = 0;
  height: number = 0;
  speed: number = 1;
}

/**
 * 系统「播控中心 + 通知栏」的媒体会话（V2.1.3）。
 *
 * 为什么必须有它：
 * - 申请「音频播放」长时任务时，系统会校验本应用是否有**活跃的 AVSession**。
 *   之前只调 backgroundTaskManager.startBackgroundRunning 而没有会话，
 *   校验失败 → 长时任务根本没起来 → 退到桌面后被系统收回、画面自动暂停；
 * - 有了会话，通知栏 / 播控中心才会出现带封面、标题的播放卡片，
 *   并且能在播控中心里播放 / 暂停 / 拖动进度 / 上一首下一首。
 *
 * 用法：attach(context) 拿到会话 → sync(snapshot) 推状态 → release() 释放。
 * 播控中心发来的指令会回调到 onPlay / onPause / onSeek ... 由播放页实现。
 */
export class PlaybackSession {
  private session: avSession.AVSession | undefined = undefined;
  private attaching: boolean = false;
  private active: boolean = false;
  /** 上次发过元数据的 bvid：同一视频反复 sync 时不再重发，省掉一次 IPC */
  private publishedAsset: string = '';
  /** attach 彻底失败后的冷却截止时刻：避免每秒重试刷日志 */
  private retryAfter: number = 0;

  onPlay: () => void = () => {
  };
  onPause: () => void = () => {
  };
  onStop: () => void = () => {
  };
  onSeek: (ms: number) => void = () => {
  };
  onNext: () => void = () => {
  };
  onPrevious: () => void = () => {
  };
  onFastForward: (deltaMs: number) => void = () => {
  };
  onRewind: (deltaMs: number) => void = () => {
  };

  get isActive(): boolean {
    return this.active;
  }

  /**
   * 建立并激活会话（幂等：重复调用只在第一次真正创建）。
   *
   * @returns 会话是否可用；失败不抛，长时任务那边会按「拿不到会话」降级处理
   */
  async attach(context: common.UIAbilityContext): Promise<boolean> {
    if (this.session !== undefined) {
      return this.active;
    }
    if (this.attaching) {
      return this.active;
    }
    // 彻底失败后冷却 15 秒：进度回调每秒都会走一次 sync -> attach，
    // 不冷却就会每秒重试、每秒打一条失败日志（真机上一分钟能刷上百行）
    if (Date.now() < this.retryAfter) {
      return false;
    }
    this.attaching = true;
    try {
      let session: avSession.AVSession;
      try {
        session = await avSession.createAVSession(context, 'MuLi', 'video');
      } catch (createErr) {
        /**
         * 上一个播放页的会话还没销毁时报 "session is existed"（同一应用同期只允许一个会话）。
         * 直接把现成的取回来复用：既能把播控卡片接回来，也不会每帧重建一次。
         */
        session = await avSession.getAVSession(context);
        console.info(`MuLi playback session reused: ${String(createErr)}`);
      }
      this.bindSession(session);
      // 点卡片回播放页：这一步失败只影响「点通知能不能跳回来」，不能把会话一起赔进去
      try {
        const agent: WantAgent | undefined = await PlaybackSession.launchAgent(context);
        if (agent !== undefined) {
          await session.setLaunchAbility(agent);
        }
      } catch (err) {
        console.warn(`MuLi playback session launch ability failed: ${String(err)}`);
      }
      await session.activate();
      this.session = session;
      this.active = true;
      this.retryAfter = 0;
      this.publishedAsset = '';
      return true;
    } catch (err) {
      this.active = false;
      this.retryAfter = Date.now() + 15000;
      console.warn(`MuLi playback session failed: ${String(err)}`);
      return false;
    } finally {
      this.attaching = false;
    }
  }

  /**
   * 挂指令回调。
   *
   * 复用旧会话时它上面可能还挂着上一页的回调，所以先 off 再 on：
   * off(event) 不传回调会清掉该事件的全部监听，避免「点一次暂停，两页一起响应」。
   */
  private bindSession(session: avSession.AVSession): void {
    // 逐个 off（不用遍历字符串数组：avSession 的 off 是字面量联合类型，传 string 编译不过）
    try {
      session.off('play');
      session.off('pause');
      session.off('stop');
      session.off('playNext');
      session.off('playPrevious');
      session.off('seek');
      session.off('fastForward');
      session.off('rewind');
    } catch (err) {
      // 没有监听或事件名不支持时忽略
    }
    session.on('play', () => {
      this.onPlay();
    });
    session.on('pause', () => {
      this.onPause();
    });
    session.on('stop', () => {
      this.onStop();
    });
    session.on('playNext', () => {
      this.onNext();
    });
    session.on('playPrevious', () => {
      this.onPrevious();
    });
    session.on('seek', (time: number) => {
      this.onSeek(time);
    });
    session.on('fastForward', (time?: number) => {
      this.onFastForward(time !== undefined && time > 0 ? time : 5000);
    });
    session.on('rewind', (time?: number) => {
      this.onRewind(time !== undefined && time > 0 ? time : 5000);
    });
  }

  /** 推送当前播放状态；会话没建好时静默跳过（不阻塞播放本身） */
  async sync(snapshot: PlaybackSnapshot): Promise<void> {
    const session: avSession.AVSession | undefined = this.session;
    if (session === undefined || !this.active) {
      return;
    }
    try {
      if (snapshot.assetId.length > 0 && snapshot.assetId !== this.publishedAsset) {
        const meta: avSession.AVMetadata = {
          assetId: snapshot.assetId,
          title: snapshot.title,
          artist: snapshot.artist,
          duration: snapshot.durationMs
        };
        if (snapshot.cover.length > 0) {
          meta.mediaImage = snapshot.cover;
        }
        await session.setAVMetadata(meta);
        this.publishedAsset = snapshot.assetId;
      }
      const state: avSession.AVPlaybackState = {
        state: snapshot.playing
          ? avSession.PlaybackState.PLAYBACK_STATE_PLAY
          : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
        speed: snapshot.speed,
        // 位置必须带上「写入时刻」，系统据此推算实时进度（否则播控里的进度条会停住）
        position: {
          elapsedTime: Math.max(0, Math.floor(snapshot.positionMs)),
          updateTime: Date.now()
        },
        duration: Math.max(0, Math.floor(snapshot.durationMs))
      };
      if (snapshot.width > 0 && snapshot.height > 0) {
        state.videoWidth = snapshot.width;
        state.videoHeight = snapshot.height;
      }
      await session.setAVPlaybackState(state);
    } catch (err) {
      console.warn(`MuLi playback session sync failed: ${String(err)}`);
    }
  }

  /** 页面销毁：先停播再销毁会话，通知栏的卡片随之消失 */
  async release(): Promise<void> {
    const session: avSession.AVSession | undefined = this.session;
    this.session = undefined;
    this.active = false;
    this.publishedAsset = '';
    if (session === undefined) {
      return;
    }
    try {
      await session.setAVPlaybackState({
        state: avSession.PlaybackState.PLAYBACK_STATE_STOP
      });
    } catch (err) {
      // 会话已失效时忽略
    }
    try {
      session.off('play');
      session.off('pause');
      session.off('stop');
      session.off('playNext');
      session.off('playPrevious');
      session.off('seek');
      session.off('fastForward');
      session.off('rewind');
    } catch (err) {
      // 监听已被系统回收时忽略
    }
    try {
      await session.destroy();
    } catch (err) {
      console.warn(`MuLi playback session destroy failed: ${String(err)}`);
    }
  }

  /** 点通知栏卡片回到播放页：与长时任务通知复用同一个 WantAgent 构造方式 */
  private static async launchAgent(context: common.UIAbilityContext): Promise<WantAgent | undefined> {
    try {
      const want: Want = {
        bundleName: context.abilityInfo.bundleName,
        abilityName: context.abilityInfo.name
      };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (err) {
      console.warn(`MuLi playback session wantAgent failed: ${String(err)}`);
      return undefined;
    }
  }
}