import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { commonEventManager } from '@kit.BasicServicesKit';
import { BiliCookie } from '../services/BiliHttp';
import { AuthService } from '../services/AuthService';
import { PiPHost } from '../services/PiPHost';
import { RecommendProfile } from '../services/RecommendProfile';

/** 系统锁屏 / 解锁事件：锁屏一律暂停，回前台不自动续播（V2.1.9） */
const EVENT_SCREEN_OFF: string = 'usual.event.SCREEN_OFF';
const EVENT_SCREEN_ON: string = 'usual.event.SCREEN_ON';

const DOMAIN: number = 0x0001;
const TAG: string = 'MuLi';

export default class EntryAbility extends UIAbility {
  /** 锁屏 / 解锁事件订阅者（V2.1.9：锁屏一律暂停） */
  private screenEventSubscriber: commonEventManager.CommonEventSubscriber | undefined = undefined;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onCreate');
    this.subscribeScreenEvents();
    // 推荐个性化档案（V2.2.2）：看过去重 / 偏好标签，越早读越好
    RecommendProfile.init(this.context).catch((err: Error) => {
      hilog.error(DOMAIN, TAG, 'recommend profile init failed: %{public}s', err.message);
    });
    // 设备指纹与登录态都依赖 preferences，必须在首帧前就绪，否则首批请求会缺 cookie 被风控拦截
    BiliCookie.init(this.context).then(() => {
      // cookie 就绪后再恢复资料快照：restore 依赖 BiliCookie.isLogin() 判断是否该读
      AuthService.bind(this.context);
      if (AuthService.isLogin()) {
        AuthService.loadProfile().then(() => {
          AppStorage.setOrCreate('loginTick', Date.now());
        }).catch(() => {
          // 资料拉取失败不阻塞启动
        });
      }
    }).catch((err: Error) => {
      hilog.error(DOMAIN, TAG, 'cookie init failed: %{public}s', err.message);
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onDestroy');
    this.unsubscribeScreenEvents();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      this.applyWindowBackground(windowStage);
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'onForeground');
    // 播放页靠它做「中断续播」：切走再回来时从原进度接着放
    this.emitAppEvent('muli_app_foreground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'onBackground');
    this.emitAppEvent('muli_app_background');
  }

  /**
   * 订阅系统锁屏 / 解锁广播（V2.1.9）。
   * 锁屏一律暂停：不论用户是否双击暂停过，屏幕一灭就停播，解锁回前台也不自动续播。
   * 系统 SCREEN_OFF 广播在锁屏瞬间到达，比 onBackground 更准（切 app 不一定锁屏）。
   */
  private subscribeScreenEvents(): void {
    try {
      const subscriber: commonEventManager.CommonEventSubscriber =
        commonEventManager.createSubscriberSync({
          events: [EVENT_SCREEN_OFF, EVENT_SCREEN_ON]
        });
      commonEventManager.subscribeToEvent(subscriber, (data: commonEventManager.CommonEventData) => {
        if (data.event === EVENT_SCREEN_OFF) {
          hilog.info(DOMAIN, TAG, 'SCREEN_OFF: pause playback');
          // 画中画托管中的也要一起收掉，锁屏不留声音
          PiPHost.discard();
          this.emitAppEvent('muli_screen_off');
        } else if (data.event === EVENT_SCREEN_ON) {
          hilog.info(DOMAIN, TAG, 'SCREEN_ON: clear lock flag (no auto resume)');
          this.emitAppEvent('muli_screen_on');
        }
      });
      this.screenEventSubscriber = subscriber;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'subscribe screen events failed: %{public}s', String(err));
    }
  }

  private unsubscribeScreenEvents(): void {
    if (this.screenEventSubscriber === undefined) {
      return;
    }
    try {
      commonEventManager.unsubscribe(this.screenEventSubscriber);
    } catch (err) {
      // 系统已回收订阅时忽略
    }
    this.screenEventSubscriber = undefined;
  }

  /** 应用前后台事件：页面级订阅（eventHub），比 window 事件在各机型上更稳 */
  private emitAppEvent(name: string): void {
    try {
      this.context.eventHub.emit(name);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'emit %{public}s failed', name);
    }
  }

  /**
   * 首页返回：拦截已由 Index.ets 的 onBackPress() 完成（V2.2.0）。
   *
   * 不能在这里弹「确认退出」：UIAbility.onBackPressed 返回 true 的语义是「退到后台、不销毁」，
   * 应用会先退到后台，弹窗要等下次打开才可见。正确做法是 @Entry 首页的 onBackPress()
   * 就地消费返回手势并弹窗。这里只做兜底，保持系统默认行为（退后台、不销毁）。
   */
  onBackPressed(): boolean {
    return true;
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    hilog.info(DOMAIN, TAG, 'onConfigurationUpdate: colorMode=%{public}d', newConfig.colorMode ?? -1);
    // 深浅色 / 语言切换后重新对齐窗口底色，避免切换瞬间闪白
    const ctx = this.context;
    try {
      const win = window.getLastWindow(ctx);
      win.then((w: window.Window) => {
        w.setWindowBackgroundColor(this.pageBackgroundColor());
        this.applyTransparentNavBar(w);
      }).catch(() => {
        // 窗口尚未就绪，忽略
      });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'sync window background failed');
    }
  }

  /** 把页面底色同步到窗口背景，避免启动与切换时出现底色断层 */
  private applyWindowBackground(windowStage: window.WindowStage): void {
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      win.setWindowLayoutFullScreen(true).catch((err: Error) => {
        hilog.warn(DOMAIN, TAG, 'setWindowLayoutFullScreen failed: %{public}s', err.message);
      });
      win.setWindowBackgroundColor(this.pageBackgroundColor());
      this.applyTransparentNavBar(win);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setWindowBackgroundColor failed');
    }
  }

  /** 底部沉浸：导航区透明，透传页面背景色，去掉系统导航条的白色衬底 */
  private applyTransparentNavBar(win: window.Window): void {
    try {
      win.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000'
      })
        .catch((err: Error) => {
          hilog.warn(DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}s', err.message);
        });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setWindowSystemBarProperties sync failed');
    }
  }

  private pageBackgroundColor(): string {
    try {
      const color: number = this.context.resourceManager.getColorSync($r('app.color.bg_page').id);
      const hex: string = (color & 0xFFFFFF).toString(16);
      return `#${('000000' + hex).slice(-6)}`;
    } catch (err) {
      return '#F5F6F7';
    }
  }
}
