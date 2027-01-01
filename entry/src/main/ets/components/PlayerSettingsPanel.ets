import { common } from '@kit.AbilityKit';
import { PlayerPrefs } from '../services/PlayerPrefs';
import { AppPrefs } from '../services/AppPrefs';

const ROW_HEIGHT: number = 50;

/**
 * 播放设置（信息区「设置」tab 的内联内容页）。
 *
 * 形态说明（V2.0.4）：
 * - 不使用侧边栏 / 遮罩浮层，直接作为视频下方的内容区向下铺开，随页面一起滚动；
 * - 每个设置项一行，需要多选的行点击后在**行下方就地展开**选项列表（手风琴式向下写法），
 *   与旧版播放器的下拉菜单逻辑一致，但方向朝下、不再浮空。
 *
 * 分组：基础（清晰度 / 续播 / 迷你进度条 / 手势）、播放行为（长按倍速 / 播放模式 / 偏好 / 画中画四项）、
 * 弹幕设置（总开关 / 过滤词 / 显示区域 / 不透明度 / 字号 / 滚动速度，改动由播放页即时应用）。
 *
 * 边界（V2.1.0）：应用级设置（竖屏视频展示、推荐视频过滤词）只留在「我的 - 设置 - 播放页」，
 * 播放区设置面板不再重复出现，避免同一个开关两处入口、状态互相打架。
 *
 * 配色（V2.1.3）：本面板现在挂在系统级材质的半模态里，材质本身是半透明白，
 * 原本的 text_tertiary（#9499A0）压在上面几乎看不见，所以说明文字统一改成 text_primary，
 * 层级只靠字号（14 标题 / 12 分组名 / 11 说明）+ 字号以外不再用颜色降级；箭头图标保持 text_secondary。
 */
