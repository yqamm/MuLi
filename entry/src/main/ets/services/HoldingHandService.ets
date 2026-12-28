import { motion } from '@kit.MultimodalAwarenessKit';
import { AppPrefs } from './AppPrefs';

/**
 * 智感握持（V2.2.4 补充）：监听系统「握持手」事件，把当前握持侧写到 AppStorage。
 *
 * 只负责「传感器 → 状态」：开关在「我的 - 设置 - 通用设置 - 快捷操作」，
 * 关闭或设备不支持时固定回右侧（不给页面留脏状态）。
 * 需要 ohos.permission.DETECT_GESTURE（system_grant），已在 module.json5 声明。
 */
export class HoldingHandService {
  /** 当前握持侧：'left' / 'right'（AppStorage key） */
  static readonly KEY_HOLD_SIDE: string = 'muli_holdSide';
  private static subscribed: boolean = false;
  private static callback: Callback<motion.HoldingHandStatus> | undefined = undefined;

  /** 设备是否支持握持识别（按系统的 motion 能力判断） */
  static isSupported(): boolean {
    try {
      return canIUse('SystemCapability.MultimodalAwareness.Motion');
    } catch (err) {
      return false;
    }
  }

  /** 按开关与设备能力同步订阅状态（设置项切换 / 应用启动时调用） */
  static sync(): void {
    const enabled: boolean = AppStorage.get<boolean>(AppPrefs.KEY_HOLDING_HAND) ?? false;
    if (enabled && HoldingHandService.isSupported()) {
      HoldingHandService.start();
    } else {
      HoldingHandService.stop();
      AppStorage.setOrCreate(HoldingHandService.KEY_HOLD_SIDE, 'right');
    }
  }

  private static start(): void {
    if (HoldingHandService.subscribed) {
      return;
    }
    try {
      const cb: Callback<motion.HoldingHandStatus> = (status: motion.HoldingHandStatus) => {
        let side: string = '';
        if (status === motion.HoldingHandStatus.LEFT_HAND_HELD) {
          side = 'left';
        } else if (status === motion.HoldingHandStatus.RIGHT_HAND_HELD ||
          status === motion.HoldingHandStatus.BOTH_HANDS_HELD) {
          side = 'right';
        }
        if (side.length > 0) {
          AppStorage.setOrCreate(HoldingHandService.KEY_HOLD_SIDE, side);
        }
      };
      motion.on('holdingHandChanged', cb);
      HoldingHandService.callback = cb;
      HoldingHandService.subscribed = true;
    } catch (err) {
      console.warn(`MuLiHoldingHand subscribe failed: ${String(err)}`);
      HoldingHandService.subscribed = false;
    }
  }

  private static stop(): void {
    if (!HoldingHandService.subscribed) {
      return;
    }
    try {
      if (HoldingHandService.callback !== undefined) {
        motion.off('holdingHandChanged', HoldingHandService.callback);
      } else {
        motion.off('holdingHandChanged');
      }
    } catch (err) {
      console.warn(`MuLiHoldingHand unsubscribe failed: ${String(err)}`);
    }
    HoldingHandService.subscribed = false;
    HoldingHandService.callback = undefined;
  }
}