@Component
export struct PlayerSettingsPanel {
  @Link prefs: PlayerPrefs;
  onChanged: (key: string, value: number | boolean | string) => void = () => {
  };
  /** 偏好设置里「分享视频」调起系统分享（由播放页注入，面板本身不持有视频信息） */
  onShare: () => void = () => {
  };
  /** 偏好设置里「减推视频」回调（由播放页注入，写入首页减推记录并刷新） */
  onReduce: () => void = () => {
  };
  /**
   * 竖屏连播态（V2.1.9）：为 true 时「视频播放模式」行切换成竖屏口径
   * （单集循环 / 随机连播 / 合集连播 / 合集循环，四项都显示，默认随机连播）；
   * 横屏与普通播放页保持原样的三种模式。
   */
  isPortrait: boolean = false;
  /** 弹幕过滤词输入框是否展开 */
  @State filterEditing: boolean = false;
  @State filterDraft: string = '';
  /**
   * 档位 / 过滤词的本地镜像。
   * prefs 是 @Link 到普通类实例，改内部字段不会触发刷新（只有整体赋值才会），
   * 所以展示用的值必须放在 @State 里，改完当场回显。
   */
  @State qualityValue: number = 0;
  @State filterDanmakuValue: string = '';
  /** 其余下拉行的当前档位：同理，选中后必须有个 @State 变化，右侧文案才会跟着换 */
  @State playModeValue: number = 2;
  @State portraitPlayModeValue: number = 1;
  /** 全屏模式锁定图标位置（V2.2.3 补充）：0 左侧 / 1 右侧 */
  @State lockPosValue: number = 0;
  @State speedValue: number = 2;
  @State danmakuAreaValue: number = 1;
  @State danmakuOpacityValue: number = 1;
  @State danmakuSizeValue: number = 18;
  @State danmakuWeightValue: number = 0;
  @State danmakuSpeedValue: number = 1;
  /** 「显示字幕」受控状态：未配置服务时用户点开也要回弹到关闭 */
  @State subtitleOnView: boolean = false;
  /**
   * 画中画四开关（V2.1.3 补充）：走 AppStorage（AppPrefs），
   * 与「我的 - 设置 - 播放器」里的同名开关是同一批 key，两边任一处切换另一处即时更新。
   */
  @StorageLink(AppPrefs.KEY_PIP_ENABLED) pipEnabled: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_AUTO_ENTER) pipAutoEnter: boolean = false;
  @StorageLink(AppPrefs.KEY_PIP_KEEP_PLAYING) pipKeepPlaying: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_DANMAKU) pipDanmaku: boolean = false;
  /** 空降助手总开关（V2.2.1）：与设置页共用 AppStorage key */
  @StorageLink(AppPrefs.KEY_SB_ENABLED) sbEnabled: boolean = false;
  /** 视频自动播放（V2.2.3）：横竖屏两份设置共用同一开关 */
  @StorageLink(AppPrefs.KEY_AUTO_PLAY) autoPlay: boolean = false;
  /** 移动网络下允许自动播放（V2.2.3 二次补充）：默认关闭 */
  @StorageLink(AppPrefs.KEY_MOBILE_AUTO_PLAY) mobileAutoPlay: boolean = false;
  /** 「去配置」回调：由播放页注入，跳转 我的-设置-辅助功能 */
  onOpenAccessibility: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.qualityValue = this.prefs.quality;
    this.filterDanmakuValue = this.prefs.filterDanmaku;
    this.playModeValue = this.prefs.playMode;
    this.portraitPlayModeValue = this.prefs.portraitPlayMode;
    this.lockPosValue = this.prefs.lockPos;
    this.speedValue = this.prefs.longPressSpeed;
    this.danmakuAreaValue = this.prefs.danmakuArea;
    this.danmakuOpacityValue = this.prefs.danmakuOpacity;
    this.danmakuSizeValue = this.prefs.danmakuSize;
    this.danmakuWeightValue = this.prefs.danmakuWeight;
    this.danmakuSpeedValue = this.prefs.danmakuSpeed;
    this.subtitleOnView = this.prefs.subtitleOn;
  }

  /**
   * 下拉行当前档位下标 / 右侧文案。
   *
   * 做成「按 key 从 @State 里现算」的方法，而不是在 build 里算好当参数传给 @Builder——
   * @Builder 的值传参不具备响应式，选中后右侧文案不会变（曾实测：模式已切到「停止推荐」，
   * 行内仍显示「随机连播」）。在 Builder 内部读 @State 才会参与刷新。
   */
  private menuIndex(key: string): number {
    switch (key) {
      case 'quality':
        return this.indexOfValue(PlayerPrefs.QUALITIES, this.qualityValue);
      case 'longPressSpeed':
        return this.indexOfValue(PlayerPrefs.SPEEDS, this.speedValue);
      case 'playMode':
        return Math.max(0, Math.min(PlayerPrefs.PLAY_MODE_LABELS.length - 1, this.playModeValue));
      case 'portraitPlayMode': {
        // 四项 0/1/2/3 都在菜单里，用值表映射下标
        const index: number = PlayerPrefs.PORTRAIT_PLAY_MODE_VALUES.indexOf(this.portraitPlayModeValue);
        return index < 0 ? 0 : index;
      }
      case 'lockPos':
        return Math.max(0, Math.min(PlayerPrefs.LOCK_POS_LABELS.length - 1, this.lockPosValue));
      case 'danmakuArea':
        return this.indexOfValue(PlayerPrefs.DANMAKU_RATIOS, this.danmakuAreaValue);
      case 'danmakuOpacity':
        return this.indexOfValue(PlayerPrefs.DANMAKU_RATIOS, this.danmakuOpacityValue);
      case 'danmakuSize':
        return this.indexOfValue(PlayerPrefs.DANMAKU_SIZES, this.danmakuSizeValue);
      case 'danmakuWeight':
        return this.indexOfValue(PlayerPrefs.DANMAKU_WEIGHTS, this.danmakuWeightValue);
      case 'danmakuSpeed':
        return this.indexOfValue(PlayerPrefs.DANMAKU_SPEEDS, this.danmakuSpeedValue);
      default:
        return -1;
    }
  }

  private menuLabel(key: string): string {
    const index: number = this.menuIndex(key);
    switch (key) {
      case 'quality':
        return PlayerPrefs.QUALITY_LABELS[index];
      case 'longPressSpeed':
        return `${PlayerPrefs.SPEEDS[index].toFixed(2)}x`;
      case 'playMode':
        return PlayerPrefs.PLAY_MODE_LABELS[index];
      case 'portraitPlayMode':
        return PlayerPrefs.PORTRAIT_PLAY_MODE_LABELS[index];
      case 'lockPos':
        return PlayerPrefs.LOCK_POS_LABELS[index];
      case 'danmakuArea':
      case 'danmakuOpacity':
        return PlayerPrefs.RATIO_LABELS[index];
      case 'danmakuSize':
        return PlayerPrefs.SIZE_LABELS[index];
      case 'danmakuWeight':
        return PlayerPrefs.WEIGHT_LABELS[index];
      case 'danmakuSpeed':
        return PlayerPrefs.SPEED_LABELS[index];
      case 'preference':
        return '更多操作';
      default:
        return '';
    }
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private commitNumber(key: string, value: number): void {
    this.prefs.save(this.context(), key, value);
    this.onChanged(key, value);
  }

  private commitBoolean(key: string, value: boolean): void {
    this.prefs.save(this.context(), key, value);
    this.onChanged(key, value);
  }

  /**
   * 应用级开关：先写 AppStorage（同 key 的 @StorageLink 一起刷新），再落盘。
   * 画中画四项走这条路径，设置页与这里才能双向同步。
   */
  private commitAppBoolean(key: string, value: boolean): void {
    AppStorage.setOrCreate(key, value);
    AppPrefs.save(this.context(), key, value);
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
    } catch (err) {
      // 提示失败不影响设置本身
    }
  }

  /**
   * 字幕大模型服务是否已配置（V2.2.6）。
   * 当前版本只有占位，具体配置项下版本接入；这里始终视为未配置，
   * 后续接入后改为读取配置项 / 连通性检测结果。
   */
  private subtitleServiceReady(): boolean {
    return false;
  }

  /** 把字幕开关拉回关闭（同时落盘并通知播放页清掉字幕） */
  private keepSubtitleOff(): void {
    this.subtitleOnView = false;
    this.prefs.subtitleOn = false;
    this.commitBoolean('subtitleOn', false);
  }

  /**
   * 字幕开关提示（V2.2.6）：
   * 开启字幕需要外部大模型服务做翻译 / 转换，当前版本尚未配置——
   * 弹出「不开启 / 去配置」两个选项；无论用户选择哪一项或直接关掉弹窗，
   * 都不会自动打开字幕（只有用户显式选「去配置」才跳转，且开关仍保持关闭）。
   */
  private showSubtitleUnavailable(): void {
    // 弹窗出现前先确保关闭：用户不选择 / 点外部关闭时也不会自动开启
    this.keepSubtitleOff();
    try {
      this.getUIContext().showAlertDialog({
        title: '服务不可用',
        message: '请前往我的-设置-辅助功能-字幕配置',
        autoCancel: true,
        primaryButton: {
          value: '不开启',
          action: () => {
            this.keepSubtitleOff();
          }
        },
        secondaryButton: {
          value: '去配置',
          action: () => {
            this.keepSubtitleOff();
            this.onOpenAccessibility?.();
          }
        }
      });
    } catch (err) {
      // 弹窗失败时退化为 toast，至少让用户看到提示；字幕保持关闭
      this.keepSubtitleOff();
      this.toast('服务不可用，请前往我的-设置-辅助功能-字幕配置');
    }
  }

  private indexOfValue(values: Array<number>, value: number): number {
    const index: number = values.indexOf(value);
    return index < 0 ? 0 : index;
  }

  /** 下拉菜单选中回调：key 决定写入哪个字段 */
  private onPick(key: string, index: number): void {
    switch (key) {
      case 'quality':
        this.prefs.quality = PlayerPrefs.QUALITIES[index];
        this.qualityValue = this.prefs.quality;
        this.commitNumber('quality', this.prefs.quality);
        break;
      case 'longPressSpeed':
        this.prefs.longPressSpeed = PlayerPrefs.SPEEDS[index];
        this.speedValue = this.prefs.longPressSpeed;
        this.commitNumber('longPressSpeed', this.prefs.longPressSpeed);
        break;
      case 'playMode':
        this.prefs.playMode = index;
        this.playModeValue = index;
        this.commitNumber('playMode', index);
        break;
      case 'portraitPlayMode':
        this.prefs.portraitPlayMode = PlayerPrefs.PORTRAIT_PLAY_MODE_VALUES[index];
        this.portraitPlayModeValue = this.prefs.portraitPlayMode;
        this.commitNumber('portraitPlayMode', this.prefs.portraitPlayMode);
        break;
      case 'lockPos':
        this.prefs.lockPos = index;
        this.lockPosValue = index;
        this.commitNumber('lockPos', index);
        break;
      case 'danmakuArea':
        this.prefs.danmakuArea = PlayerPrefs.DANMAKU_RATIOS[index];
        this.danmakuAreaValue = this.prefs.danmakuArea;
        this.commitNumber('danmakuArea', this.prefs.danmakuArea);
        break;
      case 'danmakuOpacity':
        this.prefs.danmakuOpacity = PlayerPrefs.DANMAKU_RATIOS[index];
        this.danmakuOpacityValue = this.prefs.danmakuOpacity;
        this.commitNumber('danmakuOpacity', this.prefs.danmakuOpacity);
        break;
      case 'danmakuSize':
        this.prefs.danmakuSize = PlayerPrefs.DANMAKU_SIZES[index];
        this.danmakuSizeValue = this.prefs.danmakuSize;
        this.commitNumber('danmakuSize', this.prefs.danmakuSize);
        break;
      case 'danmakuWeight':
        this.prefs.danmakuWeight = PlayerPrefs.DANMAKU_WEIGHTS[index];
        this.danmakuWeightValue = this.prefs.danmakuWeight;
        this.commitNumber('danmakuWeight', this.prefs.danmakuWeight);
        break;
      case 'danmakuSpeed':
        this.prefs.danmakuSpeed = PlayerPrefs.DANMAKU_SPEEDS[index];
        this.danmakuSpeedValue = this.prefs.danmakuSpeed;
        this.commitNumber('danmakuSpeed', this.prefs.danmakuSpeed);
        break;
      case 'preference': {
        if (index === 0) {
          this.onShare();
        } else if (index === 1) {
          this.onReduce();
        } else {
          const labels: Array<string> = ['分享视频', '减推视频', '举报视频', '进小黑屋'];
          this.toast(`${labels[index]} 功能待接入`);
        }
        break;
      }
      default:
        break;
    }
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .width('100%')
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .padding({ top: 18, bottom: 6 })
  }

  @Builder
  toggleRow(title: string, hint: string, key: string, checked: boolean) {
    Row() {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
        Text(hint)
          .fontSize(11)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: checked })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((value: boolean) => {
          switch (key) {
            case 'continuePlay':
              this.prefs.continuePlay = value;
              break;
            case 'miniProgress':
              this.prefs.miniProgress = value;
              break;
            case 'quickGestures':
              this.prefs.quickGestures = value;
              break;
            case 'danmakuOn':
              this.prefs.danmakuOn = value;
              break;
            case 'danmakuMassive':
              this.prefs.danmakuMassive = value;
              break;
            default:
              break;
          }
          this.commitBoolean(key, value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_HEIGHT })
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  /**
   * 「显示字幕」专用开关行（V2.2.6）。
   * 与其他开关不同：服务未配置时点击开启不会生效，而是回弹到关闭并弹出
   * 「不开启 / 去配置」对话框；用户不选、点外部或返回关闭都保持关闭。
   */
  @Builder
  subtitleToggleRow() {
    Row() {
      Column({ space: 2 }) {
        Text('显示字幕')
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
        Text('自动加载视频 CC 字幕并跟随进度显示，优先中文轨')
          .fontSize(11)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: $$this.subtitleOnView })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((value: boolean) => {
          if (!value) {
            this.prefs.subtitleOn = false;
            this.commitBoolean('subtitleOn', false);
            return;
          }
          if (this.subtitleServiceReady()) {
            this.prefs.subtitleOn = true;
            this.commitBoolean('subtitleOn', true);
            return;
          }
          // 未配置服务：绝不自动开启，开关回弹，弹窗由用户选择「不开启」或「去配置」
          this.prefs.subtitleOn = false;
          this.showSubtitleUnavailable();
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_HEIGHT })
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  /**
   * 应用级开关行（画中画四项）：写 AppStorage + AppPrefs，
   * 不能复用上面那个 toggleRow（它只认 PlayerPrefs 的字段）。
   */
  @Builder
  appToggleRow(title: string, hint: string, key: string, checked: boolean) {
    Row() {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
        if (hint.length > 0) {
          Text(hint)
            .fontSize(11)
            .fontColor($r('app.color.text_primary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: checked })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((value: boolean) => {
          this.commitAppBoolean(key, value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_HEIGHT })
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  @Builder
  optionMenu(key: string, options: Array<string>, selectedIndex: number) {
    Menu() {
      ForEach(options, (label: string, index: number) => {
        MenuItem({ content: label })
          .selected(index === selectedIndex)
          .onClick(() => {
            this.onPick(key, index);
          })
      }, (label: string, index: number) => `${key}_${index}`)
    }
  }

  @Builder
  menuRow(title: string, key: string, options: Array<string>, hint: string) {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text(title)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
          if (hint.length > 0) {
            Text(hint)
              .fontSize(11)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.menuLabel(key))
          .fontSize(13)
          .fontColor($r('app.color.brand_primary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_secondary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ top: 8, bottom: 8 })
      .alignItems(VerticalAlign.Center)
      // 系统原生菜单（与设置页一致），选中项由 MenuItem.selected 打勾
      .bindMenu(this.optionMenu(key, options, this.menuIndex(key)), {
        placement: Placement.BottomRight
      })
    }
    .width('100%')
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  /** 过滤词摘要：最多显示两个词，再多就折叠成「等 N 个」 */
  private filterSummary(): string {
    const words: Array<string> = PlayerPrefs.keywords(this.filterDanmakuValue);
    if (words.length === 0) {
      return '未设置';
    }
    return words.length > 2 ? `${words[0]}、${words[1]} 等 ${words.length} 个` : words.join('、');
  }

  private applyFilter(): void {
    const text: string = this.filterDraft.trim();
    this.prefs.filterDanmaku = text;
    this.filterDanmakuValue = text;
    this.prefs.save(this.context(), 'filterDanmaku', text);
    this.onChanged('filterDanmaku', text);
    this.filterEditing = false;
    const count: number = PlayerPrefs.keywords(text).length;
    this.toast(count > 0 ? `已保存 ${count} 个过滤词` : '过滤词已清空');
  }

  /** 文本输入式设置行：点一下就在行下方展开输入框（手风琴式，不弹浮层） */
  @Builder
  filterRow(title: string, hint: string) {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text(title)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
          Text(hint)
            .fontSize(11)
            .fontColor($r('app.color.text_primary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.filterSummary())
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .constraintSize({ maxWidth: '38%' })

        SymbolGlyph(this.filterEditing
          ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_secondary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ top: 8, bottom: 8 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        if (this.filterEditing) {
          this.filterEditing = false;
          return;
        }
        this.filterEditing = true;
        this.filterDraft = this.filterDanmakuValue;
      })

      if (this.filterEditing) {
        Row({ space: 8 }) {
          TextInput({ text: this.filterDraft, placeholder: '关键词用中文逗号隔开，如：广告，剧透' })
            .layoutWeight(1)
            .height(38)
            .fontSize(13)
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(9)
            .padding({ left: 10, right: 10 })
            .onChange((value: string) => {
              this.filterDraft = value;
            })
          Text('保存')
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(15)
            .onClick(() => {
              this.applyFilter();
            })
        }
        .width('100%')
        .padding({ bottom: 10 })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  /** 播放质量行：读 @State qualityValue，档位改完当场回显 */
  @Builder
  qualityRow() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('默认清晰度')
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
          Text('切换后重新载入播放地址；未登录时服务端可能回落到 720P')
            .fontSize(11)
            .fontColor($r('app.color.text_primary'))
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(PlayerPrefs.QUALITY_LABELS[this.indexOfValue(PlayerPrefs.QUALITIES, this.qualityValue)])
          .fontSize(13)
          .fontColor($r('app.color.brand_primary'))
          .maxLines(1)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_secondary')])
          .margin({ left: 4 })
      }
      .width('100%')
      .constraintSize({ minHeight: ROW_HEIGHT })
      .padding({ top: 8, bottom: 8 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.optionMenu('quality', PlayerPrefs.QUALITY_LABELS, this.menuIndex('quality')), {
        placement: Placement.BottomRight
      })
    }
    .width('100%')
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  build() {
    Column() {
      this.sectionTitle('基础')
      this.qualityRow()
      this.menuRow('全屏模式锁定位置', 'lockPos', PlayerPrefs.LOCK_POS_LABELS,
        '全屏播放时锁定图标显示在左侧或右侧')
      // V2.2.6（需求 5.1）：显示字幕从「弹幕设置」移到基础类，排在视频自动播放之前
      this.subtitleToggleRow()
      this.appToggleRow('视频自动播放', '开启后，进入视频后自动播放',
        AppPrefs.KEY_AUTO_PLAY, this.autoPlay)
      this.appToggleRow('移动网络下允许播放', '开启后移动网络也会自动播放，注意流量使用',
        AppPrefs.KEY_MOBILE_AUTO_PLAY, this.mobileAutoPlay)
      this.toggleRow('中断继续播放', '被电话 / 切后台等打断后，回到本页自动从原进度接着放',
        'continuePlay', this.prefs.continuePlay)
      this.toggleRow('迷你进度条', '无操作时隐藏播放区界面，只在视频最低边留一条进度条',
        'miniProgress', this.prefs.miniProgress)
      this.toggleRow('快捷手势', '双击 / 滑动 / 长按加速', 'quickGestures', this.prefs.quickGestures)

      this.sectionTitle('播放行为')
      this.menuRow('长按默认倍速', 'longPressSpeed',
        PlayerPrefs.SPEEDS.map((speed: number): string => `${speed.toFixed(2)}x`),
        '长按画面任意位置生效，松手恢复')
      if (this.isPortrait) {
        // V2.1.9：竖屏连播用独立口径——四项都显示，默认随机连播
        this.menuRow('视频播放模式', 'portraitPlayMode', PlayerPrefs.PORTRAIT_PLAY_MODE_LABELS,
          '竖屏连播播完后的行为')
      } else {
        this.menuRow('视频播放模式', 'playMode', PlayerPrefs.PLAY_MODE_LABELS, '播完后的行为')
      }
      this.menuRow('偏好设置', 'preference',
        ['分享视频', '减推视频', '举报视频', '进小黑屋'], '互动接口待接入')
      // 画中画四项按规格并入「播放行为」（不再单开一组）：与「我的 - 设置 - 播放器」同一批 key
      this.appToggleRow('后台画中画', '关闭后不再进入小窗，切到后台也不会继续播放',
        AppPrefs.KEY_PIP_ENABLED, this.pipEnabled)
      this.appToggleRow('回到桌面或切换应用自动画中画', '开启后自动开启画中画，否则为手动开启。',
        AppPrefs.KEY_PIP_AUTO_ENTER, this.pipAutoEnter)
      this.appToggleRow('进入/退出画中画不自动暂停', '关闭后，进入或退出画中画时视频自动暂停',
        AppPrefs.KEY_PIP_KEEP_PLAYING, this.pipKeepPlaying)
      this.appToggleRow('画中画显示弹幕', '开启后，画中画将显示视频弹幕',
        AppPrefs.KEY_PIP_DANMAKU, this.pipDanmaku)

      // 空降助手（V2.2.1）：竖屏专属入口——总开关默认关，开启后出现「去配置」行，
      // 跳转「我的 - 设置 - 辅助功能 - 空降助手」专项页
      this.sectionTitle('空降助手')
      this.appToggleRow('助手总开关', '开启后，播放页提供空降时间点跳转提示',
        AppPrefs.KEY_SB_ENABLED, this.sbEnabled)
      if (this.sbEnabled) {
        Row() {
          Text('助手配置')
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
          Blank()
          Text('去配置')
            .fontSize(13)
            .fontColor($r('app.color.brand_primary'))
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([$r('app.color.text_secondary')])
            .margin({ left: 2 })
        }
        .width('100%')
        .constraintSize({ minHeight: ROW_HEIGHT })
        .padding({ top: 8, bottom: 8 })
        .alignItems(VerticalAlign.Center)
        .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
        .onClick(() => {
          this.onOpenAccessibility?.();
        })
      }

      this.sectionTitle('弹幕设置')
      this.toggleRow('显示弹幕', '关闭后不再拉取与绘制弹幕，只播放画面', 'danmakuOn', this.prefs.danmakuOn)
      // V2.2.6（需求 4.2）：海量模式参考 Pilink——轨道占满后仍继续显示，允许重叠而不是丢弃
      this.toggleRow('海量模式', '轨道占满后弹幕重叠显示，不再丢弃（参考 Pilink）', 'danmakuMassive', this.prefs.danmakuMassive)
      this.filterRow('视频弹幕过滤', '命中关键词的弹幕不会显示')
      this.menuRow('显示区域', 'danmakuArea', PlayerPrefs.RATIO_LABELS,
        '弹幕占画面高度的比例，越小越不挡画面')
      this.menuRow('不透明度', 'danmakuOpacity', PlayerPrefs.RATIO_LABELS,
        '调低后弹幕变淡，画面更清楚')
      this.menuRow('弹幕字号', 'danmakuSize', PlayerPrefs.SIZE_LABELS, '同时影响同屏轨道数量')
      // V2.2.6（需求 4.1）：弹幕粗细，当前标准为最细档，逐级加粗
      this.menuRow('弹幕粗细', 'danmakuWeight', PlayerPrefs.WEIGHT_LABELS, '标准为当前粗细，逐级加粗到最高档')
      this.menuRow('滚动速度', 'danmakuSpeed', PlayerPrefs.SPEED_LABELS, '调快后同一时间屏幕上的弹幕更少')

      Row().height(16)
    }
    .width('100%')
  }
}
