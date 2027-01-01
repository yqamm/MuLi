import { display, window, KeyboardAvoidMode, uiMaterial, FrameNode, LengthMetricsUnit } from '@kit.ArkUI';
import { connection } from '@kit.NetworkKit';
import { audio } from '@kit.AudioKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { pasteboard, BusinessError, power } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { BOTTOM_PAD_PHONE, PAGE_PADDING } from '../common/DesignSpec';
import { durationText, plainCount, shortCount } from '../common/Format';
import { AuthorStat, FavFolder, SeasonEpisode, UserOpenParam, UserProfile, VideoCard, VideoDetail, VideoOpenParam, emptyVideoCard } from '../model/BiliModels';
import { PlaySource, VideoService } from '../services/VideoService';
import { SubtitleItem, SubtitleParser, SubtitleTrack } from '../services/SubtitleService';
import { VideoPlayer } from '../services/VideoPlayer';
import { RecommendService } from '../services/RecommendService';
import { RecommendProfile } from '../services/RecommendProfile';
import { PlayerPrefs } from '../services/PlayerPrefs';
import { SponsorBlockService, SponsorSegment, SponsorCategory } from '../services/SponsorBlockService';
import {
  CommentEmote, CommentEmotePackage, CommentFeed, CommentPicture, CommentService, SubReplyFeed, VideoComment
} from '../services/CommentService';
import { DanmakuItem, DanmakuService } from '../services/DanmakuService';
import { CommentImageService, COMMENT_PICTURE_MAX } from '../services/CommentImageService';
import { CommentImageViewer } from '../components/CommentImageViewer';
import { InteractiveService, VideoRelation } from '../services/InteractiveService';
import { HiddenCommentStore } from '../services/HiddenCommentStore';
import { CommentFilterService } from '../services/CommentFilterService';
import { LibraryService } from '../services/LibraryService';
import { HistoryStore } from '../services/HistoryStore';
import { BiliCookie } from '../services/BiliHttp';
import { AuthService } from '../services/AuthService';
import { SearchBatch, SearchService, SearchUser } from '../services/SearchService';
import { SpaceService } from '../services/SpaceService';
import { PlaybackSession, PlaybackSnapshot } from '../services/PlaybackSession';
import { PlaybackGuard } from '../services/PlaybackGuard';
import { PiPRegistry } from '../services/PiPRegistry';
import { PiPHost } from '../services/PiPHost';
import { PiPStill } from '../services/PiPStill';
import { probeMediaTtfb, PlayStartupTrace } from '../services/PlayStartupTrace';
import { BackgroundPlaybackTask } from '../services/BackgroundPlaybackTask';
import { ListFooter, StateView } from '../components/StateView';
import { LevelBadge } from '../components/LevelBadge';
import { PlayerSettingsPanel } from '../components/PlayerSettingsPanel';
import { VideoStats } from '../components/VideoStats';
import { AppPrefs } from '../services/AppPrefs';
import { HoldingHandService } from '../services/HoldingHandService';
import { NAV_ID, pushParamPage } from '../common/AppNav';
import { WebLinkParam } from './WebLinkPage';
import { PiPWindow } from '@kit.ArkUI';

const PLAYER_BAR_HEIGHT: number = 44;
/** 本次进入软件后是否已经提示过移动网络播放流量提示（V2.2.3 二次补充） */
let mobileFirstTipShown: boolean = false;const PLAYER_CTRL_HEIGHT: number = 46;
/** 工具行高度（紧接画布，配色与画布一致） */
const ACTION_BAR_HEIGHT: number = 50;
/** 控制条无操作后自动隐藏的时长 */
const CONTROL_HIDE_MS: number = 4000;
/** HUD 停留时长 */
const HUD_HIDE_MS: number = 900;
/** 左右滑动每一档对应的像素距离与毫秒数（每档 5s） */
const SEEK_STEP_VP: number = 60;
const SEEK_STEP_MS: number = 5000;
/** 普通 / 全屏滑动区域判定：左 35% 亮度 / 右 35% 音量，中间为盲区 */
const SIDE_ZONE_RATIO: number = 0.35;
/** 竖屏连播滑动区域判定：视频竖直上半 50% 内，左 20% 亮度 / 右 20% 音量，中间为盲区 */
const PORTRAIT_SIDE_ZONE_RATIO: number = 0.20;
/** 信息区三个版块：与 Tabs 下标一一对应（支持左右滑动切换） */
const TAB_KEYS: Array<string> = ['brief', 'comments', 'settings'];
/** 评论输入框的组件 id：打开浮层后按 id 申请焦点，弹出键盘 */
const COMPOSER_INPUT_ID: string = 'muli_composer_input';
/** 播放页根节点的组件 id：用来判断这份页面实例是不是还挂在视图树上（见 checkZombiePage） */
const PAGE_ROOT_ID: string = 'muli_video_page_root';
/** 僵死页面自检间隔（毫秒） */
const ZOMBIE_CHECK_MS: number = 3000;
/**
 * 退到后台后等小窗起来的宽限（毫秒）。
 *
 * 2.1.9 之前是 2400ms：自动拉起小窗在慢一点的机器上要 3~4 秒（系统要建窗、复制画布），
 * 宽限一到就把播放器 pause 了，等小窗真的出来时里面只有冻住的一帧 ——
 * 用户报的「开画中画退桌面，小窗卡死」就是这么来的。宽限放到 6 秒，并且只在
 * 「小窗确实没起来」时才动手。
 */
const PIP_WAIT_MS: number = 6000;
/** 收藏面板里夹封面色块的高度（vp）：两列宽度约 165，16:9 左右最耐看 */
const FOLDER_COVER_H: number = 84;
/** 系统半模态承载的面板：收藏夹选择 / 播放设置 / 评论长按操作 / 视频合集选集 */
const SHEET_FAV: string = 'fav';
const SHEET_SETTINGS: string = 'settings';
const SHEET_COMMENT: string = 'comment';
const SHEET_COIN: string = 'coin';
/** V2.1.9：自由复制评论面板——正文可选中，用户自己决定复制哪一段 */
const SHEET_COPY_COMMENT: string = 'copyComment';
const SHEET_SEASON: string = 'season';
/**
 * 画中画内容的长边（px）：V2.1.3 起按视频**真实分辨率**的长宽比定窗口，
 * 横屏视频就是横的长方形，不再被系统按 9:16 竖窗塞进去留上下黑边。
 * 1280 是系统推荐的高清档位，长边定死后短边由比例推出。
 */
const PIP_LONG_EDGE: number = 1280;
/**
 * 画中画起窗看门狗（V2.1.5）。
 *
 * 实测：9:16 竖屏视频请求小窗时，系统的 startPiP() 会**不返回也不报错**，
 * 于是 pipStarting 永远为 true —— 之后每次点小窗都被开头那个 if 挡掉，
 * 用户看到的就是「竖屏进不去，切到下一个横屏也进不去」。
 * 这里给它一个上限：超时就按失败处理，并把控制器丢掉重建。
 */
const PIP_START_TIMEOUT_MS: number = 4500;
/** 画中画 / 播控中心里「前进 / 后退」一次跳多少毫秒（规格要求 5 秒） */
const PIP_SEEK_STEP_MS: number = 5000;
/** 评论输入的表情面板：b 站是纯文本表情，插入后按 [名称] 显示 */
const COMPOSER_EMOJIS: Array<string> = [
  'doge', '妙啊', '支持', '微笑', '笑哭', '鼓掌', '点赞', '吃瓜',
  '惊讶', '委屈', '思考', '大笑', '大哭', '喜欢', '害羞', '生气',
  'ok', '爱心', '难过', '调皮'
];
/** 竖屏连播：跟手拖拽的切换阈值上限（vp）；实际取画面盒高度的 22%，夹在 30~这个值之间 */
const PORTRAIT_SWITCH_TRIGGER_VP: number = 60;
/** 竖屏连播：轻扫判定（vp/s）。位移不够但甩得快也算切换，跟抖音/B 站一样 */
const PORTRAIT_SWITCH_VELOCITY: number = 780;
/** 竖屏连播：画面与顶栏之间留的呼吸空间（vp）。贴太紧看起来像顶到了返回图标 */
const PORTRAIT_TOP_GAP: number = 32;
/** 竖屏连播：底部给 UP 信息 / 进度条 / 操作行预留的高度（vp），画面不压到它们 */
const PORTRAIT_BOTTOM_RESERVE: number = 224;
/** 竖屏连播：滑出 / 滑入动画时长 */
const PORTRAIT_SLIDE_OUT_MS: number = 200;
const PORTRAIT_SLIDE_IN_MS: number = 240;
/**
 * 竖屏「前进历史」的有效期（ms，V2.2.2 补充）。
 *
 * 下滑回到上一条后，若在 5 秒内再次上滑：应回到刚才那条（前进历史）；
 * 停留超过 5 秒再上滑，就当作「看够了」，作废前进历史、换一条新的。
 */
const PORTRAIT_FORWARD_TTL_MS: number = 5000;
/** 弹幕画布重绘间隔（ms）：约 30fps，足够跟手，也不会把主线程画满 */
const DANMAKU_FRAME_MS: number = 33;
/** 弹幕横穿一屏的基准时长（ms，1.0x 速度）；乘速度倍率后变快变慢 */
const DANMAKU_TRAVEL_MS: number = 9000;
/** 顶部 / 底部固定弹幕停留时长 */
const DANMAKU_FIXED_MS: number = 4200;
/** 同屏最多渲染多少条，超出直接丢弃（弹幕海也不至于把帧率拖垮） */
const DANMAKU_MAX_ACTIVE: number = 90;
/**
 * 弹幕渲染上限放宽（V2.2.3 补充）：原来的 90 条上限叠加保守的轨道占用时间，
 * 在官方弹幕密集的片段上会明显少显示一大截。密度由轨道数自然约束，这里只留一个
 * 防失控的硬上限；画布是逐帧重绘，几百条文本填充仍远低于 30fps 的预算。
 */
const DANMAKU_MAX_ACTIVE_CEILING: number = 360;
/** 轨道全占时允许提前复用的时间窗（ms，V2.2.3 补充）：只差这一小段就直接叠上去 */
const DANMAKU_REUSE_WINDOW_MS: number = 260;
/** 一键三连长按绕圈时长（ms，V2.2.3 补充）：长按后圈走满才触发，中途松手取消 */
const TRIPLE_HOLD_MS: number = 900;
/** 一键三连绕圈刷新间隔（ms） */
const TRIPLE_TICK_MS: number = 30;
/** 弹幕输入框 id：打开浮层后按 id 申请焦点 */
const DANMAKU_INPUT_ID: string = 'muli_danmaku_input';
/**
 * 视频区顶栏图标是否带半透明圆底。
 * V2.1.0 按要求「去除图标阴影」：圆底本质是一块 scrim 色块，在亮画面上很像一圈阴影，
 * 置 false 后只保留图标本体。若在亮背景下看不清，改回 true 即可恢复。
 */
const TOP_ICON_CHIP_BG: boolean = false;
/** 竖屏化视频（9:16）在横屏区可拉伸到的最大高度：占整屏比例，留一截给下方推荐 */
const VERTICAL_MAX_STAGE_RATIO: number = 0.80;
/** 拉伸到该比例（含）即松手进入竖屏模式 */
const VERTICAL_ENTER_RATIO: number = 0.76;

/** 评论正文的富文本片段：url 非空 = 表情图片，mention = 命中 @某人（上品牌色），link 非空 = 超链接 */
class CommentSegment {
  text: string = '';
  url: string = '';
  mention: boolean = false;
  link: string = '';

  constructor(text: string, url: string, mention: boolean = false, link: string = '') {
    this.text = text;
    this.url = url;
    this.mention = mention;
    this.link = link;
  }
}

/** 楼中楼的一行：item 是回复本身，depth 是嵌套层级（0 = 直接回复楼主） */
class SubRow {
  item: VideoComment = new VideoComment();
  depth: number = 0;

  constructor(item: VideoComment, depth: number) {
    this.item = item;
    this.depth = depth;
  }
}

/** 竖屏连播的上下切换历史：下滑时回到上一条，只需记住它从哪来、封面长什么样 */
class PortraitEntry {
  param: VideoOpenParam = new VideoOpenParam('', 0, 0);
  cover: string = '';

  constructor(param: VideoOpenParam, cover: string) {
    this.param = param;
    this.cover = cover;
  }
}

/**
 * 竖屏连播的「下一支」预取结果。
 *
 * 上滑切换之所以会黑屏 3~5s，是因为播放地址是松手后才去请求的（详情 + 取流 + prepare）。
 * 提前把这三步做完放在这里，松手时只要 setSource 就能出画。
 */
class PortraitPrefetch {
  param: VideoOpenParam = new VideoOpenParam('', 0, 0);
  detail: VideoDetail = new VideoDetail();
  /** 预取到的播放源（V2.1.5 起带音轨：DASH 视频轨 + 独立音轨） */
  source: PlaySource = new PlaySource();
  /** V2.1.9：预取来源——'random' 信息流随机下一条 / 'season' 合集下一集 */
  kind: string = 'random';

  constructor(param: VideoOpenParam, detail: VideoDetail, source: PlaySource) {
    this.param = param;
    this.detail = detail;
    this.source = source;
  }
}

/** 竖屏连播画面盒的位置与高度（vp）：画面层与切换垫层共用同一套几何，切起来才不会跳 */
class PortraitFrame {
  top: number = 0;
  height: number = 0;

  constructor(top: number, height: number) {
    this.top = top;
    this.height = height;
  }
}

/**
 * 正在画布上的一条弹幕。
 *
 * 时间一律用「视频时间轴」（毫秒）而不是墙钟：暂停时进度不走，弹幕就停在原地；
 * 拖动进度条跳回去时，靠这个判断哪些要清掉、哪些要补出来。
 */
class ActiveDanmaku {
  text: string = '';
  color: string = '#FFFFFF';
  /** 落在第几条轨道（0 在最上） */
  lane: number = 0;
  /** 从底部往上数的轨道（mode 4 用） */
  fromBottom: boolean = false;
  /** 顶部 / 底部固定弹幕：不横向移动，停留几秒后淡出 */
  fixed: boolean = false;
  /** 进入时间轴的时刻（ms） */
  bornMs: number = 0;
  /** 存活时长（ms） */
  durationMs: number = 0;
  /** 文本宽度（vp），画布量过一次就存下来，避免每帧 measureText */
  width: number = 0;
}

/** 一条弹幕轨道的占用情况：freeAt 之前不再往这条轨道塞新弹幕，避免叠字 */
class DanmakuLane {
  freeAt: number = 0;
}

/**
 * 弹幕可绘制区域的几何（V2.1.3 修正）。
 *
 * 旧实现是「轨道数 = floor(区域高 / 轨道高)」，再固定按「字号 × 1.6」的行高摆放：
 * 显示区域选 25% 时，手机竖屏的视频区只有 200 多 vp，25% 约 45~55vp，
 * floor(50 / 29) = 1 —— 整个 25% 区域只能放一条轨道，所有弹幕都挤在同一条线上叠字，
 * 这正是「25% 只显示在一条线」的根因。
 *
 * 现在改成：先按比例算出整段区域高度，再按区域**均分**轨道（轨道数四舍五入至少 1 条），
 * 弹幕铺满整个显示区域，不再挤成一条线。
 */
class DanmakuLayout {
  /** 滚动 / 顶部固定弹幕区域的顶部（vp） */
  top: number = 0;
  /** 显示区域总高度（vp） */
  height: number = 0;
  /** 均分后每条轨道的高度（vp） */
  laneHeight: number = 20;
  /** 轨道条数 */
  lanes: number = 1;
}

/**
 * 评论输入卡里正在编辑的一张配图（V2.1.8）。
 *
 * 相册选完先本地预览（uri），同时上传；上传成功回填 url / 宽高，
 * 发送时只把已上传的图带进 pictures —— 本地文件不复制、不落缓存目录。
 */
class ComposerPicture {
  /** 相册临时 uri：仅用于上传前的本地预览 */
  uri: string = '';
  /** 上传后的网络地址；空串表示还没传完 */
  url: string = '';
  width: number = 0;
  height: number = 0;
  uploading: boolean = false;
  failed: boolean = false;
}

/**
 * 视频二级播放页（V2.0.3），路由 name = 'video'。
 *
 * 结构要点：
 * - 画布 XComponent 只有一个实例，全屏 / 竖屏摆放都只改外层容器高度，绝不切 if 分支，
 *   否则 surface 重建会让播放进度归零（历史回归）。
 * - 控制条 4s 无操作自动隐藏；双击播放暂停、左右滑快进快退、左亮度右音量、长按倍速。
 * - 信息区去掉卡片，简介 / 评论 / 设置走底部工具行；中间按钮切「竖屏摆放模式」（视频铺满+信息浮层）。
 * - 右侧设置面板承载播放器偏好；弹幕用一块 Canvas 按播放时间轴逐帧绘制，参数在设置面板里即时生效。
 */
@Component
export struct VideoPage {
  pathStack: NavPathStack | undefined = undefined;
  videoParam: VideoOpenParam = new VideoOpenParam('', 0, 0);
  @State detail: VideoDetail = new VideoDetail();
  @State loading: boolean = true;
  @State errorText: string = '';
  @State playError: string = '';
  @State playing: boolean = false;
  /** 作者关注态：以 relation 接口为准，进出播放页 / 从 UP 主页返回都重新核对 */
  @State authorFollowed: boolean = false;
  private authorFollowBusy: boolean = false;
  @State started: boolean = false;
  /** V2.2.2 补充：画面正在等数据（起播等首帧 / 播放中缓冲 / 停帧自救），用于显示加载转圈 */
  @State videoBuffering: boolean = false;
  @State positionMs: number = 0;
  @State durationMs: number = 0;
  /**
   * 精确进度（毫秒，不驱动 UI）。
   * positionMs 只在「显示的秒数变了」时更新，免得每秒重建整页；
   * 需要毫秒精度的逻辑（快进快退基准、写观看记录、播控中心快照）都读这个。
   */
  private positionRawMs: number = 0;
  /** 上一次刷新 positionMs 时显示的秒数 */
  private lastShownSec: number = -1;
  @State fullscreen: boolean = false;
  @State canvasHeight: number = 211;
  /** 竖屏连播模式：视频铺满整屏 + 右侧竖排互动 + 底部浮层（参考 B 站竖屏沉浸） */
  @State portraitMode: boolean = false;
  /** 竖屏模式下底部信息浮层是否展开（展开简介时浮层拉高） */
  @State portraitDescExpanded: boolean = false;
  /** 竖屏连播：底部 up 信息 + 视频名称是否显示（点击屏幕切换，进度条与操作行固定显示） */
  @State portraitInfoVisible: boolean = true;
  /** 竖屏连播：上下拖拽切换时，视频与浮层跟随手指的实时位移（vp，负值=向上滑出） */
  @State portraitDragY: number = 0;
  /** 竖屏连播：正在执行「滑出→切换→滑入」动画，动画期间忽略新手势 */
  private portraitSwitching: boolean = false;
  /** 视频真实比例（高 / 宽）：竖屏连播按它摆画面容器，避免画面居中后上方留一大片黑 */
  @State videoAspect: number = 0;
  /** 整屏高度（vp）：竖屏切换的滑出滑入距离基准 */
  @State stageH: number = 0;
  /** 竖屏连播：预取到的下一条封面（上滑时从底部露出，避免切换过程纯黑） */
  @State portraitNextCover: string = '';
  /** 竖屏连播：下滑时要回到的上一条封面 */
  @State portraitPrevCover: string = '';
  /** 从竖屏连播进的全屏：退出全屏要回到连播而不是普通播放页 */
  @State fullscreenFromPortrait: boolean = false;
  /** 评论长按弹窗（内容由系统半模态承载，这里只存「长按的是哪条」） */
  @State sheetComment: VideoComment = new VideoComment();
  @State sheetCommentIsSub: boolean = false;
  /** 控制条（返回 / 中央播放键 / 进度条）是否可见 */
  @State controlsVisible: boolean = true;
  /** 工具行当前选中的信息页：brief / comments / settings */
  @State infoTab: string = 'brief';
  /** 当前 Tabs 下标：与 infoTab 同步，支持左右滑动切换 */
  @State infoTabIndex: number = 0;
  /** 简介是否展开（参考图标题右侧箭头） */
  @State briefExpanded: boolean = false;
  /** 评论：按时间 / 按热度（2 = 时间，3 = 热度；V2.1.7 默认热度） */
  @State commentSort: number = CommentService.MODE_HOT;
  @State comments: Array<VideoComment> = [];
  /** UP 主置顶评论：固定排在列表最前，不随排序切换而变化 */
  @State commentPinned: Array<VideoComment> = [];
  @State commentsLoading: boolean = false;
  @State commentsError: string = '';
  @State commentTotal: number = 0;
  @State commentEnd: boolean = false;
  @State commentLoaded: boolean = false;
  /** 评论下拉刷新中（Refresh 容器的绑定值，松手后由加载逻辑置回 false） */
  @State commentRefreshing: boolean = false;
  /** 当前展开楼中楼的顶层评论 rpid（空 = 全部收起，一次只展开一条） */
  @State expandedRpid: string = '';
  /** 定位高亮中的评论 rpid（消息中心点进来的那条，3.5 秒后自动取消高亮） */
  @State focusedRpid: string = '';
  /** 当前楼中楼已加载的子回复 */
  @State subComments: Array<VideoComment> = [];
  /**
   * 点赞后自增，用来强制评论行重建。
   *
   * 楼中楼是挂在带参 @Builder 里画的，@Builder 传参不会登记依赖，
   * 只改 subComments 时那一层根本不会重新 build，看着就是「子回复点了赞没反应」。
   * 让每条评论的 key 带上这个计数，点赞后整行重建，父子两层都会刷新。
   */
  @State commentLikeTick: number = 0;
  @State subLoading: boolean = false;
  @State subEnd: boolean = true;
  @State subTotal: number = 0;
  /** 评论输入浮层 */
  @State composerVisible: boolean = false;
  @State composerText: string = '';
  @State composerSending: boolean = false;
  /** 正在回复的目标昵称（空 = 发顶层评论） */
  @State composerTarget: string = '';
  /** 键盘实际高度（vp），仅用于判断键盘是否弹出 */
  @State keyboardH: number = 0;
  /** 输入卡需要自己上移的距离：扣掉系统已经让出的高度，避免「页面被顶一次 + 卡片再抬一次」 */
  @State kbOffset: number = 0;
  /** 底部手势条高度（vp）：键盘收起时卡片内容要让开 */
  @State bottomInset: number = 0;
  /** 状态栏高度（vp）：本页铺满全屏（画布压到状态栏下面），顶部控件要自己让开 */
  @State topInset: number = 0;
  /** 输入卡下方的工具面板：'' = 收起，'emoji' = 表情 */
  @State composerPanel: string = '';
  /** 表情面板数据：按表情包分组（每次打开面板都刷新，避免只加载到一部分旧数据） */
  @State composerPackages: Array<CommentEmotePackage> = [];
  /** 当前选中的表情包下标 */
  @State composerPkgIndex: number = 0;
  @State composerEmotesLoading: boolean = false;
  @State composerEmotesError: boolean = false;
  /** 编辑器当前选区，插入表情 / @ 时按光标位置拼接 */
  @State selStart: number = -1;
  @State selEnd: number = -1;
  /** V2.1.9 @功能：主输入框输入 @ 后，输入框上方弹出用户搜索框 */
  @State mentionSearchVisible: boolean = false;
  @State mentionKeyword: string = '';
  @State mentionUsers: Array<SearchUser> = [];
  @State mentionLoading: boolean = false;
  /** 富文本编辑器控制器：@用户名用 StyledString 标红 */
  private composerController: RichEditorStyledStringController = new RichEditorStyledStringController();
  private mentionSearchController: TextInputController = new TextInputController();
  private mentionTick: number = 0;
  /** 评论配图（V2.1.8）：相册选的本地图 + 上传后的网络地址 */
  @State composerPics: Array<ComposerPicture> = [];
  /** 评论配图全屏预览：图片列表 / 起始下标 / 是否显示 */
  @State viewerVisible: boolean = false;
  @State viewerImages: Array<CommentPicture> = [];
  @State viewerIndex: number = 0;
  /** 消息定位到楼中楼时高亮的子回复 rpid（顶层评论高亮由 focusedRpid 负责） */
  @State focusedSubRpid: string = '';
  /** 播放页下方推荐列表 */
  @State recommendList: Array<VideoCard> = [];
  @State recommendLoading: boolean = false;
  /** 空降助手总开关（V2.2.1）：关闭时整条链路不拉片段、不跳段 */
  @StorageLink(AppPrefs.KEY_SB_ENABLED) @Watch('onSbPrefChanged') sbEnabled: boolean = false;
  /** 空降分类配置 tick（V2.2.1）：设置里改分类后广播，播放页重拉并重置跳过记录 */
  @StorageLink('muli_sbTick') @Watch('onSbPrefChanged') sbTick: number = 0;
  /** 当前视频的空降片段（按 startMs 升序，仅含启用分类） */
  @State sponsorSegments: Array<SponsorSegment> = [];
  /** 已自动跳过的片段 uuid：每个片段只跳一次，用户拖回不再强行拽走 */
  private sbSkipped: Set<string> = new Set<string>();
  /** 空降助手上一帧进度（判断是自然播放进入还是拖动进入片段，P1-5） */
  private sbLastPos: number = -1;
  /** 最近一次自动跳过的片段（always 模式下防止同一片段每帧重复触发） */
  private sbLastSkipUuid: string = '';
  private sbLastSkipAt: number = 0;
  /** 评论过滤设置 tick（P1-7）：设置页改动后立即刷新评论区 */
  @StorageLink('muli_commentFilterTick') @Watch('onCommentFilterChanged') commentFilterTick: number = 0;
  /** 播放器偏好 tick（P2-2）：设置页改动后重新读取 PlayerPrefs */
  @StorageLink('muli_playerPrefsTick') @Watch('onPlayerPrefsChanged') playerPrefsTick: number = 0;
  /** 当前请求的清晰度 / 自动降低清晰度累计次数 / 自动降档后的目标档（P2-2） */
  private activeQn: number = 0;
  private autoDownAttempts: number = 0;
  private autoDownQn: number = 0;
  private autoDownTimer: number = -1;
  /** 玩家偏好（设置面板通过 $prefs 双向绑定） */
  @State prefs: PlayerPrefs = new PlayerPrefs();
  /** 手势 HUD 文案 */
  @State hudText: string = '';
  @State hudVisible: boolean = false;
  /** 播完「停止推荐」时悬浮的推荐视频 */
  @State recommendCard: VideoCard = emptyVideoCard();
  @State showRecommendCard: boolean = false;
  /** 播放结束态（停止推荐）：视频区黑屏只留推荐内容 + 重播入口 */
  @State playEnded: boolean = false;
  /** 竖屏化视频在横屏区被用户拉高的额外高度（vp，0 = 按 16:9 原尺寸） */
  @State displayExtra: number = 0;
  /** 播放区顶部是否沉浸到系统状态栏（设置页可关；关了就用增量色块补那一条） */
  @StorageLink(AppPrefs.KEY_TOP_IMMERSIVE) @Watch('onTopStyleChanged') topImmersive: boolean = true;
  /** 关闭沉浸时增量条颜色：0 = 黑色，1 = 白色 */
  @StorageLink(AppPrefs.KEY_TOP_INSET_COLOR) @Watch('onTopStyleChanged') topInsetColor: number = 0;
  /**
   * 画中画四项（V2.1.3）：与「我的 - 设置 - 播放器」「播放区 - 设置 - 画中画」共用同一批
   * AppStorage key，两处开关从此永远同步；播放页按这里的值决定能不能进小窗、进小窗后停不停。
   */
  @StorageLink(AppPrefs.KEY_PIP_ENABLED) @Watch('onPipPrefsChanged') pipEnabled: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_AUTO_ENTER) @Watch('onPipPrefsChanged') pipAutoEnter: boolean = false;
  @StorageLink(AppPrefs.KEY_PIP_KEEP_PLAYING) @Watch('onPipPrefsChanged') pipKeepPlaying: boolean = true;
  @StorageLink(AppPrefs.KEY_PIP_DANMAKU) @Watch('onPipPrefsChanged') pipDanmaku: boolean = false;
  /**
   * 快捷操作（V2.1.6）：简介默认展开 / 简介可复制。
   *
   * 两项都在「我的 - 设置 - 外观 · 通用设置 - 快捷操作」里，用 @StorageLink 订阅，
   * 设置页一改、回到播放页立刻按新值渲染，不需要重启或重进。
   */
  @StorageLink(AppPrefs.KEY_BRIEF_AUTO_EXPAND) briefAutoExpand: boolean = false;
  @StorageLink(AppPrefs.KEY_BRIEF_COPY) briefCopy: boolean = true;
  /** 智感握持（V2.2.4 补充）：当前握持侧与总开关，决定评论悬浮钮/回复入口落在哪一侧 */
  @StorageLink(HoldingHandService.KEY_HOLD_SIDE) @Watch('onHoldSideChanged') holdSide: string = 'right';
  @StorageLink(AppPrefs.KEY_HOLDING_HAND) holdingHand: boolean = false;
  /** 视频自动播放（V2.2.3，我的 - 设置 - 播放设置）：关闭时进视频停在封面等用户手动点播放 */
  @StorageLink(AppPrefs.KEY_AUTO_PLAY) @Watch('onAutoPlayPrefChanged') autoPlay: boolean = false;
  /** 移动网络下允许播放（V2.2.3 二次补充）：默认关闭 */
  @StorageLink(AppPrefs.KEY_MOBILE_AUTO_PLAY) @Watch('onAutoPlayPrefChanged') mobileAutoPlay: boolean = false;
  /** 当前网络下是否允许自动播放：WiFi 走「视频自动播放」，移动网络还需「移动网络下允许播放」 */
  @State autoAllowed: boolean = false;
  /**
   * 手动起播等待态（V2.2.3）：已 prepared 但用户还没点过播放。此时播放器不会出首帧，
   * videoBuffering 会一直为 true —— 用它把「等用户点播放」和「真的在缓冲」区分开，
   * 否则开头会一直转圈、封面又因为 started 被藏掉，变成黑屏。
   */
  @State manualPending: boolean = false;
  /** 稿件标签（V2.1.6）：单独接口拉取，失败留空、不显示标签行 */
  @State tagList: Array<string> = [];
  /** 本地点赞态：relation 接口返回，未登录恒 false */
  @State liked: boolean = false;
  /** 点赞文案（直接存展示值，避免「方法里算出来的字符串」不触发界面刷新） */
  @State likeTextUi: string = '';
  /** 点赞数原值（本地点赞 / 取消后 ±1，再交给 shortCount 格式化） */
  private likeCount: number = 0;
  /** 点赞请求进行中，避免连点重复提交 */
  private likeBusy: boolean = false;
  /** 本条视频是否已收藏（relation 的 favorite 字段） */
  @State favored: boolean = false;
  /** 本条视频是否已投币（V2.2.1：relation 的 coin 字段，投过就不再亮币按钮的「可投」态） */
  @State coined: boolean = false;
  /** 投币面板：已投枚数（0/1/2，决定 1 币按钮是否可点） */
  @State coinGiven: number = 0;
  /** 投币面板勾选「同时点赞」 */
  @State coinWithLike: boolean = false;
  /** 投币请求进行中 */
  private coinBusy: boolean = false;
  /**
   * 长按点赞开始绕圈（V2.2.3 补充）：圈走满 TRIPLE_HOLD_MS 才真正触发三连，
   * 中途松手（onTouch Up / Cancel）取消；触发后那一次 onClick 要吞掉，避免又切换点赞。
   */
  private startTripleHold(): void {
    if (this.tripleBusy || this.likeBusy || this.tripleHoldTimer !== -1) {
      return;
    }
    this.tripleHoldActive = true;
    this.tripleHoldPct = 0;
    this.tripleHoldFired = false;
    const startAt: number = Date.now();
    this.tripleHoldTimer = setInterval(() => {
      const pct: number = Math.min(100, Math.round((Date.now() - startAt) * 100 / TRIPLE_HOLD_MS));
      this.tripleHoldPct = pct;
      if (pct >= 100) {
        this.tripleHoldActive = false;
        this.tripleHoldPct = 0;
        this.tripleHoldFired = true;
        this.suppressLikeClick = true;
        if (this.tripleHoldTimer !== -1) {
          clearInterval(this.tripleHoldTimer);
          this.tripleHoldTimer = -1;
        }
        this.tripleAction();
      }
    }, TRIPLE_TICK_MS);
  }

  /** 松手 / 取消长按：未走满就清掉绕圈；已触发则保留 suppressLikeClick 等 onClick 吞掉 */
  private cancelTripleHold(): void {
    if (this.tripleHoldTimer !== -1) {
      clearInterval(this.tripleHoldTimer);
      this.tripleHoldTimer = -1;
    }
    if (!this.tripleHoldFired) {
      this.tripleHoldActive = false;
      this.tripleHoldPct = 0;
    }
  }

  /** 一键三连进行中（长按点赞触发，三项一起提交） */
  private tripleBusy: boolean = false;
  /** 一键三连长按绕圈进行中（V2.2.3 补充）：圈满才真正触发三连 */
  @State tripleHoldActive: boolean = false;
  @State tripleHoldPct: number = 0;
  private tripleHoldTimer: number = -1;
  private tripleHoldFired: boolean = false;
  /** 全屏锁定（V2.2.3 补充）：锁定后视频区手势与手动控制全部失效，只留锁定图标可点 */
  @State playerLocked: boolean = false;
  /** 长按三连触发后吞掉随后那一次点赞 click（V2.2.3 补充） */
  private suppressLikeClick: boolean = false;
  /**
   * 底部弹层统一走系统半模态（bindSheet）。
   *
   * 一个组件节点上只能挂一个 bindSheet，所以用「开关 + 面板类型」两个状态分发，
   * 和「我的」页换背景 / 等级经验的做法一致。系统弹层自带：拖拽下移关闭、
   * 蒙层点击关闭、返回键关闭、圆角与阴影、避让手势条——这些以前都要手写。
   */
  @State sheetVisible: boolean = false;
  @State sheetKind: string = '';
  /** 收藏夹选择面板：列表 / 加载中 / 本机勾选的夹 id（点「确定」才提交） */
  @State favFolders: Array<FavFolder> = [];
  @State favChecked: Array<number> = [];
  @State favLoading: boolean = false;
  private favBusy: boolean = false;
  /** 本机观看记录的节流时间戳（毫秒） */
  private historySavedAt: number = 0;
  /** 弹幕输入浮层 */
  @State danmakuComposerVisible: boolean = false;
  @State danmakuDraft: string = '';
  @State danmakuSending: boolean = false;
  /** CC 字幕（P0-3）：当前应显示的一句，空串表示不显示 */
  @State subtitleText: string = '';
  private subtitleItems: Array<SubtitleItem> = [];
  /** 字幕请求归属：换视频后旧响应直接丢弃 */
  private subtitleRequestKey: string = '';

  /** 拖动进度条期间暂停跟随播放进度 */
  private dragging: boolean = false;
  private player: VideoPlayer = new VideoPlayer();
  private xController: XComponentController = new XComponentController();
  /**
   * 画中画（PiP）：系统复用这颗 XComponent 的 surface 继续渲染画面，
   * 所以进画中画时应用会切到后台——后台暂停逻辑要放行，否则小窗里会立刻停住。
   */
  private pipController: PiPWindow.PiPController | undefined = undefined;
  /** 当前控制器绑定的画布 surfaceId：只有它没变时才能复用控制器，否则画面会冻在旧表面上 */
  private pipSurfaceId: string = '';
  private pipStarting: boolean = false;
  private pipActive: boolean = false;
  /** 小窗归属身份（PiPRegistry 用）：多份播放页实例同时存在时，只允许最新的一份持有小窗 */
  private pipPageId: string = '';
  /** 尺寸未知时推迟武装的重试计数（V2.1.6） */
  private pipArmTries: number = 0;
  /** 起小窗的看门狗定时器：startPiP 不返回时要能自己收场（V2.1.5） */
  private pipStartTimer: number = -1;
  /** 进小窗前是否正在播：退出小窗后照原样恢复，别自己开播也别把本该播的停掉 */
  private pipPlayingBefore: boolean = false;
  /**
   * 长时任务：进小窗时应用已经退到后台，系统会挂起进程，AVPlayer 跟着停住（小窗成静止画面）。
   * 申请音频播放长时任务后进程继续跑，画面与声音才连续。
   */
  private backgroundRunning: boolean = false;
  /**
   * 小窗被关掉（还原 / 拖进垃圾桶）后先别急着自动再进：
   * 否则「返回 → 进小窗 → 关小窗 → 返回」会一直循环，退不出播放页。
   */
  private pipSuppressed: boolean = false;
  /**
   * 「退到桌面 / 切到别的应用」由系统自动起小窗（V2.1.3 规格）。
   * setAutoStartEnabled(true) 之后，主窗口一进后台系统就拉起小窗，不需要用户先点小窗按钮。
   */
  private pipAutoArmed: boolean = false;
  /**
   * 本页是否「自己压栈打开了下一层」（推荐视频 / 随机连播 / UP 主页）。
   *
   * NavDestination 的 onHidden 在两种情况下都会来：被自己压的页面盖住、以及应用退到桌面 / 切到别的应用。
   * 只有前者该暂停播放并撤掉「自动进小窗」；后者必须保持播放、保留系统侧登记，
   * 否则「退到桌面自动进画中画」永远起不来（V2.1.3 回归修复）。
   */
  private pushedChild: boolean = false;
  /** 压栈时希望视频转小窗继续播（V2.1.7：从播放页进 UP 主页，视频浮在主页上方） */
  private pushWantsPiP: boolean = false;
  /** 本页正在被用户退掉（返回 / 手势返回）：onHidden 会先到，得立刻停，不能当成退到后台 */
  private leavingPage: boolean = false;
  /** 应用是否已退到后台（EntryAbility.onBackground 广播），用来复核 onHidden 的性质 */
  private appInBackground: boolean = false;
  /** 本页最后一次被隐藏的时刻（V2.1.7）：区分「刚退到桌面」和「早就被盖住的旧页面」 */
  private hiddenAtMs: number = 0;
  /** 退后台看门狗已经延期的次数（V2.1.7）：小窗起得慢时多给一个周期，不要提前暂停 */
  private hiddenWatchdogStrikes: number = 0;
  /** 兜底定时器：退后台后小窗迟迟没起来，别让声音留在后台空响 */
  private hiddenWatchdog: number = -1;
  /** 系统上报的真实画面宽高（px）：画中画窗口与播控中心都按这个比例算，别再拿 @State 里的派生比例反推 */
  private videoPixelWidth: number = 0;
  private videoPixelHeight: number = 0;
  /** 播控中心 / 通知栏的媒体会话：音频长时任务要靠活跃的 AVSession 才校验通过 */
  private playbackSession: PlaybackSession = new PlaybackSession();
  /** 播控状态同步的节流时间戳（毫秒）：进度每秒回调一次，不必每秒都发一次 IPC */
  private sessionSyncedAt: number = 0;
  /** 底部弹层的系统级材质（与「我的」页换背景弹窗一致；能力不支持时为 undefined，退回普通半模态） */
  private sheetMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;
  @State sheetMaterialOn: boolean = false;
  private scroller: Scroller = new Scroller();
  private commentScroller: Scroller = new Scroller();
  private settingsScroller: Scroller = new Scroller();
  private tabsController: TabsController = new TabsController();
  /** 评论游标（接口的 cursor.next，原样回传） */
  private commentCursor: string = '';
  /** 楼中楼：正在展开的 root 与页码 */
  private subRoot: string = '';
  private subPage: number = 1;
  /** 评论输入的目标：root 为空 = 顶层评论，否则回复楼中楼 */
  private composerRoot: string = '';
  private composerParent: string = '';
  private mainWin: window.Window | undefined = undefined;
  private keyboardWatcher: ((height: number) => void) | undefined = undefined;
  /** 页面根容器当前高度 / 键盘弹出前的基准高度（vp）：两者之差 = 系统已让出的高度 */
  private pageH: number = 0;
  private basePageH: number = 0;
  /** 当前是否已开启屏幕常亮（避免重复下发） */
  private keepOn: boolean = false;
  /** 切后台前是否在播 + 中断时的进度：回前台按「中断继续播放」决定要不要自动接上 */
  private interrupted: boolean = false;
  private interruptMs: number = 0;
  private appBgHandler: (() => void) | undefined = undefined;
  private appFgHandler: (() => void) | undefined = undefined;
  /** 播放失败是否已经自动重取过一次地址（避免无限重试） */
  private playRetried: boolean = false;
  private surfaceWatch: number = 0;
  private controlTimer: number = -1;
  private hudTimer: number = -1;
  /** 续播目标位置（prepared 后 seek 才有效） */
  private resumeMs: number = 0;
  /** 画布宽度 vp，用于判定左 / 右滑动区域 */
  private surfaceWidth: number = 360;
  /** 画布高度 vp，竖屏连播下用于判定上半（亮度/音量）与下半（切换视频） */
  private surfaceHeight: number = 211;
  /** 竖屏连播：下滑可回到的历史（进连播时开始记） */
  private portraitHistory: Array<PortraitEntry> = [];
  /** 竖屏连播：前进历史（V2.2.2 补充）——下滑回退时把被退掉的当前视频压进来，上滑时先取它 */
  private portraitForward: Array<PortraitEntry> = [];
  /** 当前这条视频进入的时刻（ms）：前进历史只在 PORTRAIT_FORWARD_TTL_MS 内有效 */
  private portraitEnterAt: number = 0;
  /** 竖屏连播：预取好的下一条（null = 还没有） */
  private portraitPrefetch: PortraitPrefetch | null = null;
  private portraitPrefetching: boolean = false;
  /** 预取目标 bvid：避免同一条被重复预取 */
  private portraitPrefetchBvid: string = '';
  /** 打开弹幕输入框前是否在播：发送 / 关闭后自动续播 */
  private danmakuResume: boolean = false;
  /** 因为「压栈打开下一个视频」而临时暂停：返回本页时自动接上 */
  private pausedForPush: boolean = false;
  /**
   * V2.1.9：用户主动暂停意图。双击 / 播控暂停等都置位；
   * 回前台、进小窗、设置变更等所有「自动续播」路径必须先查它，
   * 否则「用户暂停 → 锁屏 → 系统把画面交给小窗」会被误判成「本来就该在播」而自动起播。
   */
  private userPaused: boolean = false;
  /** P0-4：本页是「小窗还原」压回来的，且已认领托管播放器（跳过取流，沿用播放器当前进度） */
  private handbackClaimed: boolean = false;
  /** 小窗还原期间铺底的最近一帧静帧（P0-4，画布重挂期间避免黑屏） */
  private restoringStill: string = '';

  /**
   * V2.1.9：屏幕已锁（SCREEN_OFF）。锁屏一律暂停，且这次锁屏期间所有自动续播 /
   * 自动进小窗路径都必须让路；解锁（SCREEN_ON）由 onAppForeground 清掉，但绝不自动起播。
   */
  private screenOff: boolean = false;
  /** 锁屏事件订阅回调，退出时注销 */
  private screenOffHandler: (() => void) | undefined = undefined;
  /** 解锁事件订阅回调，退出时注销 */
  private screenOnHandler: (() => void) | undefined = undefined;

  /** 同步「用户主动暂停」意图到页面与播放器两层（播放器重建后也要记住） */
  private setUserPaused(paused: boolean): void {
    this.userPaused = paused;
    this.player.setUserPausedByIntent(paused);
  }

  /** 解析当前请求的清晰度（P2-2）：按网络类型取默认档，叠加流畅优先 / 免登录 / 自动降档 */
  private resolvePlayQn(): number {
    let qn: number = this.prefs.quality;
    if (qn <= 0) {
      qn = this.isMobileNetwork() ? this.prefs.cellQuality : this.prefs.wifiQuality;
      if (qn <= 0) {
        qn = 80;
      }
    }
    if (this.prefs.smoothMode && qn > 64) {
      qn = 64;
    }
    if (this.autoDownQn > 0 && this.autoDownQn < qn) {
      qn = this.autoDownQn;
    }
    if (!BiliCookie.isLogin() && qn > 64 && !this.prefs.noLogin1080) {
      qn = 64;
    }
    return qn;
  }

  /** 起播时是否携带 try_look（未登录 1080P 试看，P2-2） */
  private tryLookEnabled(): boolean {
    return !BiliCookie.isLogin() && this.prefs.noLogin1080;
  }

  /** 缓冲持续 5 秒仍未恢复：按「卡顿自动降低清晰度」降一档重载（最多两次） */
  private scheduleAutoDown(): void {
    if (!this.prefs.autoDownQuality || this.autoDownAttempts >= 2 || this.loading) {
      return;
    }
    if (this.autoDownTimer !== -1) {
      return;
    }
    this.autoDownTimer = setTimeout(() => {
      this.autoDownTimer = -1;
      if (!this.videoBuffering || !this.prefs.autoDownQuality) {
        return;
      }
      this.autoLowerQuality();
    }, 5000);
  }

  private clearAutoDownTimer(): void {
    if (this.autoDownTimer !== -1) {
      clearTimeout(this.autoDownTimer);
      this.autoDownTimer = -1;
    }
  }

  private autoLowerQuality(): void {
    const cur: number = this.activeQn > 0 ? this.activeQn : 80;
    const steps: Array<number> = [80, 64, 32, 16];
    let next: number = 0;
    for (let i = 0; i < steps.length; i++) {
      if (steps[i] < cur) {
        next = steps[i];
        break;
      }
    }
    if (next <= 0 || next >= cur) {
      return;
    }
    this.autoDownAttempts += 1;
    this.autoDownQn = next;
    const pos: number = this.positionRawMs;
    if (pos > 1000) {
      this.player.setRestorePosition(pos);
    }
    this.toast(`播放卡顿，已自动降低至 ${PlayerPrefs.qualityName(next)}`);
    this.loadPlayUrl();
  }

  /** 当前是否处于移动网络（蜂窝）；无法判断网络类型时按 WiFi 处理，不阻塞自动播放 */
  private isMobileNetwork(): boolean {
    try {
      if (!connection.hasDefaultNetSync()) {
        return false;
      }
      const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(connection.getDefaultNetSync());
      const bearers: Array<connection.NetBearType> = caps.bearerTypes ?? [];
      if (bearers.indexOf(connection.NetBearType.BEARER_CELLULAR) >= 0 &&
        bearers.indexOf(connection.NetBearType.BEARER_WIFI) < 0) {
        return true;
      }
    } catch (err) {
      // 网络能力查询失败时按 WiFi 处理
    }
    return false;
  }

  /** 自动播放 / 移动网络允许播放开关变化：按当前网络重新计算是否允许自动播放 */
  private onAutoPlayPrefChanged(): void {
    const mobile: boolean = this.isMobileNetwork();
    this.autoAllowed = this.autoPlay && (!mobile || this.mobileAutoPlay);
  }

  /**
   * 系统锁屏（V2.1.9）：当前正在播的这一页立刻暂停，并记下锁屏态。
   * 不区分用户是否主动暂停过——锁屏一律停；解锁后由用户手动点播放才恢复。
   */
  private onScreenOff(): void {
    this.screenOff = true;
    if (!this.isCurrentPage()) {
      return;
    }
    this.setUserPaused(true);
    this.interrupted = false;
    this.clearHiddenWatchdog();
    this.disarmPiPAutoStart();
    this.stopBackgroundTask();
    if (this.player.isPlaying) {
      this.player.pause();
    }
    this.syncPlaybackSession(true);
  }
  /** 竖屏化视频拖动时的起始额外高度 */
  private displayDragBase: number = 0;
  /** 工具行那颗箭头这次按下是否已经变成「拖动」（true 时松手走拉伸收尾，不再当点击） */
  private arrowDragging: boolean = false;

  // 弹幕
  /** 弹幕画布上下文（全局只有一块，画在画面盒里，跟着画面一起平移） */
  private danmakuCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true), LengthMetricsUnit.PX);
  private danmakuReady: boolean = false;
  private danmakuWidth: number = 0;
  private danmakuHeight: number = 0;
  /** 诊断用：上一套弹幕几何的签名，避免每帧刷日志 */
  private danmakuLogSig: string = '';
  /** 当前视频的全部弹幕（按时间升序） */
  private danmakuList: Array<DanmakuItem> = [];
  /** 屏幕上正在动的弹幕 */
  private danmakuActive: Array<ActiveDanmaku> = [];
  /** 下一条待上屏的弹幕下标（时间升序游标） */
  private danmakuEmit: number = 0;
  /** 当前弹幕对应的 cid，切换视频后用于丢弃过期响应 */
  private danmakuCid: number = 0;
  /** 加载请求序号：连播快速切换时只认最后一次 */
  private danmakuToken: number = 0;
  private danmakuTimer: number = -1;
  /** 轨道占用（每条轨道下一次可塞弹幕的时间轴时刻） */
  private danmakuLanes: Array<DanmakuLane> = [];
  /** 播放时钟锚点：position = pos + (now - at)，暂停时只取 pos */
  private danmakuClockPos: number = 0;
  private danmakuClockAt: number = 0;
  private danmakuClockPlaying: boolean = false;
  /** 上一帧的时间轴位置：用来识别「大跨度跳转」（拖进度 / 切集）并重置游标 */
  private danmakuLastPos: number = -1;
  /** 上一帧弹幕是否开着：从关到开时把游标对齐到当前位置，避免一次性补出几百条 */
  private danmakuWasOn: boolean = true;
  /** 1vp 等于多少物理像素：Canvas 的 font 用 px，坐标用 vp，字号必须换算 */
  private danmakuRatio: number = 0;
  /** 上一帧的画面签名：相同的帧直接跳过重绘（暂停时不再空转，V2.1.8） */
  private danmakuFrameKey: string = '';

  // 手势状态
  private gestureMode: string = '';
  private seekBaseMs: number = 0;
  private seekPreviewMs: number = 0;
  private seekSteps: number = 0;
  private startBrightness: number = -1;
  private originalBrightness: number = -1;
  private startVolume: number = 8;
  private holdSpeedActive: boolean = false;
  /** DASH 音轨失败后的单文件回落只做一次，避免反复重建播放器 */
  private audioFallbackTried: boolean = false;
  /** 「有进度没画面」时的单文件回落也只做一次（V2.1.6） */
  private videoFallbackTried: boolean = false;
  /** 小窗里「有进度没画面」的原地自救次数（V2.1.7）：两次还不行才回落换源 */
  private stallRecoveries: number = 0;
  /**
   * 消息定位到的那条评论（V2.1.6）。
   *
   * 定位流程是「查 root 评论 → 插到评论列表首位 → 滚过去」，但评论列表是另一条并发请求：
   * 它一回来（reset）就整体替换 comments，刚插进去的那条会被冲掉 ——
   * 表现出来就是「进了视频、也提示定位成功，列表里却根本没有那条」。
   * 所以这里记住它，之后每次给 comments 赋值都重新贴回首位。
   */
  private pinnedComment: VideoComment | null = null;
  /** 单路播放守卫里的身份（V2.1.4 补充）：别的播放页起播时要能把本页按住 */
  private playbackOwner: string = '';
  /** 本页是否在栈顶可见：被盖住的页面不该反过来去抢正在看的这一路 */
  private pageVisible: boolean = true;
  /** 页面是否还活着（aboutToDisappear 后置 false）；防止旧页面的延迟状态栏回调盖掉新页面 */
  private statusBarAlive: boolean = true;
  /** 僵死页面自检：定时器句柄 / 连续未命中次数 / 是否已处理过 */
  private zombieTimer: number = -1;
  private zombieMiss: number = 0;
  private pageZombieDone: boolean = false;

  /**
   * 抢占播放权：同一时刻只允许一路出声。
   *
   * 被抢占时（别的播放页开始播了）无条件停住本页，不管 @State 里的 playing 是否同步 ——
   * 之前 onHidden 里用 `if (this.playing)` 决定要不要 pause，状态一旦漂了就会两路同时出声。
   */
  private claimPlayback(): void {
    if (!this.pageVisible) {
      return;
    }
    PlaybackGuard.claim(this.playbackOwner);
  }

  /**
   * 本页是否是「用户当前正在看的这一份」（V2.1.7）。
   *
   * 播放页可能有多份实例同时活着（竖屏连播、推荐跳转、返回后没销毁干净），
   * 它们都订阅了应用前后台事件、也都有各自的 PiPController / 长时任务。
   * 退到桌面时如果每一份都去起小窗、申请任务、恢复播放，就会互相顶掉：
   * 小窗冻住、旧视频的声音被放出来、长时任务互抢后失败。
   *
   * 判定：持有播放权（activeId）的才算；刚被隐藏 2 秒内的也算（退桌面的 onHidden
   * 与 onBackground 没有固定顺序，给一点宽限，避免把当前页误判成旧页面）。
   * 被自己压住（pushedChild）或正在退页（leavingPage）的页面一律不算。
   */
  private isCurrentPage(): boolean {
    if (this.pipActive || this.pipStarting) {
      return true;
    }
    if (this.pushedChild || this.leavingPage) {
      return false;
    }
    if (PlaybackGuard.isOwner(this.playbackOwner)) {
      return true;
    }
    if (PlaybackGuard.ownerId().length > 0) {
      // 播放权已经归别的页面了，本页只是残留实例
      return false;
    }
    if (this.pageVisible) {
      return true;
    }
    return this.hiddenAtMs > 0 && Date.now() - this.hiddenAtMs < 2000;
  }

  private pauseByGuard(): void {
    if (this.player.isPlaying) {
      console.info('MuLi playback stolen by another page: pause this one');
      this.pausedForPush = true;
      this.player.pause();
    }
    // 小窗里还在放也算「另一路」：把窗口一并收掉，别留一个没有主的画面。
    // 但只收自己名下的窗口：别的页面刚起的小窗不能被旧页面的抢占回调掐掉（V2.1.7）。
    if (this.pipActive && PiPRegistry.isOwner(this.pipPageId)) {
      this.pipSuppressed = true;
      this.stopPiP();
    }
  }

  /**
   * 「僵死页面」自检（V2.1.4 补充）。
   *
   * 偶发：从画中画还原回应用后再返回上一页，视图树里已经没有播放页的节点了（dumpLayout 也看不到），
   * 但这一份页面实例还活着、播放器还在后台继续出声 —— 用户在别的页面按暂停当然停不掉它，
   * 再播另一条就成了「两段视频同时在播」。
   *
   * 这里每隔几秒确认一次根节点是否还在树上：应用在前台、节点已经不在了，就说明这一页已经走了，
   * 只是销毁回调没来，自己把声音与小窗收掉。连续两次都确认不到才动手，避免转场的那一两帧误判。
   */
  private checkZombiePage(): void {
    if (this.pageZombieDone) {
      return;
    }
    /**
     * 小窗在的时候一律不判僵尸（V2.1.6）。
     *
     * 画面被系统搬进小窗渲染，或者本页被别的页面盖住，根节点都可能取不到 ——
     * 这不代表页面死了。以前只在「已进后台」时跳过检查，于是应用内手动起小窗、
     * 再去找别的页面，几秒后就会被自己误判成僵尸、把小窗掐掉，用户看到的就是
     * 「应用内开小窗存活不了几秒」。页面真被销毁时 aboutToDisappear 会收尾。
     */
    if (this.pipActive || this.pipStarting) {
      this.zombieMiss = 0;
      return;
    }
    let node: FrameNode | null = null;
    try {
      node = this.getUIContext().getFrameNodeById(PAGE_ROOT_ID);
    } catch (err) {
      return;
    }
    if (node !== null) {
      this.zombieMiss = 0;
      return;
    }
    this.zombieMiss++;
    if (this.zombieMiss < 2) {
      return;
    }
    this.pageZombieDone = true;
    this.stopZombieWatch();
    console.info(`MuLiVideo zombie page detected: stop playback page=${this.pipPageId} pip=${this.pipActive} starting=${this.pipStarting} bg=${this.appInBackground} visible=${this.pageVisible}`);
    this.pipSuppressed = true;
    if (this.pipActive || this.pipController !== undefined) {
      this.stopPiP();
    }
    this.player.pause();
    this.stopBackgroundTask();
  }

  private startZombieWatch(): void {
    this.stopZombieWatch();
    this.zombieTimer = setInterval(() => {
      this.checkZombiePage();
      // 诊断用（2.1.9）：小窗 / 退后台期间把「所有还活着的播放器」打出来，
      // 「回桌面后放出很早以前视频的声音」时，日志里能直接看到是哪个实例没释放
      if (this.pipActive || this.pipStarting || this.appInBackground) {
        console.info(`MuLiDiag pip=${this.pipActive}/${this.pipStarting} bg=${this.appInBackground} visible=${this.pageVisible} playing=${this.playing} :: ${VideoPlayer.dumpAll()}`);
      }
    }, ZOMBIE_CHECK_MS);
  }

  private stopZombieWatch(): void {
    if (this.zombieTimer !== -1) {
      clearInterval(this.zombieTimer);
      this.zombieTimer = -1;
    }
  }

  aboutToAppear(): void {
    // V2.1.9 @搜索：富文本编辑器内容变化时同步纯文本并检测 @ 触发
    this.composerController.onContentChanged({
      onDidChange: () => {
        this.syncComposerText();
        this.detectMentionTrigger();
      }
    });
    this.playbackOwner = PlaybackGuard.acquire(() => {
      this.pauseByGuard();
    });
    this.pipPageId = `pip-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    this.claimPlayback();
    this.startZombieWatch();
    // P0-4：小窗点「还原」时导航宿主压回本页；按 bvid 认领托管中的播放器，
    // 让画面接着播而不是新建播放器从头来（认领失败就按正常流程新建）。
    const claimed: VideoPlayer | undefined = PiPHost.claimHandback(this.videoParam, this.pipPageId);
    if (claimed !== undefined) {
      console.info(`MuLiVideo handback claimed player page=${this.pipPageId} bvid=${this.videoParam.bvid}`);
      // 字段初始化时已经建了一个空播放器（并登进了 VideoPlayer.registry）：
      // 认领托管播放器后它就不用了，先摘掉登记，避免每次还原都攒一个空实例
      const unusedPlayer: VideoPlayer = this.player;
      this.player = claimed;
      unusedPlayer.release();
      this.handbackClaimed = true;
      // P0-4：画布重挂期间先铺最近一帧静帧，避免还原瞬间黑屏（没有静帧时退回封面）
      this.restoringStill = PiPStill.latestPath();
      // 长时任务已随托管转到本页名下（PiPHost.claimHandback 里 transfer），这里把标志对齐，
      // 否则本页 stopBackgroundTask() 会以为没申请过而漏释放
      this.backgroundRunning = BackgroundPlaybackTask.hasOwner(this.pipPageId);
      // 用户主动暂停的意图跟着播放器走：认领回来仍保持暂停，不因画布重建自动播起来
      this.userPaused = claimed.pausedByIntent;
    }
    this.player.onStateChange = (state: string) => {
      this.playing = state === 'playing';
      if (state === 'paused' || state === 'stopped' || state === 'completed') {
        this.videoBuffering = false;
      }
      if (state === 'playing') {
        // 真开始出声了就主张一次：把还留在后台 / 被盖住的那一路停掉
        this.claimPlayback();
        // V2.2.3：手动起播的等待态到此结束（双击、底部按钮、播控中心、重播都算）
        this.manualPending = false;
        // 画面已经正常在播：小窗自救的计数清零，下次卡住还能再试两次
        this.stallRecoveries = 0;
      }
      // 播放中常亮，暂停 / 播完 / 出错立刻还系统默认，避免用户放着不动就永远不息屏
      this.setKeepScreenOn(state === 'playing');
      // 弹幕时钟：开播重新锚定，暂停时把已走过的那段折成静态位置（弹幕停在原地）
      if (state === 'playing') {
        const current: number = this.player.positionMs;
        this.danmakuClockPos = current > 0 ? current : this.danmakuNow();
        this.danmakuClockAt = Date.now();
        this.danmakuClockPlaying = true;
      } else if (state === 'paused' || state === 'stopped' || state === 'completed') {
        this.danmakuClockPos = this.danmakuNow();
        this.danmakuClockAt = Date.now();
        this.danmakuClockPlaying = false;
      }
      if (state === 'prepared') {
        this.started = true;
        if (this.resumeMs > 0) {
          // V2.2.6（需求 3.1）：以播放器真实时长再兜底一次，已看到结尾的直接从头播
          const knownDuration: number = this.durationMs > 0 ? this.durationMs : this.player.durationMs;
          if (knownDuration <= 0 || this.resumeMs < knownDuration - 2000) {
            this.player.seek(this.resumeMs);
          }
          this.resumeMs = 0;
        }
        // 起播后才接播控中心：这时画面尺寸与时长都已上报，元数据一次就是对的
        this.syncPlaybackSession(true);
        this.armPiPAutoStart();
        this.refreshAuthorFollow();
        // V2.2.3：手动起播模式下把底部控制条亮出来，用户一眼能看到左侧的播放按钮
        if (this.manualPending) {
          this.showControls();
        }
      } else {
        this.syncPlaybackSession(true);
      }
      // 小窗按钮的图标跟着真实播放状态走：只在「切小窗 / 点按钮」时同步不够，
      // 播完自动连播、切集、播控中心操作都会改状态，漏一次图标就反了（V2.1.5）
      this.syncPiPControlStatus();
    };
    this.player.onBufferingChange = (buffering: boolean) => {
      this.videoBuffering = buffering;
      if (buffering) {
        this.scheduleAutoDown();
      } else {
        this.clearAutoDownTimer();
      }
    };
    this.player.onProgress = (positionMs: number, durationMs: number) => {
      if (this.dragging) {
        return;
      }
      // V2.2.3：进度真的在前进（位置变了）且已处于播放态，说明画面已经在走，
      // 缓冲提示必须收掉 —— 不依赖播放器再补一次 BUFFERING_END（某些机型会丢）
      if (this.videoBuffering && this.playing && Math.abs(positionMs - this.positionRawMs) >= 1) {
        this.videoBuffering = false;
      }
      /**
       * V2.1.8 长时播放掉帧：positionMs 是 @State，原先每来一次 timeUpdate 就赋值，
       * 而 timeUpdate 一秒能来好几次 —— 等于整页（含弹幕、评论、手势层）每秒被重建多次，
       * 播得越久越钝，弹幕也跟着一顿一顿。
       * 时间显示本来就只精确到秒，只有「秒数变了」才需要重绘。
       */
      const shownSec: number = Math.floor(positionMs / 1000);
      this.positionRawMs = positionMs;
      if (shownSec !== this.lastShownSec) {
        this.lastShownSec = shownSec;
        this.positionMs = positionMs;
      }
      if (durationMs > 0) {
        this.durationMs = durationMs;
      }
      // 以播放器上报的进度为准重新锚定，弹幕不会随时间漂走
      this.danmakuClockPos = positionMs;
      this.danmakuClockAt = Date.now();
      // 本机观看记录：每 5 秒落一次，避免每秒写盘；退出时再补最后一次
      const now: number = Date.now();
      if (now - this.historySavedAt > 5000) {
        this.historySavedAt = now;
        this.recordHistory(Math.floor(positionMs / 1000));
      }
      // 空降助手（V2.2.1）：进度 tick 里查片段命中，自动 seek 跳过
      this.sbAutoSkip(positionMs);
      // CC 字幕（P0-3）：跟随真实播放进度，只在文本变化时改状态
      this.syncSubtitle(positionMs);
      // 播控中心的进度条靠这条推送跟手（内部按 1 秒节流）
      this.syncPlaybackSession(false);
    };
    this.player.onAudioFailed = () => {
      // 高清音轨挂了：回落单文件 mp4（有声音、720P），不要出现「1080P 但没声」
      if (this.audioFallbackTried) {
        return;
      }
      this.audioFallbackTried = true;
      this.toast('高清音轨不可用，已切回兼容播放');
      this.fallbackToSingleFile();
    };
    /**
     * 有进度、没画面（V2.1.6）：DASH 视频轨的时刻在走，首帧却一帧都没送到屏幕上。
     * 这时画面是黑的、声音还在响 —— 用户说的「音频已经开启，但是视频未播放」就是这一路。
     * 处理方式与音轨失败一致：退回单文件 mp4，并尽量守在原来的进度上。
     */
    this.player.onVideoStalled = () => {
      if (this.videoFallbackTried) {
        return;
      }
      /**
       * 小窗里先自救，不要直接换源（V2.1.7）。
       *
       * 小窗态下 fallbackToSingleFile 会重新走 prepare：窗口画面黑一下、声音断一截，
       * 而且换源期间窗口可能被系统判定异常直接回收 —— 用户看到的就是「小窗卡死」。
       * 先回到当前进度原地 play 一次，多数「有进度没新帧」都能拉回来；最多试两次。
       */
      if (this.pipActive || this.pipStarting) {
        if (this.stallRecoveries < 2) {
          this.stallRecoveries++;
          console.warn(`MuLiVideo video stalled in PiP, recover #${this.stallRecoveries} at ${this.positionMs}ms`);
          this.player.recoverStall();
          return;
        }
      }
      this.videoFallbackTried = true;
      console.warn(`MuLiVideo video stalled, fallback to single file at ${this.positionMs}ms`);
      this.toast('画面异常，已切回兼容播放');
      this.fallbackToSingleFile();
    };
    this.player.onError = (message: string) => {
      this.playError = message;
      // CDN 直链带时效签名，偶尔首次拉到的地址已过期：自动重取一次，不必用户手点重试
      if (!this.playRetried && this.videoParam.cid > 0) {
        this.playRetried = true;
        setTimeout(() => {
          this.playError = '';
          this.loadPlayUrl();
        }, 400);
      }
    };
    this.player.onCompleted = () => {
      this.onPlayCompleted();
    };
    this.player.onVideoSize = (width: number, height: number) => {
      // 真实像素宽高：画中画窗口比例、播控中心的画面比例都按它算
      if (width > 0 && height > 0) {
        this.videoPixelWidth = width;
        this.videoPixelHeight = height;
      }
      // 只在竖屏连播用得上：按真实比例给画面容器定高，画面才能贴着顶部排，不再居中留黑
      const aspect: number = height > 0 ? height / width : 0;
      if (aspect > 0 && Math.abs(aspect - this.videoAspect) > 0.001) {
        this.videoAspect = aspect;
      }
      this.syncPiPSize();
    };
    this.bindKeyboard();
    this.bindAppLifecycle();
    // 播控中心 / 通知栏的播放、暂停、拖动、快进快退都回落到本页
    this.bindPlaybackSession();
    this.initSheetMaterial();
    this.startDanmakuLoop();
    this.bootstrap();
  }

  /**
   * 应用前后台：后台记下进度并暂停，回前台按「中断继续播放」自动接上。
   * 用 eventHub（EntryAbility 的 onForeground / onBackground 发事件）而不是 window 事件，
   * 各机型表现一致，也不会和全屏 / 键盘的窗口监听抢。
   */
  private bindAppLifecycle(): void {
    try {
      const hub = this.context().eventHub;
      this.appBgHandler = () => {
        this.onAppBackground();
      };
      this.appFgHandler = () => {
        this.onAppForeground();
      };
      this.screenOffHandler = () => {
        this.onScreenOff();
      };
      this.screenOnHandler = () => {
        // 解锁只清锁屏态，不自动续播：userPaused 保持 true，等用户手动点播放
        this.screenOff = false;
      };
      hub.on('muli_app_background', this.appBgHandler);
      hub.on('muli_app_foreground', this.appFgHandler);
      hub.on('muli_screen_off', this.screenOffHandler);
      hub.on('muli_screen_on', this.screenOnHandler);
    } catch (err) {
      console.warn(`MuLiVideo app lifecycle bind failed: ${String(err)}`);
    }
  }

  private unbindAppLifecycle(): void {
    try {
      const hub = this.context().eventHub;
      if (this.appBgHandler !== undefined) {
        hub.off('muli_app_background', this.appBgHandler);
      }
      if (this.appFgHandler !== undefined) {
        hub.off('muli_app_foreground', this.appFgHandler);
      }
      if (this.screenOffHandler !== undefined) {
        hub.off('muli_screen_off', this.screenOffHandler);
      }
      if (this.screenOnHandler !== undefined) {
        hub.off('muli_screen_on', this.screenOnHandler);
      }
    } catch (err) {
      // context 已销毁时忽略
    }
    this.appBgHandler = undefined;
    this.appFgHandler = undefined;
    this.screenOffHandler = undefined;
    this.screenOnHandler = undefined;
  }

  private async onAppBackground(): Promise<void> {
    this.appInBackground = true;
    console.info(`MuLiVideo appBackground pip=${this.pipActive} starting=${this.pipStarting} playing=${this.player.isPlaying} page=${this.pipPageId} visible=${this.pageVisible} hiddenAgo=${this.hiddenAtMs > 0 ? Date.now() - this.hiddenAtMs : -1}`);
    console.info(`MuLi PiP prefs enabled=${this.pipEnabled} auto=${this.pipAutoEnter} sys=${PiPWindow.isPiPEnabled()} armed=${this.pipAutoArmed} want=${this.autoPiPWanted()}`);
    /**
     * 只有「用户当前在看的这一份播放页」才允许响应退后台（V2.1.7）。
     *
     * 栈里可能还留着多份播放页实例（竖屏连播 / 推荐跳转 / 返回没销毁干净），
     * 它们都订阅了这条广播。旧实现里每一份都会去 armPiPAutoStart + startBackgroundTask
     * + player.play()：小窗归属被旧页面反复接管、长时任务互抢失败、
     * 旧视频的声音被重新 play 出来 —— 正是「小窗卡死」和「小窗卡死后响上一段视频」。
     */
    if (!this.isCurrentPage()) {
      console.info(`MuLiVideo appBackground ignored: stale page=${this.pipPageId} owner=${PlaybackGuard.ownerId()}`);
      // 残留实例在后台不能继续出声：它既不该起小窗，也不该把旧视频续上
      if (this.player.isPlaying) {
        this.player.pause();
      }
      return;
    }
    // 新一轮后台：宽限重启，上一轮用掉的「再等一次」额度清掉
    this.hiddenWatchdogStrikes = 0;
    /**
     * V2.1.9 兜底：部分机型 / 系统版本锁屏时并不向三方应用派发 usual.event.SCREEN_OFF，
     * 只发 onBackground。此时若直接查不到广播，就会走下面的自动小窗 / 中断续播路径，
     * 表现就是「不双击暂停、直接锁屏依旧在播」。这里直接问系统当前是否亮屏：
     * 灭屏等同锁屏，一律按 onScreenOff 处理（暂停 + 断小窗 + 不续播）。
     * 必须在 pipActive / autoPiPWanted 之前判断，否则小窗会抢先把播放权接走。
     */
    try {
      const screenOn: boolean = await power.isScreenOn();
      if (!screenOn) {
        console.info('MuLiVideo appBackground screen off (fallback): treat as lock screen');
        this.onScreenOff();
        return;
      }
    } catch (err) {
      // 个别机型查询失败，退回广播 / 原有逻辑
      console.warn(`MuLiVideo isScreenOn failed: ${String(err)}`);
    }
    // 画中画里画面还在播，退到后台不能停——停了小窗就是一张静止画面
    if (this.pipActive) {
      return;
    }
    // V2.1.9：锁屏 / 用户主动暂停期间一律不进小窗、不后台续播
    // （onScreenOff 已置 userPaused；解锁只清 screenOff，userPaused 要等用户手动点播放才清）
    if (this.screenOff || this.userPaused) {
      this.player.pause();
      this.stopBackgroundTask();
      return;
    }
    // V2.1.3：已开启「退后台自动进小窗」，系统会紧接着把画面交给小窗。
    // 这里同样不能暂停，否则自动拉起的小窗里是冻住的第一帧（与手动进小窗同一个道理）。
    if (this.autoPiPWanted()) {
      // onHidden 可能抢在前面把播放停了 / 把登记撤了，这里补一次：登记要幂等重开，画面要接着走
      this.armPiPAutoStart();
      // V2.1.9：按真实播放状态记录「进小窗前是否在播」。
      // 用户主动暂停后锁屏时 isPlaying=false，这里不能再写死 true，
      // 否则小窗起来时会把用户暂停的视频又播起来（双击暂停→锁屏自动播放）。
      this.pipPlayingBefore = this.player.isPlaying && !this.userPaused;
      // 关键：先撤掉 onHidden 挂的那个短宽限看门狗，再按「等小窗」的宽限重挂一次，
      // 否则小窗建窗慢一点就被提前 pause，小窗出来就是一张冻图（「小窗卡死」的根因）
      this.armHiddenWatchdog();
      // V2.1.6：起门前先拿长时任务（与手动进小窗同一条路），否则自动小窗里播放器会被系统冻住
      this.startBackgroundTask();
      if (!this.player.isPlaying && this.pipKeepPlaying && this.pipPlayingBefore && !this.userPaused) {
        this.player.play();
      }
      return;
    }
    // 只有「正在播」才算中断：本来就是暂停状态，回来也不该自己动起来
    if (!this.player.isPlaying) {
      return;
    }
    this.interrupted = true;
    this.interruptMs = this.positionRawMs;
    this.player.pause();
  }

  private async onAppForeground(): Promise<void> {
    console.info(`MuLiVideo appForeground pip=${this.pipActive} interrupted=${this.interrupted} playing=${this.player.isPlaying} page=${this.pipPageId} visible=${this.pageVisible} screenOff=${this.screenOff}`);
    this.appInBackground = false;
    this.clearHiddenWatchdog();
    this.hiddenWatchdogStrikes = 0;
    // V2.1.9：解锁回前台只清锁屏态，绝不因为锁屏这一下自动续播（用户得手动点播放）
    if (this.screenOff) {
      this.screenOff = false;
      this.interrupted = false;
      return;
    }
    // 旧页面实例不许把「被中断的上一段视频」续播出来（V2.1.7）
    if (!this.isCurrentPage()) {
      return;
    }
    if (this.pipActive) {
      return;
    }
    if (!this.interrupted || this.userPaused) {
      // V2.1.9：用户主动暂停的，回前台不自动续播
      return;
    }
    this.interrupted = false;
    if (!this.prefs.continuePlay) {
      return;
    }
    const target: number = this.interruptMs > 0 ? this.interruptMs : this.positionRawMs;
    if (target > 0) {
      this.player.seek(target);
    }
    await this.player.play();
    this.player.ensureAudio();
    this.showControls();
    this.showHud('已从中断处继续播放');
  }

  /**
   * 底部弹层的系统级材质（与「我的 - 更换背景」弹窗同一套）。
   *
   * 系统材质只在部分机型/系统版本可用，isImmersiveMaterialSupported() 为假时保持 undefined，
   * bindSheet 退回普通半模态底色，功能不受影响。
   */
  private initSheetMaterial(): void {
    try {
      this.sheetMaterialOn = uiMaterial.isImmersiveMaterialSupported();
      if (this.sheetMaterialOn) {
        this.sheetMaterial = new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR });
      } else {
        this.sheetMaterial = undefined;
      }
    } catch (err) {
      this.sheetMaterialOn = false;
      this.sheetMaterial = undefined;
    }
  }

  /**
   * 建好画中画控制器（幂等）：主动进小窗与「退后台自动进小窗」共用。
   *
   * 只有一版实现：直接复用页面里那颗 XComponent（id 'muli_video_canvas'）的 surface，
   * 系统把这块画面搬到小窗里，播放器完全不用换源，所以画质、弹幕、进度都是连续的。
   * 代价是画面所有权在小窗手上——此时原页面不可见，页面里的弹幕层也不会被看到（预期行为）。
   */
  private async ensurePiPController(): Promise<boolean> {
    const surface: string = this.currentSurfaceId();
    if (this.pipController !== undefined) {
      // 复用前提：还是同一颗画布。页面重建 / 画布换过就必须重绑，否则小窗出来了画面却冻在旧表面上。
      // 旧实现每次起窗都 stopPiP + 重建，反而把「本来好好的会话」也一起拆了（V2.1.6）
      if (surface.length === 0 || this.pipSurfaceId === surface) {
        return true;
      }
      await this.resetPiPController();
    }
    const config: PiPWindow.PiPConfiguration = {
      context: this.context(),
      componentController: this.xController,
      navigationId: NAV_ID,
      templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
      // 宽高都按视频真实比例给（长边 1280）：只给高度，横屏视频会被系统塞成 9:16 竖窗，上下全是黑边
      contentWidth: this.pipContentWidth(),
      contentHeight: this.pipContentHeight(),
      // 「前进 / 后退 5 秒」：VIDEO_PLAY 模板里对应 FAST_FORWARD_BACKWARD 这一组
      controlGroups: [PiPWindow.VideoPlayControlGroup.FAST_FORWARD_BACKWARD],
      defaultWindowSizeType: 1,
      cornerAdsorptionEnabled: true
    };
    try {
      const controller: PiPWindow.PiPController = await PiPWindow.create(config);
      controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
        this.onPipStateChanged(state, reason);
      });
      controller.on('controlEvent', (event: PiPWindow.ControlEventParam) => {
        this.onPipControlEvent(event);
      });
      controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType) => {
        this.onPipAction(event);
      });
      this.pipController = controller;
      this.pipSurfaceId = surface;
      return true;
    } catch (err) {
      this.pipController = undefined;
      console.warn(`MuLi PiP create failed: ${String(err)}`);
      return false;
    }
  }

  /**
   * 画中画三项开关的联动（V2.1.6）。
   *
   * 以前这里只管「自动进小窗」的登记：另外两项（后台画中画总开关、进小窗不暂停）
   * 只在起播那一刻读一次，所以用户在设置里改完总觉得「要重启才生效」。现在每一项
   * 改动都当场落到正在播的这一条上，不必重进播放页、更不必重启应用：
   * - 总开关关掉：撤掉系统自动拉起，正在放的小窗也一并收掉；
   * - 「不自动进小窗」关掉：撤掉系统登记，退到桌面不再弹窗；
   * - 「进小窗不暂停」：小窗正开着就按新值暂停 / 续播；
   * - 「画中画显示弹幕」：小窗正开着就当场停 / 启弹幕绘制循环。
   */
  private onPipPrefsChanged(): void {
    if (!this.pipEnabled) {
      // 总开关关掉：手动按钮已经拦住新请求，这里把已经在放的小窗也停掉
      this.disarmPiPAutoStart();
      if (this.pipActive || this.pipStarting) {
        this.pipSuppressed = true;
        this.stopPiP();
      }
      // 关掉总开关就别再占着小窗归属，否则下一条视频想开窗会被这条空归属挡住（V2.1.7）
      PiPRegistry.release(this.pipPageId);
      if (!this.pipActive) {
        this.stopBackgroundTask();
      }
      return;
    }
    if (this.autoPiPWanted()) {
      this.armPiPAutoStart();
    } else {
      this.disarmPiPAutoStart();
      // 只用不上自动小窗时不必常驻后台：前台把长时任务收掉，通知栏别一直挂着
      if (!this.pipActive) {
        this.stopBackgroundTask();
      }
    }
    if (!this.pipActive) {
      return;
    }
    // 小窗正在放：另外两项当场生效
    if (!this.pipKeepPlaying && this.player.isPlaying) {
      this.player.pause();
    } else if (this.pipKeepPlaying && !this.player.isPlaying && this.pipPlayingBefore && !this.userPaused) {
      this.player.play();
    }
    if (this.pipDanmaku) {
      this.startDanmakuLoop();
    } else {
      this.stopDanmakuLoop();
    }
    this.syncPiPControlStatus();
  }

  /** 规格里的「退到桌面 / 切到别的应用自动进小窗」是否具备条件（开关 + 系统支持） */
  private autoPiPWanted(): boolean {
    return this.pipEnabled && this.pipAutoEnter && PiPWindow.isPiPEnabled();
  }

  /**
   * 退后台兜底：小窗迟迟没起来时把画面停住。
   * 自动小窗在个别机型 / 系统开关下会静默失败，不停的话声音会留在后台空响。
   *
   * V2.1.7：
   * - 窗口已经登记在本页名下（PiPRegistry）时绝不暂停 —— pipActive 标志可能还没随
   *   STARTED 回调落地，旧实现会在这个空档把画面停掉，小窗起来就是冻图；
   * - 自动小窗只是起得慢（系统建窗 + 复制画布要 3~4 秒）时多给一个周期，
   *   并重新登记一次自动拉起，而不是提前 pause 造成「小窗卡死」。
   */
  private armHiddenWatchdog(): void {
    this.clearHiddenWatchdog();
    this.hiddenWatchdog = setTimeout(() => {
      this.hiddenWatchdog = -1;
      if (this.pipActive || this.pipStarting || !this.appInBackground) {
        return;
      }
      if (PiPRegistry.isOwner(this.pipPageId)) {
        console.info(`MuLi PiP owned, keep playing in background page=${this.pipPageId}`);
        return;
      }
      if (this.autoPiPWanted() && !this.pipSuppressed && this.player.isPlaying && this.hiddenWatchdogStrikes < 1) {
        this.hiddenWatchdogStrikes++;
        console.info(`MuLi PiP still starting: extend grace (${this.hiddenWatchdogStrikes}) page=${this.pipPageId}`);
        // 自动拉起可能被旧页面 disarm 过，或系统登记丢了：重开一次再等
        this.disarmPiPAutoStart();
        this.armPiPAutoStart();
        this.armHiddenWatchdog();
        return;
      }
      if (this.player.isPlaying) {
        console.info('MuLi PiP auto-start silent fail: pause in background');
        this.interrupted = true;
        this.interruptMs = this.positionRawMs;
        this.player.pause();
      }
      // 小窗没起来就不用后台跑了，把长时任务收掉，通知栏别留一条空任务
      this.stopBackgroundTask();
    }, PIP_WAIT_MS);
  }

  private clearHiddenWatchdog(): void {
    if (this.hiddenWatchdog !== -1) {
      clearTimeout(this.hiddenWatchdog);
      this.hiddenWatchdog = -1;
    }
  }

  /** 关掉「自动进小窗」：把系统侧的自动拉起撤掉 */
  private disarmPiPAutoStart(): void {
    if (!this.pipAutoArmed || this.pipController === undefined) {
      this.pipAutoArmed = false;
      return;
    }
    try {
      this.pipController.setAutoStartEnabled(false);
      this.pipAutoArmed = false;
      console.info('MuLi PiP auto-start disarmed');
    } catch (err) {
      this.pipAutoArmed = false;
      console.warn(`MuLi PiP auto-start disarm failed: ${String(err)}`);
    }
  }

  /**
   * 开启「回到桌面 / 切到别的应用时自动进画中画」（V2.1.3 规格）。
   *
   * 视频起播后调一次即可。系统在**第一次** setAutoStartEnabled(true) 时缓存当前 Navigation 栈顶，
   * 所以这里必须等播放页已经在栈顶、画面已经挂上 XComponent 之后再开，
   * 否则自动拉起的小窗背后会是别的页面。
   */
  private async armPiPAutoStart(): Promise<void> {
    if (this.pipAutoArmed || this.pipStarting || this.videoParam.bvid.length === 0) {
      return;
    }
    // 被盖住的旧页面不许登记自动小窗：否则退到桌面时系统拉起的是旧视频（V2.1.7）
    if (!this.isCurrentPage()) {
      console.info(`MuLi PiP arm skipped: stale page=${this.pipPageId}`);
      return;
    }
    // 只有持有播放权的这一页才能把系统级的「自动进小窗」登记在自己身上
    if (!PlaybackGuard.isOwner(this.playbackOwner) && !this.pipActive && !this.pipStarting) {
      console.info(`MuLi PiP arm skipped: not playback owner page=${this.pipPageId}`);
      return;
    }
    // 两个开关任一关掉都不该自动起小窗：默认「自动进小窗」是关的，只保留手动点小窗按钮
    if (!this.autoPiPWanted()) {
      return;
    }
    // 尺寸还没上报就等一下：竖屏视频此刻按 16:9 武装，系统会建成横窗（两侧大黑边）
    if (this.videoPixelWidth <= 0 && this.videoPixelHeight <= 0 && this.pipArmTries < 6) {
      this.pipArmTries++;
      console.info(`MuLi PiP arm deferred: size unknown (${this.pipArmTries})`);
      setTimeout(() => {
        this.armPiPAutoStart();
      }, 300);
      return;
    }
    this.pipArmTries = 0;
    const ready: boolean = await this.ensurePiPController();
    if (!ready) {
      return;
    }
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller === undefined) {
      return;
    }
    // 自动小窗同样要接管归属：否则旧页面残留的小窗会一直挂在桌面上（V2.1.5）。
    // 放在拿到控制器之后：控制器都拿不到就接管，会留下一条永远不关的「空归属」（V2.1.7）
    PiPRegistry.takeOver(this.pipPageId, () => {
      this.yieldPiP();
    });
    try {
      // 真实比例可能比 create 那会儿才拿到（onVideoSize 晚于 prepared）：登记前按最新宽高对齐一次
      controller.updateContentSize(this.pipContentWidth(), this.pipContentHeight());
    } catch (err) {
      console.warn(`MuLi PiP content size update failed: ${String(err)}`);
    }
    try {
      controller.setAutoStartEnabled(true);
      this.pipAutoArmed = true;
      console.info(`MuLi PiP auto-start armed: ${this.pipContentWidth()}x${this.pipContentHeight()}`);
    } catch (err) {
      this.pipAutoArmed = false;
      PiPRegistry.release(this.pipPageId);
      console.warn(`MuLi PiP auto-start failed: ${String(err)}`);
    }
  }

  /**
   * 统一压栈入口：先记一笔「下一层是本页自己推的」。
   *
   * NavDestination 的 onHidden 分不清「被自己压的页面盖住」和「应用退到后台」，
   * 靠这一笔标记区分：自己压的才暂停 + 撤掉自动小窗，退后台则保留登记继续播。
   */
  private pushChild(name: string, param: Object): void {
    if (this.pathStack === undefined) {
      return;
    }
    this.pushedChild = true;
    // 进 UP 主页时视频不停：转小窗浮在主页上方（推荐视频等其它压栈仍按原逻辑暂停）
    this.pushWantsPiP = name === 'user';
    // 兜底：万一这次压栈没成（栈已变空等），别让标记一直挂着，
    // 否则下一次退到桌面会被误判成「被别的页面盖住」，自动小窗就又不起作用了
    setTimeout(() => {
      this.pushedChild = false;
      this.pushWantsPiP = false;
    }, 1500);
    pushParamPage(this.pathStack, name, param);
  }

  /**
   * 进入画中画（顶部小窗按钮 / 横竖屏连播按返回时调用）。
   */
  private async enterPiP(): Promise<void> {
    if (this.pipStarting || this.pipActive) {
      return;
    }
    if (this.videoParam.bvid.length === 0) {
      this.toast('视频还没加载好，稍后再试');
      return;
    }
    if (!this.pipEnabled) {
      this.toast('设置里已关闭「后台画中画」');
      return;
    }
    if (!PiPWindow.isPiPEnabled()) {
      this.toast('当前设备不支持画中画');
      return;
    }
    this.pipStarting = true;
    console.info(`MuLiPiP enter request page=${this.pipPageId} playing=${this.player.isPlaying} surface=${this.currentSurfaceId().length > 6 ? this.currentSurfaceId().slice(-6) : 'none'} armed=${this.pipAutoArmed}`);
    // 用户主动再开小窗，就取消「上次关窗后别自动再开」的抑制
    this.pipSuppressed = false;
    // P0-4：进小窗前留一帧静帧（对照 Pilink capturePipStill），
    // 之后小窗还原压回新页时用它铺底，避免画布重挂瞬间黑屏
    PiPStill.capture(this.context(), 'muli_video_canvas').catch(() => {
      // 截图失败时退回封面占位
    });
    // 先乐观置位：startPiP 一返回系统就会把应用切到后台，
    // 'muli_app_background' 可能比 stateChange(STARTED) 先到，等它到了才置位就会把播放暂停，小窗成静止画面
    this.pipPlayingBefore = this.player.isPlaying;
    this.pipActive = true;
    try {
      /**
       * 长时任务保留（V2.1.6 复核结论）。
       *
       * 2.1.5 曾怀疑「挂着 AUDIO_PLAYBACK 会让应用被当成后台音频应用、小窗画面被停」，
       * 但这个长时任务从 2.1.2 就在、2.1.4 的小窗是正常的 —— 它不是这一轮卡死的新变量；
       * 去掉反而会让应用在后台真的被挂起（画面和声音一起停）。所以这里维持原样：
       * 起窗前先拿长时任务，保证小窗里的播放器不会被系统冻住。
       *
       * 真正的新变量是 DASH 双播放器：音轨单独一条、视频轨 HEVC 解码失败时首帧永远不来，
       * 表现就是「声音有了、画面没出」，小窗里同样只有声音、画面冻住。
       * 这一路的兜底在 VideoPlayer 的首帧看门狗（onVideoStalled → 回落单文件）。
       */
      await this.startBackgroundTask();
      // 控制器复用与否由 ensurePiPController 按画布 surface 判断，这里不再无条件重建
      const ready: boolean = await this.ensurePiPController();
      if (!ready) {
        throw new Error('PiP controller unavailable');
      }
      // 接管小窗归属：把之前那份播放页可能还挂着的小窗先关掉（V2.1.5）
      PiPRegistry.takeOver(this.pipPageId, () => {
        this.yieldPiP();
      });
      let started: boolean = await this.startPiPWithSize(false);
      if (!started && this.pipAspect() < 1) {
        /**
         * 竖屏视频（9:16）单独一档兜底（V2.1.5）：
         * 部分机型不接受「高 > 宽」的 contentSize，startPiP 既不成功也不回调。
         * 这时退成 16:9 的横窗，画面按比例居中（左右留黑），至少小窗能出来、能继续播。
         */
        console.warn(`MuLi PiP portrait fallback: aspect=${this.pipAspect().toFixed(3)}`);
        started = await this.startPiPWithSize(true);
      }
      if (!started) {
        throw new Error('PiP start timeout');
      }
    } catch (err) {
      this.pipActive = false;
      this.pipStarting = false;
      this.stopBackgroundTask();
      // 起不来就把控制器丢掉，下次重新建（留着会让后续每次尝试都被同一条坏会话拖住）
      this.dropPiPController();
      // 归属也要还回去：否则这条失败记录会把后面所有页面的小窗都挡在门外（V2.1.7）
      PiPRegistry.release(this.pipPageId);
      /**
       * 失败时**不能**再 restorePiPPlayState（它会重新 play）：
       * 起窗失败这一刻应用往往已经被系统切到后台，再 play 就是一段看不见画面、
       * 也关不掉的声音 —— 用户说的「回到桌面还能听见上一个视频」就是这条路径。
       * 前台失败（用户还看得见页面）则保持原状，不打断。
       */
      if (this.appInBackground) {
        this.player.pause();
      }
      this.pipPlayingBefore = false;
      this.toast(this.pipErrorText(err));
      return;
    }
    this.pipStarting = false;
  }

  /**
   * 按指定比例起小窗，带超时（V2.1.5）。
   *
   * `landscape` 为真时强制 16:9（竖屏视频的兜底档）。
   */
  private async startPiPWithSize(landscape: boolean): Promise<boolean> {
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller === undefined) {
      return false;
    }
    try {
      if (landscape) {
        controller.updateContentSize(PIP_LONG_EDGE, Math.round(PIP_LONG_EDGE * 9 / 16));
      } else {
        controller.updateContentSize(this.pipContentWidth(), this.pipContentHeight());
      }
    } catch (err) {
      console.warn(`MuLi PiP content size update failed: ${String(err)}`);
    }
    return this.startPiPWithTimeout(controller);
  }

  /**
   * startPiP + 看门狗。
   *
   * 系统在个别比例 / 个别稿件上会「既不成功也不报错」，Promise 永远挂着；
   * 没有超时的话 pipStarting 一直是 true，用户之后每次点小窗都毫无反应（看起来就是小窗卡死）。
   */
  private startPiPWithTimeout(controller: PiPWindow.PiPController): Promise<boolean> {
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      let settled: boolean = false;
      const finish = (ok: boolean): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (this.pipStartTimer !== -1) {
          clearTimeout(this.pipStartTimer);
          this.pipStartTimer = -1;
        }
        resolve(ok);
      };
      this.pipStartTimer = setTimeout(() => {
        this.pipStartTimer = -1;
        if (!settled) {
          console.warn('MuLi PiP start timeout, treat as failure');
          finish(false);
        }
      }, PIP_START_TIMEOUT_MS);
      controller.startPiP().then(() => {
        console.info(`MuLi PiP started ${this.pipContentWidth()}x${this.pipContentHeight()}`);
        finish(true);
      }).catch((err: Error) => {
        console.warn(`MuLi PiP start failed: ${err.message}`);
        finish(false);
      });
    });
  }

  /** 当前画布的 surfaceId（没就绪时返回空串，不抛） */
  private currentSurfaceId(): string {
    try {
      const id: string = this.xController.getXComponentSurfaceId();
      return id === undefined || id === null ? '' : id;
    } catch (err) {
      return '';
    }
  }

  /** 丢掉当前控制器：解监听、关窗、清引用，下次重新 create */
  private dropPiPController(): void {
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    this.pipController = undefined;
    this.pipSurfaceId = '';
    this.pipAutoArmed = false;
    if (controller === undefined) {
      return;
    }
    try {
      controller.off('stateChange');
      controller.off('controlEvent');
      controller.off('controlPanelActionEvent');
    } catch (err) {
      // 已回收时忽略
    }
    // 只关自己名下的窗口；别的页面已经接管时，这里关掉会把新小窗掐死（V2.1.7）
    if (PiPRegistry.isOwner(this.pipPageId) || PiPRegistry.ownerPage().length === 0) {
      controller.stopPiP().catch(() => {
        // 已经不在小窗态时会抛，忽略
      });
    }
  }

  /**
   * 让出小窗（别的播放页要接管，或自动小窗被顶掉）。
   *
   * 只 stopPiP 是不够的：窗口关掉后播放器还在跑，应用又在后台，
   * 用户听到的就是「上一个视频的声音，却看不到画面」——
   * 这条正是「小窗卡死 + 后台残留上一个视频声音」里那一路声音的来源。
   */
  private yieldPiP(): void {
    this.pipSuppressed = true;
    this.pipActive = false;
    this.pipPlayingBefore = false;
    this.player.pause();
    this.stopPiP();
  }

  /**
   * 重建控制器前的清理：**先真的停掉旧窗口，再解监听**。
   *
   * create 出来的控制器绑的是当次那颗 XComponent 的 surface；
   * 页面重建过、或上一次起窗失败过，复用旧会话就会把画面绑到已销毁的 surface 上，
   * 表现就是「小窗出来了但画面冻结」。每次起窗都重建，代价是几十毫秒，换来的是稳。
   */
  private async resetPiPController(): Promise<void> {
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    this.pipController = undefined;
    this.pipSurfaceId = '';
    this.pipAutoArmed = false;
    if (controller === undefined) {
      return;
    }
    try {
      await controller.stopPiP();
    } catch (err) {
      // 窗口根本没建起来 / 已经销毁：忽略
    }
    try {
      controller.off('stateChange');
      controller.off('controlEvent');
      controller.off('controlPanelActionEvent');
    } catch (err) {
      // 已回收时忽略
    }
  }

  /** 主动退出画中画（顶栏按钮在小窗里不可见，这里主要给「还原原页面」和页面销毁兜底） */
  private async stopPiP(): Promise<void> {
    if (this.pipController === undefined) {
      return;
    }
    /**
     * 只关自己的窗口（V2.1.7）。
     *
     * 旧页面实例的僵尸自检 / 播放权抢占 / 设置变更也会走到这里；不加归属判断，
     * 它会把新页面刚起的小窗掐掉，用户看到的就是「小窗出来一下就冻住 / 消失」。
     */
    if (!PiPRegistry.isOwner(this.pipPageId) && PiPRegistry.ownerPage().length > 0) {
      console.info(`MuLiPiP stopPiP skipped: owner=${PiPRegistry.ownerPage()} page=${this.pipPageId}`);
      return;
    }
    console.info(`MuLiPiP stopPiP requested page=${this.pipPageId} active=${this.pipActive} stack=${this.pipCallerHint()}`);
    try {
      await this.pipController.stopPiP();
    } catch (err) {
      console.warn(`MuLi PiP stop failed: ${String(err)}`);
    }
  }

  /** 诊断用：谁在关小窗 */
  private pipCallerHint(): string {
    try {
      const stack: string | undefined = new Error().stack;
      if (stack === undefined) {
        return '';
      }
      const lines: string[] = stack.split('\n');
      return lines.length > 3 ? lines[3].trim().slice(0, 70) : '';
    } catch (err) {
      return '';
    }
  }

  private onPipStateChanged(state: PiPWindow.PiPState, reason: string): void {
    console.info(`MuLiPiP stateChange state=${state} reason=${reason} pipActive=${this.pipActive} pipStarting=${this.pipStarting} page=${this.pipPageId}`);
    if (state === PiPWindow.PiPState.STARTED) {
      this.pipActive = true;
      this.hiddenWatchdogStrikes = 0;
      this.clearHiddenWatchdog();
      // 系统把应用切后台时会触发 'muli_app_background'，pipActive 为真时那边直接放行，不会暂停
      // 「进入/退出画中画不自动暂停」关掉时，进小窗这一刻把画面停住（小窗里是当前帧，不再往下走）
      if (!this.pipKeepPlaying && this.player.isPlaying) {
        this.player.pause();
      } else if (this.pipKeepPlaying && this.pipPlayingBefore && !this.player.isPlaying && !this.userPaused) {
        // 开关是「不自动暂停」：进小窗这一下的竞态把播放停了就补回来，
        // 否则表现就是「开了不暂停，偶尔进小窗还是停住」（V2.1.5）
        // V2.1.9：用户主动暂停时不补播
        this.player.play();
      }
      // 「画中画显示弹幕」关掉时不再逐帧重绘弹幕层：小窗期间页面不可见，白跑 30fps 只费电
      if (!this.pipDanmaku) {
        this.stopDanmakuLoop();
      }
      this.syncPiPControlStatus();
      this.syncPlaybackSession(true);
      /**
       * 再补两次同步（V2.1.5）：STARTED 这一下控制层还没画出来，
       * 此时推的状态会被丢掉，小窗上的按钮停在默认的「播放」图标上——
       * 视频明明在播却显示 ▶，看起来就是「图标反了」。
       */
      setTimeout(() => {
        if (this.pipActive) {
          this.syncPiPControlStatus();
        }
      }, 280);
      setTimeout(() => {
        if (this.pipActive) {
          this.syncPiPControlStatus();
        }
      }, 900);
      /**
       * 进小窗这一刻把音轨接回来（V2.1.7）。
       *
       * 「进/出小窗偶尔没声音」：音轨是独立播放器，小窗 STARTED 时主播放器可能被暂停再补播，
       * 音轨却没人再调 play；另外旧页面实例的 play/pause 也会在切换瞬间把音轨摁掉。
       * 这里在小窗控制层真正画出来的两个时间点各确认一次。
       */
      this.player.ensureAudio();
      setTimeout(() => {
        if (this.pipActive) {
          this.player.ensureAudio();
        }
      }, 300);
      setTimeout(() => {
        if (this.pipActive) {
          this.player.ensureAudio();
        }
      }, 900);
      return;
    }
    if (state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
      this.pipActive = false;
      this.hiddenWatchdogStrikes = 0;
      this.pageVisible = true;
      this.hiddenAtMs = 0;
      // 窗口已经没了：释放归属，别让后来的页面被一条已经不存在的归属挡住（V2.1.7）
      PiPRegistry.release(this.pipPageId);
      // 回到原页面继续画弹幕（进小窗时可能被上面的开关停掉了）
      this.startDanmakuLoop();
      this.stopBackgroundTask();
      if (state === PiPWindow.PiPState.ERROR) {
        // 小窗异常退出（系统回收 / 渲染异常）：窗口已经不在，声音必须一起停，
        // 否则就是用户报的「桌面能听见上一个视频、却看不见画面」
        console.warn(`MuLi PiP error exit: ${reason}`);
        this.pipSuppressed = true;
        this.pipPlayingBefore = false;
        this.player.pause();
        this.syncPiPControlStatus();
        return;
      }
      /**
       * 小窗被关掉（拖进垃圾桶 / 点关闭）与「还原回原页面」必须分开处理：
       * 前者是用户不要这段播放了，一定得停 —— 之前这里统一走 restorePiPPlayState，
       * 进小窗前在播就把播放器重新 play 起来，应用还在后台，于是声音留在看不见的地方继续放，
       * 用户回到应用再播另一条，听起来就是「两段视频同时在播、还关不掉」。
       */
      if (reason === 'dragDelete' || reason === 'panelActionDelete') {
        this.pipSuppressed = true;
        this.pipPlayingBefore = false;
        this.player.pause();
        this.syncPiPControlStatus();
        this.syncPlaybackSession(true);
        return;
      }
      if (reason === 'panelActionRestore') {
        // 还原回原页面：按「进入/退出画中画不自动暂停」决定要不要动播放状态
        this.pipSuppressed = true;
        if (!this.pipKeepPlaying) {
          this.player.pause();
        } else if (this.pipPlayingBefore && !this.player.isPlaying && !this.userPaused) {
          // 语义是「退出时也不自动暂停」：中途被别的分支停掉就补一次续播（V2.1.5）
          // V2.1.9：用户主动暂停时不补播
          this.player.play();
        }
        this.syncPiPControlStatus();
        // 回到页面时音轨也可能停在 paused：补一次，避免「退出小窗后没声音」（V2.1.7）
        this.player.ensureAudio();
        return;
      }
      // 其它退出（系统回收 / 直接 stopPiP）：只把后台任务收掉，播放状态原样留着
      if (!this.pipKeepPlaying) {
        this.player.pause();
      } else if (this.appInBackground) {
        // 窗口没了、应用还在后台：没有任何可见画面，不能把声音留在后台（V2.1.7）
        console.info(`MuLi PiP stopped in background: pause to avoid ghost audio page=${this.pipPageId}`);
        this.player.pause();
      } else {
        this.player.ensureAudio();
      }
    }
  }

  private async onPipControlEvent(event: PiPWindow.ControlEventParam): Promise<void> {
    if (event.controlType === PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE) {
      // 必须等 toggle 真的落地再同步：toggle 是异步的，立刻读 isPlaying 拿到的还是旧值，
      // 推给小窗的就是「反过来的图标」（V2.1.5）
      // V2.1.9：这是用户显式在小窗上点播放/暂停，同步记录暂停意图
      this.setUserPaused(this.player.isPlaying);
      await this.player.toggle();
      this.syncPiPControlStatus();
      this.syncPlaybackSession(true);
      return;
    }
    // V2.1.3：小窗上的「前进 / 后退」——按 5 秒相对跳，与播控中心、页面内快进快退同一套逻辑
    if (event.controlType === PiPWindow.PiPControlType.FAST_FORWARD) {
      this.seekBy(PIP_SEEK_STEP_MS);
      return;
    }
    if (event.controlType === PiPWindow.PiPControlType.FAST_BACKWARD) {
      this.seekBy(-PIP_SEEK_STEP_MS);
      return;
    }
    if (event.controlType === PiPWindow.PiPControlType.VIDEO_NEXT) {
      this.playRandomNext();
      this.syncPiPControlStatus();
      return;
    }
    if (event.controlType === PiPWindow.PiPControlType.VIDEO_PREVIOUS) {
      this.playRandomNext();
      this.syncPiPControlStatus();
    }
  }

  private onPipAction(event: PiPWindow.PiPActionEventType): void {
    if (event === 'playbackStateChanged') {
      this.syncPiPControlStatus();
      this.syncPlaybackSession(true);
    } else if (event === 'fastForward') {
      this.seekBy(PIP_SEEK_STEP_MS);
    } else if (event === 'fastBackward') {
      this.seekBy(-PIP_SEEK_STEP_MS);
    } else if (event === 'nextVideo' || event === 'previousVideo') {
      this.playRandomNext();
      this.syncPiPControlStatus();
    }
  }

  /** 把当前播放状态推给小窗的播放/暂停按钮，否则小窗按钮图标会和实际状态对不上 */
  private syncPiPControlStatus(): void {
    if (this.pipController === undefined) {
      return;
    }
    const playing: boolean = this.playing;
    /**
     * 图标取向（V2.1.7 实机定论）：status 描述的是「播放器当前是否在播」，
     * PLAY(1) = 在播 → 小窗画暂停图标；PAUSE(0) = 已暂停 → 画三角播放图标。
     *
     * 2.1.5 报「图标反了」不是映射错，而是同步时机：那时用 `player.isPlaying` 在 STARTED
     * 立刻取一次，DASH 视频轨还没进 playing，于是「在播」被当成「暂停」发出去。
     * 2.1.6 因此把映射反了过来（在播 → PAUSE），实机就成了「在播显示三角」——反而确认了
     * 正向映射本身是对的。现在改回正向，并用页面的 `playing`（由播放器状态回调维护）同步。
     */
    try {
      this.pipController.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
        playing ? PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
      console.info(`MuLi PiP control sync: playing=${playing}`);
    } catch (err) {
      // 小窗还没起来时忽略
    }
  }

  /** 退出画中画后按进入前的播停状态恢复（进小窗前暂停着，回来也不该自己开播） */
  private restorePiPPlayState(): void {
    if (!this.pipPlayingBefore || this.userPaused) {
      this.player.pause();
      return;
    }
    this.player.play();
  }

  /**
   * 申请「音频播放」长时任务。
   *
   * 进画中画 / 退到后台后，没有长时任务系统会挂起进程，AVPlayer 跟着停住 ——
   * 表现就是小窗里画面冻在第一帧、声音也没了，或者切到 QQ 再回来视频已经暂停。
   *
   * V2.1.3 修的两处：
   * 1. 先建好并激活 AVSession 再申请长时任务 —— 系统校验「音频播放」类长时任务时要求本应用
   *    有活跃的媒体会话，之前只申请长时任务、没有会话，校验不过（9800005），任务根本没起来；
   * 2. 有了会话才会出现通知栏 / 播控中心的播放卡片，也就是规格里说的「长时任务卡片」。
   *
   * 失败不阻塞：小窗照常起，只是退后台可能被挂起（部分机型还要在设置里允许后台活动）。
   */
  private async startBackgroundTask(): Promise<void> {
    if (this.backgroundRunning) {
      return;
    }
    try {
      const ctx: common.UIAbilityContext = this.context();
      // 长时任务 + 通知栏卡片的前提：媒体会话先激活
      await this.playbackSession.attach(ctx);
      this.syncPlaybackSession(true);
      /**
       * 长时任务收敛成进程内唯一一份（V2.1.7）。
       *
       * 旧实现每个页面实例各申请一次：旧页面先申请成功、新页面再申请就失败，
       * 而旧页面随后在 onHidden / 僵尸自检里又把任务停掉 —— 小窗还在，任务没了，
       * 进程被挂起就是用户看到的「小窗卡死」。现在按 owner 记账，只有最后一个 owner
       * 释放时才真的 stop（实现见 BackgroundPlaybackTask）。
       */
      this.backgroundRunning = await BackgroundPlaybackTask.ensure(this.pipPageId, ctx);
    } catch (err) {
      this.backgroundRunning = false;
      console.warn(`MuLi background task failed: ${String(err)}`);
    }
  }

  private async stopBackgroundTask(): Promise<void> {
    if (!this.backgroundRunning) {
      return;
    }
    this.backgroundRunning = false;
    await BackgroundPlaybackTask.release(this.pipPageId);
  }

  private pipErrorText(err: Error): string {
    const code: number = (err as BusinessError).code;
    if (code === 801) {
      return '当前设备不支持画中画';
    }
    if (code === 1300013) {
      return '画中画创建失败，请重试';
    }
    if (code === 1300034) {
      return '已有其他悬浮窗在运行，先关闭再试';
    }
    if (code === 401) {
      return '画中画参数异常';
    }
    if (err.message.indexOf('timeout') >= 0) {
      return '这个视频响应太慢，画中画没起来，稍后再试';
    }
    return '画中画打开失败';
  }

  /**
   * 视频真实宽高比（宽 / 高）。
   *
   * 优先用系统上报的像素宽高；拿不到时退回 videoAspect —— 注意它是 **height / width**，
   * 要取倒数（之前直接把 videoAspect 当「宽/高」乘进宽度，横屏视频就被算成了 405×720 的竖窗，
   * 这正是「横屏进小窗后变成 9:16、上下大片黑边」的根因）。
   */
  private pipAspect(): number {
    if (this.videoPixelWidth > 0 && this.videoPixelHeight > 0) {
      return this.videoPixelWidth / this.videoPixelHeight;
    }
    if (this.videoAspect > 0) {
      return 1 / this.videoAspect;
    }
    return 16 / 9;
  }

  /** 小窗内容宽（px）：长边固定 1280，短边由真实比例推出 */
  /**
   * 视频真实尺寸到手后，把画中画窗口比例对齐过来。
   *
   * 这一步不能省：`onVideoSize` 往往晚于「自动小窗武装」——
   * 竖屏视频（9:16）在武装那一刻尺寸还是 0，`pipAspect()` 退回 16:9，
   * 系统就按 1280×720 建了一个横窗，竖屏画面塞进去两侧全是黑边，
   * 看起来就是「竖屏进小窗不显示画面」。尺寸一到就补一次，并且把当时推掉的武装补上。
   */
  private syncPiPSize(): void {
    const width: number = this.pipContentWidth();
    const height: number = this.pipContentHeight();
    if (this.pipController !== undefined) {
      try {
        this.pipController.updateContentSize(width, height);
        console.info(`MuLi PiP size synced: ${width}x${height}`);
      } catch (err) {
        console.warn(`MuLi PiP size sync failed: ${String(err)}`);
      }
    }
    if (this.autoPiPWanted() && !this.pipAutoArmed && !this.pipActive && !this.pipStarting) {
      this.armPiPAutoStart();
    }
  }

  private pipContentWidth(): number {
    const aspect: number = this.pipAspect();
    const width: number = aspect >= 1 ? PIP_LONG_EDGE : Math.round(PIP_LONG_EDGE * aspect);
    // 必须对齐到偶数（V2.1.6）：9:16 竖屏原样算出来是 719x1280，
    // 奇数宽在 YUV420 上无法对齐，实测系统既不建窗也不报错 —— 就是「竖屏进小窗没反应」。
    return Math.max(2, Math.floor((width > 0 ? width : PIP_LONG_EDGE) / 2) * 2);
  }

  /** 小窗内容高（px）：与 pipContentWidth 成对，横屏视频得到的是「宽 > 高」的横向小窗 */
  private pipContentHeight(): number {
    const aspect: number = this.pipAspect();
    const height: number = aspect >= 1 ? Math.round(PIP_LONG_EDGE / aspect) : PIP_LONG_EDGE;
    return Math.max(2, Math.floor((height > 0 ? height : Math.round(PIP_LONG_EDGE * 9 / 16)) / 2) * 2);
  }

  /**
   * 相对跳转：小窗「前进 / 后退 5 秒」与播控中心快进快退共用。
   *
   * 尾部留 800ms 余量——跳到片尾会立刻触发自动连播，用户按的是「后退」却把视频切走了。
   */
  private seekBy(deltaMs: number): void {
    const total: number = this.durationMs > 0 ? this.durationMs : this.player.durationMs;
    let target: number = Math.floor(this.positionRawMs + deltaMs);
    if (target < 0) {
      target = 0;
    }
    if (total > 1200 && target > total - 800) {
      target = total - 800;
    }
    this.player.seek(target);
    this.positionRawMs = target;
    this.positionMs = target;
    this.lastShownSec = Math.floor(target / 1000);
    this.showHud(deltaMs > 0 ? `前进 ${Math.round(deltaMs / 1000)} 秒` : `后退 ${Math.round(-deltaMs / 1000)} 秒`);
    this.syncPlaybackSession(true);
  }

  /**
   * 把当前播放状态推给播控中心 / 通知栏（V2.1.3）。
   *
   * 进度回调每秒一次，所以 force=false 时按 1 秒节流；播放 / 暂停 / 切集这类「一次性事件」
   * 必须 force=true —— 否则刚拖完进度又立刻暂停，被节流吞掉的那次推送会让播控卡片一直显示「播放中」。
   * 会话建不起来（机型不支持 AVSession）时静默跳过，播放本身不受影响。
   */
  private async syncPlaybackSession(force: boolean): Promise<void> {
    if (this.videoParam.bvid.length === 0) {
      return;
    }
    if (!force && Date.now() - this.sessionSyncedAt < 900) {
      return;
    }
    this.sessionSyncedAt = Date.now();
    const ctx: common.UIAbilityContext = this.context();
    const attached: boolean = await this.playbackSession.attach(ctx);
    if (!attached) {
      return;
    }
    const snapshot: PlaybackSnapshot = new PlaybackSnapshot();
    snapshot.assetId = this.videoParam.bvid;
    snapshot.title = this.detail.title;
    snapshot.artist = this.detail.authorName;
    snapshot.cover = this.detail.cover;
    snapshot.playing = this.player.isPlaying;
    snapshot.positionMs = this.positionRawMs > 0 ? this.positionRawMs : this.player.positionMs;
    snapshot.durationMs = this.durationMs > 0 ? this.durationMs : this.player.durationMs;
    snapshot.width = this.videoPixelWidth;
    snapshot.height = this.videoPixelHeight;
    await this.playbackSession.sync(snapshot);
  }

  /** 播控中心的播放 / 暂停 / 停止 / 跳转 / 切集指令接线 */
  private bindPlaybackSession(): void {
    this.playbackSession.onPlay = () => {
      // V2.1.9：播控中心的播放是用户显式续播，清掉暂停意图，别再挡住自动续播
      this.setUserPaused(false);
      this.player.play();
      this.syncPlaybackSession(true);
    };
    this.playbackSession.onPause = () => {
      // V2.1.9：播控中心暂停也是用户主动暂停，置位防止后台自动起播
      this.setUserPaused(true);
      this.player.pause();
      this.syncPlaybackSession(true);
    };
    this.playbackSession.onStop = () => {
      this.player.pause();
      this.syncPlaybackSession(true);
    };
    this.playbackSession.onSeek = (ms: number) => {
      this.player.seek(Math.max(0, ms));
      this.positionMs = Math.max(0, ms);
      this.positionRawMs = Math.max(0, ms);
      this.lastShownSec = Math.floor(Math.max(0, ms) / 1000);
      this.syncPlaybackSession(true);
    };
    this.playbackSession.onFastForward = (deltaMs: number) => {
      this.seekBy(deltaMs);
    };
    this.playbackSession.onRewind = (deltaMs: number) => {
      this.seekBy(-deltaMs);
    };
    this.playbackSession.onNext = () => {
      this.playRandomNext();
      this.syncPlaybackSession(true);
    };
    this.playbackSession.onPrevious = () => {
      this.playRandomNext();
      this.syncPlaybackSession(true);
    };
  }

  /**
   * 监听键盘高度：输入卡要在键盘正上方。
   *
   * 这里不再「无条件上移键盘高度」——系统默认的 OFFSET 避让已经把整页顶上去一次，
   * 再叠一层 margin 就会把卡片顶到屏幕中间（中间空出一大块）。
   * 做法：先把本页切成 RESIZE 避让（页面被压矮，卡片自然贴住键盘），
   * 同时用「键盘高度 − 页面实际被压矮的高度」兜底——万一页面没被压矮，也能自己补足差额。
   */
  private bindKeyboard(): void {
    try {
      window.getLastWindow(this.context()).then((win: window.Window) => {
        this.mainWin = win;
        this.applyAvoidMode(KeyboardAvoidMode.RESIZE);
        this.readBottomInset(win);
        // 画布压到状态栏下面了，状态栏文字得用浅色（关闭沉浸 / 白色增量条时反过来）
        this.reassertStatusBar();
        this.keyboardWatcher = (height: number) => {
          this.keyboardH = height > 0 ? this.getUIContext().px2vp(height) : 0;
          this.syncKbOffset();
        };
        win.on('keyboardHeightChange', this.keyboardWatcher);
      }).catch(() => {
        // 拿不到窗口就保持原位，浮层仍在页面内
      });
    } catch (err) {
      console.warn(`MuLiVideo keyboard watch failed: ${String(err)}`);
    }
  }

  private applyAvoidMode(mode: KeyboardAvoidMode): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(mode);
    } catch (err) {
      console.warn(`MuLiVideo setKeyboardAvoidMode failed: ${String(err)}`);
    }
  }

  /**
   * 状态栏文字 / 图标的明暗：本页画布压在状态栏下面，只有浅色图标看得清；
   * 退出页面还原成深色，别把其它浅色页面的状态栏弄成白字。
   */
  private applyStatusBarContent(win: window.Window, light: boolean): void {
    win.setWindowSystemBarProperties({ statusBarContentColor: light ? '#FFFFFF' : '#000000' })
      .catch((err: Error) => {
        console.warn(`MuLiVideo statusBarContent failed: ${err.message}`);
      });
  }

  /**
   * 重新下发状态栏图标明暗，并延迟补几次。
   *
   * V2.2.6 反馈：从推荐区打开的视频返回上一个视频、或竖屏连播返回普通页后，
   * 状态栏只剩区域、系统图标不可见。子页 aboutToDisappear 下发深色、父页 onShown
   * 下发浅色的先后顺序在转场中并不固定，`setWindowSystemBarEnable` / 横竖屏切换结束后
   * 系统也可能把内容颜色重置回默认深色。这里在可见后延迟再落两次，确保最终以本页
   * 当前所处的明暗状态为准。
   */
  private reassertStatusBar(): void {
    if (this.mainWin === undefined || this.fullscreen || !this.statusBarAlive || !this.pageVisible) {
      return;
    }
    const win: window.Window = this.mainWin;
    this.applyStatusBarContent(win, this.lightStatusBar());
    // 横竖屏 / 系统栏显隐完成后，系统可能还会再重置一次内容颜色；多在几个时间点兜底。
    // 每个延迟回调都校验页面仍存活且可见，避免旧播放页的定时器去覆盖新页面。
    const delays: Array<number> = [120, 400, 700, 1000, 1400, 1800, 2200];
    delays.forEach((delay: number) => {
      setTimeout(() => {
        if (!this.fullscreen && this.statusBarAlive && this.pageVisible && this.mainWin === win) {
          this.applyStatusBarContent(win, this.lightStatusBar());
        }
      }, delay);
    });
  }

  /**
   * 播放期间保持屏幕常亮。
   * 之前只看视频不点屏幕，系统的休眠计时照样走，看到一半就黑屏；
   * 这里跟随播放状态开关，暂停与退出页面都会立即关闭，不会白耗电。
   */
  private setKeepScreenOn(on: boolean): void {
    if (this.keepOn === on) {
      return;
    }
    this.keepOn = on;
    const apply = (win: window.Window): void => {
      win.setWindowKeepScreenOn(on).catch((err: Error) => {
        console.warn(`MuLiVideo keepScreenOn=${on} failed: ${err.message}`);
      });
    };
    if (this.mainWin !== undefined) {
      apply(this.mainWin);
      return;
    }
    window.getLastWindow(this.context()).then(apply).catch(() => {
      // 拿不到窗口时忽略
    });
  }

  /**
   * 读底部手势条高度，键盘收起时输入卡内容要让开这一条；
   * 顺带读状态栏高度——本页已经铺到屏幕最上沿（画布压在状态栏下面），顶部控件得自己让开。
   */
  private readBottomInset(win: window.Window): void {
    try {
      const area: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.bottomInset = this.getUIContext().px2vp(area.bottomRect.height);
    } catch (err) {
      this.bottomInset = 0;
    }
    try {
      const sys: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(sys.topRect.height);
    } catch (err) {
      this.topInset = 0;
    }
  }

  /** 页面根容器尺寸变化：键盘弹出（RESIZE）时会变小，用它算系统已经让出了多少 */
  private onPageResize(height: number): void {
    if (height > 0) {
      this.pageH = height;
      // 竖屏连播的滑出/滑入位移与画面高度都按整屏算
      if (this.stageH !== height) {
        this.stageH = height;
      }
    }
    this.syncKbOffset();
  }

  private syncKbOffset(): void {
    if (this.keyboardH <= 0) {
      // 键盘收起时的高度就是基准高度
      if (this.pageH > 0) {
        this.basePageH = this.pageH;
      }
      this.kbOffset = 0;
      return;
    }
    const shrunk: number = this.basePageH > 0 ? Math.max(0, this.basePageH - this.pageH) : 0;
    this.kbOffset = Math.max(0, this.keyboardH - shrunk);
  }

  private async bootstrap(): Promise<void> {
    this.syncCanvasSize();
    try {
      const ctx = this.context();
      this.prefs = await PlayerPrefs.load(ctx);
      // 删隐名单先读出来：首屏评论落地时才能直接把隐掉的过滤掉
      await HiddenCommentStore.load(ctx);
    } catch (err) {
      console.warn(`MuLiVideo prefs load ignored: ${String(err)}`);
    }
    await this.loadDetail();
    this.showControls();
    this.applyFocusComment();
    this.applyFocusReply();
  }

  /**
   * 消息中心点「回复我的 / 收到的赞」进来：落到评论区并定位到那条评论（V2.1.4）。
   *
   * 消息页已经把顶层评论 rpid 放进 focusRpid（root_id 优先，其次 source_id / native_uri），
   * 这里等播放页与评论都就绪后消费一次，之后清空参数，避免返回再进来又跳一次。
   */
  private applyFocusReply(): void {
    const rpid: string = this.videoParam.focusRpid;
    if (rpid.length === 0) {
      return;
    }
    const sub: string = this.videoParam.focusSubRpid;
    const alt: string = this.videoParam.focusAltRpid;
    this.videoParam.focusRpid = '';
    this.videoParam.focusSubRpid = '';
    this.videoParam.focusAltRpid = '';
    console.info(`MuLiVideo locate from message: rpid=${rpid} alt=${alt} sub=${sub}`);
    setTimeout(() => {
      if (this.infoTabIndex !== 1) {
        this.switchTab(1);
      }
      this.locateComment(rpid, sub, alt);
    }, 320);
  }

  /**
   * 在评论区定位一条评论。
   *
   * 评论区是「顶层评论」的列表，所以先把 rpid 归到它所属的那一层（CommentService.focus），
   * 再看这一层在不在已加载的列表里：
   * - 在 → 直接滚到它并高亮；
   * - 不在（可能在后面的页 / 已被压到列表深处）→ 把这条插到列表最前面，保证一定能看到；
   * - 接口拿不到（已删除 / 风控）→ 换备选 id 再试一次，都失败才提示，不硬造一条假评论。
   *
   * V2.1.5：消息里的 id 有三个（root / source / target），语义不完全一样，
   * 单个 id 查不到是常态；这里按「主候选 → 备选候选」依次 resolve，
   * 并且滚动改成带重试（列表重建的第一帧 scrollToIndex 会被丢掉，之前只试一次就放弃）。
   */
  private async locateComment(rootRpid: string, subRpid: string, altRpid: string = ''): Promise<void> {
    if (!this.commentLoaded) {
      await this.loadComments(true);
    }
    let resolved: string = '';
    let target: VideoComment | undefined = this.comments.find((c: VideoComment) => c.rpid === rootRpid);
    if (target !== undefined) {
      resolved = rootRpid;
    } else {
      const candidates: Array<string> = altRpid.length > 0 ? [rootRpid, altRpid] : [rootRpid];
      for (let i = 0; i < candidates.length; i++) {
        const candidate: string = candidates[i];
        if (candidate.length === 0) {
          continue;
        }
        const inList: VideoComment | undefined =
          this.comments.find((c: VideoComment) => c.rpid === candidate);
        if (inList !== undefined) {
          target = inList;
          resolved = candidate;
          break;
        }
        let fetched: VideoComment | null = null;
        try {
          fetched = await CommentService.focus(this.detail.aid, candidate);
        } catch (err) {
          fetched = null;
        }
        console.info(`MuLiVideo locate try rpid=${candidate} hit=${fetched !== null}`);
        if (fetched === null) {
          continue;
        }
        CommentService.resolveReplyTargets(fetched.preview, fetched);
        this.pinnedComment = fetched;
        this.comments = this.withPinned(this.comments);
        target = fetched;
        resolved = candidate;
        break;
      }
    }
    if (target === undefined || resolved.length === 0) {
      this.toast('这条评论可能已被删除');
      return;
    }
    console.info(`MuLiVideo locate done rpid=${resolved} user=${target.name} text=${target.message.slice(0, 24)}`);
    this.scrollToComment(resolved);
    this.focusedRpid = resolved;
    // 提示条：只高亮不解释的话，用户滚了一下就不知道自己在看哪条（高亮 8 秒，够读完一条）
    this.toast(`已定位到 ${target.name} 的评论`);
    setTimeout(() => {
      if (this.focusedRpid === resolved) {
        this.focusedRpid = '';
      }
    }, 8000);
    // 消息指向的是楼中楼里的某条回复：顺带把这层展开，用户能一眼看到是谁回的
    if (subRpid.length > 0) {
      await this.expandToSub(target, subRpid);
      // 楼中楼展开以后楼层变高，原来那次 scrollToIndex 的落点已经不准了，再滚一次
      this.scrollToComment(resolved);
    }
  }

  /**
   * 展开某一楼并确保 subRpid 这条子回复真的在列表里（V2.1.8）。
   *
   * 之前只调 toggleSub：它只拉楼中楼第 1 页（10 条），
   * 回复层级一深消息就定位不到——用户看到的是「楼层展开了，但没有我说的那条」。
   * 这里改成一直往后翻页直到翻到，翻不到就在末尾停下；页数封顶避免爆请求。
   */
  private async expandToSub(root: VideoComment, subRpid: string): Promise<void> {
    if (this.expandedRpid !== root.rpid) {
      this.toggleSub(root);
    }
    if (subRpid.length === 0) {
      return;
    }
    const MAX_PAGES: number = 10;
    for (let round = 0; round < MAX_PAGES; round++) {
      // 等这一页回来：loadSub 是异步的，靠 subLoading 轮询等它落下
      for (let waited = 0; waited < 40 && this.subLoading; waited++) {
        await new Promise<void>((resolve: () => void) => {
          setTimeout(() => {
            resolve();
          }, 80);
        });
      }
      const hit: number = this.subComments.findIndex((c: VideoComment) => c.rpid === subRpid);
      if (hit >= 0) {
        console.info(`MuLiVideo locate sub hit rpid=${subRpid} round=${round} total=${this.subComments.length}`);
        break;
      }
      if (this.subEnd) {
        // 翻到底也没有：可能被删了，或接口没返回，提示但不再硬翻
        console.info(`MuLiVideo locate sub miss rpid=${subRpid} pages=${round + 1}`);
        this.toast('这条回复可能已被删除');
        return;
      }
      const nextPage: number = this.subPage + 1;
      await this.loadSub(false);
      if (this.subPage === nextPage && this.expandedRpid !== root.rpid) {
        break;
      }
    }
    this.focusedSubRpid = subRpid;
    setTimeout(() => {
      if (this.focusedSubRpid === subRpid) {
        this.focusedSubRpid = '';
      }
    }, 8000);
  }

  /**
   * 把某条评论滚到顶部并重试。
   *
   * 评论区在切 tab 之后会重建，第一帧调用 scrollToIndex 常常「调用成功但没动」；
   * 之前只延时 120ms 调一次，失败就只剩高亮，看起来就是「没定位到」。
   */
  private scrollToComment(rpid: string): void {
    let attempt: number = 0;
    const tick = (): void => {
      attempt++;
      const index: number = this.comments.findIndex((c: VideoComment) => c.rpid === rpid);
      if (index < 0) {
        return;
      }
      try {
        // 列表第 0 项是评论头（排序 / 条数），所以 +1；对齐到顶部，别只保证「露出来」
        this.commentScroller.scrollToIndex(index + 1, true, ScrollAlign.START);
        console.info(`MuLiVideo locate scroll rpid=${rpid} index=${index} attempt=${attempt}`);
      } catch (err) {
        console.warn(`MuLiVideo locate scroll failed: ${String(err)}`);
      }
      if (attempt < 3) {
        setTimeout(tick, 320);
      }
    };
    setTimeout(tick, 140);
    // 评论列表通常 0.5~1s 才回来，回来后会整体刷新一次位置：再补两枪，别只在首帧滚
    setTimeout(() => {
      const index: number = this.comments.findIndex((c: VideoComment) => c.rpid === rpid);
      if (index < 0) {
        return;
      }
      try {
        this.commentScroller.scrollToIndex(index + 1, true, ScrollAlign.START);
      } catch (err) {
        // 列表还在重建时忽略
      }
    }, 1200);
  }

  /**
   * 动态页（V2.1.2）点「评论」进来：直接落到评论区并展开输入框。
   *
   * 这个标记只在本次进入时消费一次，避免离开再回来又把评论区顶上来；
   * 延迟一点等布局落定，否则 requestFocus 会被随后的一次重建冲掉。
   */
  private applyFocusComment(): void {
    if (!this.videoParam.focusComment) {
      return;
    }
    this.videoParam.focusComment = false;
    setTimeout(() => {
      if (this.infoTabIndex !== 1) {
        this.switchTab(1);
      }
      this.openComposer('', '', '');
    }, 260);
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 按屏幕宽度算出 16:9 的内嵌画布高度 */
  private syncCanvasSize(): void {
    try {
      const widthPx: number = display.getDefaultDisplaySync().width;
      const widthVp: number = this.getUIContext().px2vp(widthPx);
      this.canvasHeight = Math.round(widthVp * 9 / 16);
    } catch (err) {
      console.warn(`MuLiVideo sync canvas size failed: ${String(err)}`);
    }
  }

  /**
   * 竖屏连播入口（工具行正中那颗向下箭头）。
   * 进入后画面向下铺满整屏、信息区变成贴底的浮层，退出即回到 16:9 常规排版。
   */
  private togglePortraitMode(): void {
    this.portraitMode = !this.portraitMode;
    // 进出连播都要把切换临时态（位移 / 预热 / 历史）清干净，避免上一条的封面串进来
    this.resetPortraitSwitchState();
    // 画布高度依赖模式，等布局落定再算一次，避免 16:9 的旧高度残留
    setTimeout(() => {
      this.syncCanvasSize();
    }, 60);
    if (this.portraitMode) {
      this.portraitInfoVisible = true;
      this.showControls();
      // 一进来就把下一条备好
      this.prefetchNextPortrait();
    }
    // 进出竖屏连播时画面是否铺到状态栏下面会变，图标明暗跟着重算
    this.reassertStatusBar();
  }

  /** 竖屏连播点「评论」：退出连播回到普通播放页，并直接把信息区切到评论区 */
  private exitPortraitToComments(): void {
    this.portraitMode = false;
    this.resetPortraitSwitchState();
    // 退出连播后画布回到 16:9，布局落定再校一次高度
    setTimeout(() => {
      this.syncCanvasSize();
    }, 60);
    // 强制切到评论 tab（即使当前下标已是 1，也要保证 Tabs controller 与高亮同步）
    this.infoTabIndex = 1;
    this.infoTab = TAB_KEYS[1];
    try {
      this.tabsController.changeIndex(1);
    } catch (err) {
      // Tabs 尚未挂载时忽略
    }
    if (!this.commentLoaded) {
      this.loadComments(true);
    }
    this.showControls();
    this.reassertStatusBar();
  }

  aboutToDisappear(): void {
    // 从现在起本页的延迟状态栏回调都不再生效（否则退出后兜底定时器会盖掉目标页面的图标明暗）
    this.statusBarAlive = false;
    this.stopDanmakuLoop();
    this.clearHiddenWatchdog();
    this.stopZombieWatch();
    // 长按三连绕圈定时器随页面销毁一起清掉
    this.cancelTripleHold();
    // 撤销播放守卫的登记：本页的播放器马上要释放，回调里引用的对象也会失效
    PlaybackGuard.release(this.playbackOwner);
    this.playbackOwner = '';
    if (this.controlTimer !== -1) {
      clearTimeout(this.controlTimer);
      this.controlTimer = -1;
    }
    if (this.hudTimer !== -1) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
    // 页面都没了，小窗必须一起收掉，否则会留一个小窗对着已释放的 surface。
    // 例外：返回是「起小窗 + 退页」一步走的时候，窗口和播放器要交给 PiPHost 继续放，
    // 否则小窗会立刻冻在最后一帧、声音也断掉——那就等于没进小窗。
    const handoff: boolean = this.pipActive && this.pipController !== undefined;
    const ctrl: PiPWindow.PiPController | undefined = this.pipController;
    this.pipActive = false;
    this.pipController = undefined;
    if (handoff && ctrl !== undefined) {
      /**
       * 窗口与播放器交给 PiPHost：小窗归属也一起转过去（V2.1.7）。
       * 之前这里先 release 了归属，旧页面再接管时没有任何东西拦得住它，
       * 新小窗刚出来就被旧页面停掉 / 被旧视频顶掉。
       */
      PiPHost.adopt(this.pipPageId, ctrl, this.player, () => {
        this.stopBackgroundTask();
      }, this.videoParam);
    } else if (ctrl !== undefined) {
      try {
        ctrl.off('stateChange');
        ctrl.off('controlEvent');
        ctrl.off('controlPanelActionEvent');
      } catch (err) {
        // 监听已被系统回收时忽略
      }
      // 撤掉系统侧的自动进小窗：否则页面走了，退桌面仍会弹一个没有主的空小窗
      try {
        ctrl.setAutoStartEnabled(false);
      } catch (err) {
        // 控制器已失效时忽略
      }
      // 只关自己名下的窗口，别把新页面正在用的小窗一起关掉（V2.1.7）
      if (PiPRegistry.isOwner(this.pipPageId) || PiPRegistry.ownerPage().length === 0) {
        ctrl.stopPiP().catch((err: Error) => {
          console.warn(`MuLi PiP release failed: ${err.message}`);
        });
      }
      PiPRegistry.release(this.pipPageId);
    }
    // 页面都没了，先把系统侧的「自动进小窗」撤掉，再收长时任务；
    // 交给 PiPHost 继续放的时候这两件事都不能做（撤了自动拉起没事，但长时任务一停，
    // 后台的音频立刻被系统掐掉，小窗就只剩一帧画面）。
    if (!handoff) {
      PiPStill.clear();
      this.disarmPiPAutoStart();
      this.stopBackgroundTask();
      PiPRegistry.release(this.pipPageId);
    }
    // 播控中心 / 通知栏的卡片跟着页面一起收掉
    this.playbackSession.release();
    if (this.prefs.continuePlay && this.videoParam.bvid.length > 0 && this.positionRawMs > 0) {
      PlayerPrefs.saveProgress(this.context(), this.videoParam.bvid, this.positionRawMs);
    }
    // 关页前补一条本机观看记录（5 秒节流的那次可能刚过没多久）
    this.recordHistory(Math.floor(this.positionRawMs / 1000));
    this.restoreBrightness();
    this.setKeepScreenOn(false);
    this.unbindAppLifecycle();
    // 播放器在 handoff 时归 PiPHost 所有，页面这边不能释放它
    if (!handoff) {
      this.player.release();
    }
    this.restorePortrait();
    // 退出本页把避让模式还原，避免影响其它页面（搜索页等）的默认弹起行为
    this.applyAvoidMode(KeyboardAvoidMode.OFFSET);
    if (this.mainWin !== undefined) {
      // V2.2.6（需求 2）：退出本页时把状态栏还原成深色（给浅色页面用）。
      // 但如果是「子播放页返回上一个播放页」，父页的 onShown 可能早于这里的回收时机，
      // 立即落深色会把父页刚下发的浅色覆盖掉，造成返回后状态栏内容不可见。
      // 延迟到转场之后再落深色；父页 onShown 里的 reassertStatusBar 也会在更晚的
      // 120 / 400ms 再补浅色，最终的可见页永远以自己下发的明暗为准。
      const win: window.Window = this.mainWin;
      setTimeout(() => {
        this.applyStatusBarContent(win, false);
      }, 80);
    }
    if (this.mainWin !== undefined && this.keyboardWatcher !== undefined) {
      try {
        this.mainWin.off('keyboardHeightChange', this.keyboardWatcher);
      } catch (err) {
        // 窗口已销毁时忽略
      }
    }
  }

  /**
   * 载入视频详情 + 播放地址。
   *
   * prefetched 非空且 bvid 对得上时走「预热命中」分支：详情与播放地址都已经在手里，
   * 只做一次 setSource —— 竖屏连播上滑能立刻出画，靠的就是这条路径。
   */
  private async loadDetail(prefetched?: PortraitPrefetch | null, keepForward: boolean = false): Promise<void> {
    // V2.3.0 起播链路埋点：入口时刻打 entryTap，之后 sourceReady / prepared / firstFrame / audioOut 由播放器补点
    PlayStartupTrace.begin(this.videoParam.bvid, this.prefs.quality);
    // P0-4：小窗「还原」压回来的新页认领了托管的播放器：画布迟一步重新挂上时，
    // 播放器会按自己记着的进度在原位置重建，这里不能再取流 / setSource，否则又从头开始。
    if (this.handbackClaimed) {
      this.handbackClaimed = false;
      this.loading = true;
      this.errorText = '';
      const mobile: boolean = this.isMobileNetwork();
      const allowed: boolean = this.autoPlay && (!mobile || this.mobileAutoPlay);
      this.autoAllowed = allowed;
      this.manualPending = false;
      try {
        const info: VideoDetail = await VideoService.detail(this.videoParam.bvid, this.videoParam.aid);
        this.detail = info;
        RecommendProfile.recordView(info.tname);
        this.applyBriefPrefs();
        this.loadTags(info.bvid);
        this.videoParam.bvid = info.bvid;
        this.videoParam.aid = info.aid;
        if (info.cid > 0) {
          this.videoParam.cid = info.cid;
        }
        this.likeCount = info.likeCount;
        this.syncLikeText();
        this.loading = false;
        this.started = true;
        const pos: number = this.player.positionMs;
        const dur: number = this.player.durationMs;
        if (pos > 0) {
          this.positionRawMs = pos;
          this.positionMs = pos;
          this.lastShownSec = Math.floor(pos / 1000);
        }
        if (dur > 0) {
          this.durationMs = dur;
        }
        this.playing = this.player.isPlaying;
        // 画布重新挂上（attachSurface 见到 surfaceId 变了会按 positionMs 重建播放器）
        this.waitForSurface();
        this.loadAuthorStat(info.authorMid);
        this.loadRecommendList(info.bvid);
        this.loadLikeState();
        this.loadDanmaku();
        this.loadSubtitles();
        this.loadSponsorSegments();
        if (this.infoTabIndex === 1 && !this.commentLoaded) {
          this.loadComments(true);
        }
        this.prefetchNextPortrait();
      } catch (err) {
        this.loading = false;
        this.errorText = err instanceof Error ? err.message : '视频信息加载失败';
        // 元数据拉不到也别把托管播放器晾着：直接按正常流程重新取流
        this.handbackClaimed = false;
        await this.loadDetail(undefined, false);
      }
      return;
    }
    // 换视频（竖屏连播上滑 / 点推荐）：先把上一条的最终进度写进本机历史再重置
    this.recordHistory(Math.floor(this.positionRawMs / 1000));
    // V2.2.2 补充：除了「回退 / 前进」这两种连播导航，任何换片都让前进历史作废
    if (!keepForward) {
      this.portraitForward = [];
    }
    this.portraitEnterAt = Date.now();
    this.loading = true;
    this.errorText = '';
    this.showRecommendCard = false;
    this.playEnded = false;
    this.displayExtra = 0;
    this.started = false;
    this.videoBuffering = false;
    this.positionMs = 0;
    this.positionRawMs = 0;
    this.lastShownSec = -1;
    this.playError = '';
    this.playRetried = false;
    // V2.1.9：换视频是全新的播放，用户暂停意图随之清掉（否则新视频的 prepared 自动播会被挡住）
    // V2.2.3：关闭「视频自动播放」时反过来 —— 新视频 prepared 后只加载不自动起播，等用户手动点播放
    // V2.2.3 二次补充：移动网络下还需「移动网络下允许播放」开关，未开启时提示并停手动起播
    const mobile: boolean = this.isMobileNetwork();
    const allowed: boolean = this.autoPlay && (!mobile || this.mobileAutoPlay);
    this.autoAllowed = allowed;
    if (mobile && this.autoPlay && !this.mobileAutoPlay) {
      this.toast('请在我的-设置-播放设置-播放器开启移动网络允许播放');
    } else if (mobile && allowed && !mobileFirstTipShown) {
      mobileFirstTipShown = true;
      this.toast('移动网络播放中，请注意流量消耗！');
    }
    this.setUserPaused(!allowed);
    this.manualPending = !allowed;
    // 换视频后两类回落都重新计一次（音轨失败 / 有进度没画面）
    this.audioFallbackTried = false;
    this.videoFallbackTried = false;
    this.stallRecoveries = 0;
    this.autoDownAttempts = 0;
    this.autoDownQn = 0;
    this.clearAutoDownTimer();
    this.sbLastPos = -1;
    this.resetComments();
    // 换视频：弹幕列表 / 时钟 / 点赞态都属于上一条，先全部清掉再按新视频拉
    this.resetDanmaku();
    this.audioFallbackTried = false;
    // 换视频了：上一条被定位的评论不该再贴在新视频的评论列表里
    this.pinnedComment = null;
    this.liked = false;
    this.likeCount = 0;
    this.likeTextUi = '';
    this.favored = false;
    try {
      const warm: PortraitPrefetch | null = prefetched !== undefined ? prefetched : null;
      if (warm !== null && warm.param.bvid === this.videoParam.bvid && warm.source.url.length > 0) {
        const ready: VideoDetail = warm.detail;
        this.detail = ready;
        RecommendProfile.recordView(ready.tname);
        this.applyBriefPrefs();
        this.loadTags(ready.bvid);
        this.videoParam.bvid = ready.bvid;
        this.videoParam.aid = ready.aid;
        if (ready.cid > 0) {
          this.videoParam.cid = ready.cid;
        }
        this.likeCount = ready.likeCount;
        this.syncLikeText();
        this.loading = false;
        await this.player.setSource(warm.source.url, warm.source.audioUrl);
        this.waitForSurface();
        this.loadAuthorStat(ready.authorMid);
        this.loadRecommendList(ready.bvid);
        this.loadLikeState();
        this.loadDanmaku();
        this.loadSubtitles();
        this.loadSponsorSegments();
        if (this.infoTabIndex === 1 && !this.commentLoaded) {
          this.loadComments(true);
        }
        this.prefetchNextPortrait();
        return;
      }
      const info: VideoDetail = await VideoService.detail(this.videoParam.bvid, this.videoParam.aid);
      this.detail = info;
      RecommendProfile.recordView(info.tname);
      this.applyBriefPrefs();
      this.loadTags(info.bvid);
      this.videoParam.bvid = info.bvid;
      this.videoParam.aid = info.aid;
      if (info.cid > 0) {
        this.videoParam.cid = info.cid;
      }
      this.likeCount = info.likeCount;
      this.syncLikeText();
      if (this.prefs.continuePlay) {
        const saved: number = await PlayerPrefs.loadProgress(this.context(), this.videoParam.bvid);
        // V2.2.6（需求 3.1）：已经看到结尾（距片尾不足 2 秒）的视频不再恢复进度，直接从头播，
        // 免得「点开还是结尾那几秒，马上又播完」。
        const endGuard: number = info.duration > 0 ? info.duration * 1000 - 2000 : 0;
        if (saved > 0 && (endGuard <= 0 || saved < endGuard)) {
          this.resumeMs = saved;
        } else {
          this.resumeMs = 0;
        }
      }
      this.loading = false;
      this.loadSponsorSegments();
      await this.loadPlayUrl();
      // 作者粉丝/投稿与推荐列表都是「补充信息」，异步加载、失败静默，不能拖慢起播
      this.loadAuthorStat(info.authorMid);
      this.loadRecommendList(info.bvid);
      this.loadLikeState();
      this.loadDanmaku();
      this.loadSubtitles();
      // 连播 / 换集时若正停在评论版块，评论已随 resetComments 清空，这里补一次首屏
      if (this.infoTabIndex === 1 && !this.commentLoaded) {
        this.loadComments(true);
      }
      // 竖屏连播：这条刚开始播就把下一条备好
      this.prefetchNextPortrait();
    } catch (err) {
      this.loading = false;
      this.errorText = err instanceof Error ? err.message : '视频信息加载失败';
    }
  }

  /** DASH 音轨不可用时的回落：重新取单文件 mp4，尽量保持在原进度 */
  private async fallbackToSingleFile(): Promise<void> {
    const position: number = this.positionRawMs;
    try {
      const url: string = await VideoService.playUrl(
        this.videoParam.bvid, this.videoParam.cid, this.videoParam.aid, this.resolvePlayQn(),
        this.tryLookEnabled());
      // V2.2.2 补充：setSource 后 prepared 尚未到达，直接 seek() 会被丢弃 → 先预设恢复位置
      if (position > 1000) {
        this.player.setRestorePosition(position);
      }
      await this.player.setSource(url);
    } catch (err) {
      console.warn(`MuLiVideo single-file fallback failed: ${String(err)}`);
    }
  }

  private async loadPlayUrl(): Promise<void> {
    try {
      // V2.1.5：走 playSource —— 优先 DASH（视频轨 + 音轨），拿不到再回落单文件 mp4。
      // 之前一律单文件，服务端对未开大会员的账号基本只回 360P / 480P，设置里选 1080P 也没用。
      const qn: number = this.resolvePlayQn();
      this.activeQn = qn;
      const source: PlaySource = await VideoService.playSource(
        this.videoParam.bvid, this.videoParam.cid, this.videoParam.aid, qn, this.tryLookEnabled(),
        this.prefs.audioPreferCodecs);
      console.info(`MuLiVideo playing source q=${source.quality}(${source.qualityText()}) audio=${source.audioUrl.length > 0}`);
      // V2.3.0 起播埋点：对候选直链先做一次 TTFB 探测（失败不阻塞，只记日志）
      if (source.url.length > 0) {
        const ttfb: number = await probeMediaTtfb(source.url, 4000);
        if (ttfb >= 0) {
          PlayStartupTrace.noteTtfb(ttfb);
        }
      }
      await this.player.setSource(source.url, source.audioUrl);
      // XComponent 的 onLoad 在部分机型/时序下不触发，这里补一个兜底轮询
      this.waitForSurface();
    } catch (err) {
      this.playError = err instanceof Error ? err.message : '播放地址获取失败';
    }
  }

  /** 作者粉丝 / 投稿：拉取失败只留空，不影响页面其它内容 */
  private async loadAuthorStat(mid: number): Promise<void> {
    try {
      const stat: AuthorStat = await VideoService.authorStat(mid);
      if (stat.followerText.length === 0 && stat.archiveText.length === 0) {
        return;
      }
      const next: VideoDetail = this.detail.clone();
      next.followerText = stat.followerText;
      next.archiveText = stat.archiveText;
      this.detail = next;
    } catch (err) {
      console.warn(`MuLiVideo author stat ignored: ${String(err)}`);
    }
  }

  /**
   * 换视频后按「快捷操作」设置复位简介区（V2.1.6）。
   *
   * 只在这里执行一次：之后用户手动折叠 / 展开就听用户的，不能在设置变化或
   * 每次重绘时又把它掰回去，否则用户收起简介、只要界面刷新一下又自己弹开。
   */
  private applyBriefPrefs(): void {
    this.briefExpanded = this.briefAutoExpand;
    this.tagList = [];
  }

  /**
   * 稿件标签（V2.1.6）：异步补一条请求，失败静默。
   *
   * 返回时如果已经换过视频，就把结果丢掉 —— 否则 A 的标签会贴到 B 的简介上。
   */
  private async loadTags(bvid: string): Promise<void> {
    try {
      const list: Array<string> = await VideoService.tags(bvid);
      if (this.videoParam.bvid !== bvid) {
        return;
      }
      this.tagList = list;
      RecommendProfile.recordTags(list);
    } catch (err) {
      console.warn(`MuLiVideo tags ignored: ${String(err)}`);
    }
  }

  /**
   * 播放页下方推荐列表。
   *
   * 走「相关推荐」而不是首页信息流：feed 是按账号口味随机出的，跟当前这条视频没关系，
   * 看完一个装机视频下面推美妆，观感就是「跳脱」。related 由服务端按分区 / 标签 / 共同观众算，
   * 顺序即相关度，这里只做去重、过滤当前视频与命中过滤词的条目，最多 12 条（V2.2.1）。
   */
  private async loadRecommendList(bvid: string): Promise<void> {
    this.recommendLoading = true;
    try {
      const cards: Array<VideoCard> = await RecommendService.relatedOrFeed(bvid, 20);
      const blocked: Array<string> = PlayerPrefs.keywords(this.prefs.filterRecommend);
      const list: Array<VideoCard> = [];
      for (let i = 0; i < cards.length; i++) {
        if (cards[i].bvid.length > 0 && cards[i].bvid !== bvid &&
          !PlayerPrefs.hitKeyword(cards[i].title, blocked)) {
          list.push(cards[i]);
        }
        // V2.2.1：相关推荐上限放宽到 12 条（原来 8 条），横竖屏同一份列表
        if (list.length >= 12) {
          break;
        }
      }
      // 换视频后旧请求才回来：bvid 已经变了就别覆盖新的列表
      if (this.videoParam.bvid === bvid) {
        this.recommendList = list;
      }
    } catch (err) {
      this.recommendList = [];
      console.warn(`MuLiVideo recommend list failed: ${String(err)}`);
    }
    this.recommendLoading = false;
  }

  // ---------------- 空降助手（V2.2.1） ----------------

  /** 空降开关 / 配置 tick 变化：重新读取偏好，重置跳过记录并按新配置重拉片段 */
  private onSbPrefChanged(): void {
    PlayerPrefs.load(this.context()).then((loaded: PlayerPrefs) => {
      this.prefs = loaded;
      this.sbSkipped = new Set<string>();
      this.sbLastPos = -1;
      this.loadSponsorSegments();
    }).catch(() => {
      this.sbSkipped = new Set<string>();
      this.loadSponsorSegments();
    });
  }

  /** 空降助手服务器地址（配置页可改，空值回落默认） */
  private sbServer(): string {
    const server: string = this.prefs.sbServer.trim();
    return server.length > 0 ? server : SponsorBlockService.DEFAULT_SERVER;
  }

  /** 拉当前视频的空降片段：总开关关、无 cid 或接口失败都清空，不影响播放 */
  private loadSponsorSegments(): void {
    const bvid: string = this.videoParam.bvid;
    const cid: number = this.videoParam.cid;
    if (!this.sbEnabled || bvid.length === 0 || cid <= 0) {
      this.sponsorSegments = [];
      return;
    }
    const modes: string = this.prefs.sbModes;
    const cats: string = this.prefs.sbCategories;
    const infos = SponsorCategory.all();
    const allowedCats: Array<string> = [];
    for (let i = 0; i < infos.length; i++) {
      if (PlayerPrefs.sbMode(modes, cats, infos[i].key) !== 'off') {
        allowedCats.push(infos[i].key);
      }
    }
    if (allowedCats.length === 0) {
      this.sponsorSegments = [];
      return;
    }
    const minMs: number = Math.max(0, this.prefs.sbLimit) * 1000;
    SponsorBlockService.segments(bvid, cid, this.sbServer(), this.prefs.sbUserId)
      .then((all: Array<SponsorSegment>) => {
        // 旧视频的响应晚到：丢弃，防止把上个视频的片段套到当前进度上
        if (this.videoParam.bvid !== bvid) {
          return;
        }
        // 只保留可执行的动作：skip（跳过）与 poi（跳到精彩点）；show/manual 也保留用于进度条图例
        this.sponsorSegments = all.filter((seg: SponsorSegment) =>
          allowedCats.indexOf(seg.category) >= 0 &&
          (seg.endMs - seg.startMs) >= minMs &&
          (seg.actionType === 'skip' || seg.actionType === 'poi' || seg.actionType.length === 0));
        this.sbLastPos = -1;
      }).catch(() => {
        // 失败静默：空降助手是补充信息
      });
  }

  /**
   * 进度 tick 里的自动跳段（P1-5 取优）。
   * 按分类的跳过类型执行：always 每次进入都跳、once 只跳一次、manual 提示手动、
   * show 只显示图例；另受最短片段、快进中间跳过、Toast 与跳过追踪开关控制。
   */
  private sbAutoSkip(positionMs: number): void {
    if (!this.sbEnabled || this.dragging || this.sponsorSegments.length === 0) {
      return;
    }
    const prev: number = this.sbLastPos;
    this.sbLastPos = positionMs;
    const modes: string = this.prefs.sbModes;
    const cats: string = this.prefs.sbCategories;
    for (let i = 0; i < this.sponsorSegments.length; i++) {
      const seg: SponsorSegment = this.sponsorSegments[i];
      if (positionMs < seg.startMs || positionMs >= seg.endMs) {
        continue;
      }
      const mode: string = PlayerPrefs.sbMode(modes, cats, seg.category);
      if (mode === 'off' || mode === 'show') {
        continue;
      }
      const key: string = seg.uuid.length > 0 ? seg.uuid : `${seg.category}:${seg.startMs}`;
      if (mode === 'once' && this.sbSkipped.has(key)) {
        continue;
      }
      // 自然播放进入：上一帧在片段起点前且相邻；否则视为拖动/定位直接落进片段中间
      const naturalEntry: boolean = prev >= seg.startMs - 2000 && prev < seg.startMs;
      if (mode === 'always' && this.sbLastSkipUuid === key && Date.now() - this.sbLastSkipAt < 1500) {
        continue;
      }
      if (mode === 'manual') {
        this.sbSkipped.add(key);
        if (naturalEntry && this.prefs.sbToast) {
          this.toast(`空降助手：检测到${SponsorCategory.shortTitle(seg.category)}片段，可拖动进度条跳过`);
        }
        continue;
      }
      if (!naturalEntry && !this.prefs.sbSkipWhenSeek) {
        this.sbSkipped.add(key);
        continue;
      }
      if (mode === 'once' || seg.actionType === 'poi') {
        this.sbSkipped.add(key);
      }
      this.sbLastSkipUuid = key;
      this.sbLastSkipAt = Date.now();
      // poi（精彩看点）是「跳到该点看」，其余分类跳到片段尾部
      const target: number = seg.actionType === 'poi' ? seg.startMs : seg.endMs;
      this.player.seek(target);
      this.danmakuClockPos = target;
      this.danmakuClockAt = Date.now();
      if (this.prefs.sbTrack) {
        SponsorBlockService.reportViewed(seg.uuid, this.sbServer());
      }
      if (this.prefs.sbToast) {
        this.toast(`空降助手：已跳过${SponsorCategory.shortTitle(seg.category)}片段`);
      }
      break;
    }
  }

  // ---------------- 点赞 ----------------

  /**
   * 读取当前账号对这条视频的点赞态。
   * 未登录 / 接口风控都按「未点赞」渲染，不弹错，也不影响播放。
   */
  private async loadLikeState(): Promise<void> {
    const aid: number = this.detail.aid;
    if (aid <= 0 || !BiliCookie.isLogin()) {
      this.liked = false;
      return;
    }
    try {
      const relation: VideoRelation = await InteractiveService.relation(aid);
      if (this.detail.aid === aid) {
        this.liked = relation.liked;
        this.favored = relation.favored;
        // V2.2.1 投币：接口只有「投没投过」，枚数拿不到——已投时按 2 枚占位（1 币按钮置灰）
        this.coined = relation.coined;
        this.coinGiven = relation.coined ? 2 : 0;
      }
    } catch (err) {
      console.warn(`MuLiVideo like state failed: ${String(err)}`);
    }
  }

  /**
   * 点赞 / 取消点赞。
   * 先乐观更新（点赞数字立刻 +1 或 -1、图标当场变色），失败再整体回滚并提示服务端原因。
   */
  private async toggleLike(): Promise<void> {
    if (this.likeBusy) {
      return;
    }
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再点赞');
      return;
    }
    const aid: number = this.detail.aid;
    if (aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    const target: boolean = !this.liked;
    const beforeLiked: boolean = this.liked;
    const beforeCount: number = this.likeCount;
    this.likeBusy = true;
    this.liked = target;
    this.likeCount = Math.max(0, beforeCount + (target ? 1 : -1));
    this.syncLikeText();
    try {
      await InteractiveService.setLike(aid, target);
      if (target) {
        RecommendProfile.boostTags(this.tagList);
      }
      this.toast(target ? '已点赞' : '已取消点赞');
    } catch (err) {
      if (this.detail.aid === aid) {
        this.liked = beforeLiked;
        this.likeCount = beforeCount;
        this.syncLikeText();
      }
      this.toast(err instanceof Error ? err.message : '点赞失败');
    } finally {
      this.likeBusy = false;
    }
  }

  /** 把点赞数同步成展示文案；@State 直接参与 UI，改动必定触发刷新 */
  private syncLikeText(): void {
    if (this.likeCount > 0) {
      this.likeTextUi = shortCount(this.likeCount);
      return;
    }
    this.likeTextUi = this.detail.likeText.length > 0 ? this.detail.likeText : '';
  }

  // ---------------- 投币（V2.2.1） ----------------

  /** 投币数展示文案：本地 ±n 后重新格式化，避免从「1.2万」反算 */
  private syncCoinText(delta: number): void {
    const parsed: number = parseInt(this.detail.coinText, 10);
    if (Number.isFinite(parsed) && parsed > 0) {
      this.detail.coinText = shortCount(Math.max(0, parsed + delta));
      return;
    }
    // 原文案是「1.2万」这类缩写，反算不出原值：投币成功后直接翻倍口径不合适，保持原文案即可
    // （接口统计稍有延迟，下次进页面会拿到新值）
  }

  /** 打开投币面板（系统半模态，横竖屏共用同一面板） */
  private openCoinSheet(): void {
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再投币');
      return;
    }
    if (this.detail.aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    // 只投过 1 币时面板里 1 币置灰；relation 拿不到枚数时按已投 2 枚占位
    this.coinWithLike = false;
    this.openSheet(SHEET_COIN);
  }

  /**
   * 提交投币：multiply 1 或 2。
   * 成功后更新本面板状态 + 顺带点赞时同步点赞态，失败 toast 服务端原因。
   */
  private async submitCoin(multiply: number): Promise<void> {
    if (this.coinBusy) {
      return;
    }
    const aid: number = this.detail.aid;
    const upMid: number = this.detail.authorMid;
    this.coinBusy = true;
    try {
      await InteractiveService.addCoin(aid, multiply, this.coinWithLike, upMid);
      RecommendProfile.boostTags(this.tagList);
      this.coined = true;
      this.coinGiven = Math.min(2, this.coinGiven + multiply);
      this.syncCoinText(multiply);
      if (this.coinWithLike && !this.liked) {
        this.liked = true;
        this.likeCount += 1;
        this.syncLikeText();
      }
      this.toast(`投币成功（${multiply} 币）`);
      this.closeSheet();
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '投币失败');
    } finally {
      this.coinBusy = false;
    }
  }

  /** 投币面板里的单个枚数按钮：已投满 / 余额不足的置灰逻辑交给面板自身状态 */
  @Builder
  coinOption(coin: number, image: Resource) {
    Column({ space: 6 }) {
      Image(image)
        .width(72)
        .height(72)
        .objectFit(ImageFit.Contain)
        .fillColor($r('app.color.brand_primary'))
        .draggable(false)
        .opacity(this.coinGiven + coin > 2 ? 0.4 : 1)
      Text(`${coin} 币`)
        .fontSize(13)
        .fontColor(this.coinGiven + coin > 2
          ? $r('app.color.text_tertiary') : $r('app.color.text_primary'))
    }
    .padding({ left: 18, right: 18, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor($r('app.color.bg_field'))
    .onClick(() => {
      if (this.coinGiven + coin > 2) {
        this.toast('最多给这条视频投 2 枚币');
        return;
      }
      this.submitCoin(coin);
    })
  }

  /** 投币面板（系统半模态）：两个枚数 + 同时点赞勾选（参考 B 站投币弹窗） */
  @Builder
  coinSheet() {
    Column() {
      Row() {
        Text('投 2 枚币')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text(this.coinGiven >= 2 ? '已投满' : `${this.coinGiven}/2`)
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Center)

      // V2.2.2：投币图标全应用统一用 toubi.svg，颜色由 fillColor 统一成品牌色
      Row({ space: 12 }) {
        this.coinOption(1, $r('app.media.toubi'))
        this.coinOption(2, $r('app.media.toubi'))
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 8 }) {
        Checkbox({ name: 'coinLike' })
          .select(this.coinWithLike)
          .selectedColor($r('app.color.brand_primary'))
          .onChange((value: boolean) => {
            this.coinWithLike = value;
          })
        Text('同时点赞')
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 10, bottom: 4 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 2, bottom: 12 + this.bottomInset })
  }

  // ---------------- 收藏 / 稍后再看 ----------------

  /** 打开系统半模态：先定面板类型再点亮开关，bindSheet 才会拿到对应内容 */
  private openSheet(kind: string): void {
    this.sheetKind = kind;
    this.sheetVisible = true;
  }

  private closeSheet(): void {
    this.sheetVisible = false;
  }

  /** 从播放设置里的「字幕配置」跳转到 我的-设置-辅助功能（先收掉半模态，避免压在设置页上面） */
  private openAccessibilitySettings(): void {
    this.closeSheet();
    // 用统一压栈入口，让本页被盖住时暂停并撤掉自动小窗，返回时再接着播
    this.pushChild('settings_accessibility', '');
  }

  /** 系统半模态收起（下滑 / 点蒙层 / 返回键）后清掉面板类型 */
  private onSheetDismiss(): void {
    this.sheetKind = '';
  }

  /**
   * 打开收藏夹面板（系统半模态）。
   * 用带 rid 的 list-all：一次拿到「有哪些夹 + 这条在不在里面」，
   * 就不用收藏状态与夹列表分两次查、也不会出现勾选状态与实际情况不一致。
   * 勾选先落在本机（favChecked），点「确定」才一次性提交，方便一条视频同时收进多个夹。
   */
  private async openFavSheet(): Promise<void> {
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再收藏');
      return;
    }
    const aid: number = this.detail.aid;
    if (aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    this.favFolders = [];
    this.favChecked = [];
    this.favLoading = true;
    this.openSheet(SHEET_FAV);
    try {
      const folders: Array<FavFolder> = await LibraryService.foldersOf(aid);
      if (this.detail.aid === aid) {
        this.favFolders = folders;
        const checked: Array<number> = [];
        for (let i = 0; i < folders.length; i++) {
          if (folders[i].contains) {
            checked.push(folders[i].id);
          }
        }
        this.favChecked = checked;
        // 夹封面后台补（接口不返回 cover）：不挡面板出现，取到一张换一张
        this.fillFolderCovers(folders);
      }
      if (folders.length === 0) {
        this.toast('还没有收藏夹，请先到网页端建一个');
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '收藏夹加载失败');
    } finally {
      this.favLoading = false;
    }
  }

  /**
   * 收藏夹封面补齐。
   *
   * 列表接口不给 cover，只能逐夹取「最新一条视频」的封面当夹封面（b 站网页端同款做法）。
   * 一次并发 4 个，回一批刷一次；面板关掉或换片就停手。
   */
  private async fillFolderCovers(folders: Array<FavFolder>): Promise<void> {
    const pending: Array<FavFolder> = [];
    for (let i = 0; i < folders.length; i++) {
      if (folders[i].cover.length === 0 && folders[i].count > 0) {
        pending.push(folders[i]);
      }
    }
    const aid: number = this.detail.aid;
    for (let i = 0; i < pending.length; i += 4) {
      const slice: Array<FavFolder> = pending.slice(i, i + 4);
      const tasks: Array<Promise<void>> = [];
      for (let j = 0; j < slice.length; j++) {
        tasks.push(this.loadFolderCover(slice[j]));
      }
      await Promise.all(tasks);
      if (this.detail.aid !== aid || !this.sheetVisible || this.sheetKind !== SHEET_FAV) {
        return;
      }
      // 夹是普通对象，改字段不会触发刷新：整体换一份数组，ForEach 才重画
      this.favFolders = this.favFolders.slice();
    }
  }

  private async loadFolderCover(folder: FavFolder): Promise<void> {
    try {
      folder.cover = await LibraryService.folderCover(folder.id, folder.count);
    } catch (err) {
      console.warn(`MuLiVideo folder cover failed: ${String(err)}`);
    }
  }

  /** 本机切换某个夹的勾选（不请求，提交时统一处理） */
  private toggleFolderCheck(folder: FavFolder): void {
    const next: Array<number> = [];
    let hit: boolean = false;
    for (let i = 0; i < this.favChecked.length; i++) {
      if (this.favChecked[i] === folder.id) {
        hit = true;
      } else {
        next.push(this.favChecked[i]);
      }
    }
    if (!hit) {
      next.push(folder.id);
    }
    this.favChecked = next;
  }

  private isFolderChecked(folder: FavFolder): boolean {
    for (let i = 0; i < this.favChecked.length; i++) {
      if (this.favChecked[i] === folder.id) {
        return true;
      }
    }
    return false;
  }

  /**
   * 提交勾选：新增的夹一次请求收进去，取消勾选的夹一次请求移出。
   * 服务端成功后才改本地 contains —— 失败时面板保持原样，用户可以再点一次确定。
   */
  private async submitFavChecks(): Promise<void> {
    if (this.favBusy) {
      return;
    }
    const aid: number = this.detail.aid;
    const addIds: Array<number> = [];
    const delIds: Array<number> = [];
    for (let i = 0; i < this.favFolders.length; i++) {
      const folder: FavFolder = this.favFolders[i];
      const want: boolean = this.isFolderChecked(folder);
      if (want && !folder.contains) {
        addIds.push(folder.id);
      } else if (!want && folder.contains) {
        delIds.push(folder.id);
      }
    }
    if (addIds.length === 0 && delIds.length === 0) {
      this.closeSheet();
      return;
    }
    this.favBusy = true;
    try {
      await LibraryService.favDealMany(aid, addIds, delIds);
      RecommendProfile.boostTags(this.tagList);
      for (let i = 0; i < this.favFolders.length; i++) {
        const folder: FavFolder = this.favFolders[i];
        const want: boolean = this.isFolderChecked(folder);
        if (want !== folder.contains) {
          folder.contains = want;
          folder.count = Math.max(0, folder.count + (want ? 1 : -1));
        }
      }
      // 夹内对象是普通实例，改字段不会触发刷新：整体换一份数组
      this.favFolders = this.favFolders.slice();
      this.syncFavored();
      this.closeSheet();
      const added: number = addIds.length;
      const removed: number = delIds.length;
      if (added > 0 && removed > 0) {
        this.toast(`已更新 ${added + removed} 个收藏夹`);
      } else if (added > 0) {
        this.toast(added === 1 ? '已收藏' : `已收藏到 ${added} 个收藏夹`);
      } else {
        this.toast(removed === 1 ? '已取消收藏' : `已从 ${removed} 个收藏夹移除`);
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '收藏操作失败');
    } finally {
      this.favBusy = false;
    }
  }

  /** 只要还在任一收藏夹里，星标就是亮的 */
  private syncFavored(): void {
    let any: boolean = false;
    for (let i = 0; i < this.favFolders.length; i++) {
      if (this.favFolders[i].contains) {
        any = true;
        break;
      }
    }
    this.favored = any;
  }

  /**
   * 一键三连（V2.2.2）：长按点赞按钮触发 —— 点赞 + 投 1 枚币 + 收进默认收藏夹。
   *
   * 已确认不需要自定义：币数固定 1 枚、收藏夹固定「默认」（列表里找不到含「默认」的
   * 名称时退回第一个收藏夹）。已经做过的项会跳过，不会重复投币 / 重复收藏，
   * 最后按「已点赞、投币；收藏已做过」这种口吻回一条 toast。
   */
  private async tripleAction(): Promise<void> {
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再一键三连');
      return;
    }
    const aid: number = this.detail.aid;
    if (aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    if (this.tripleBusy || this.likeBusy) {
      return;
    }
    this.tripleBusy = true;
    this.toast('正在一键三连…');
    const done: Array<string> = [];
    const skipped: Array<string> = [];
    try {
      // 1) 点赞
      if (this.liked) {
        skipped.push('点赞');
      } else {
        await InteractiveService.setLike(aid, true);
        this.liked = true;
        this.likeCount += 1;
        this.syncLikeText();
        RecommendProfile.boostTags(this.tagList);
        done.push('点赞');
      }
      // 2) 投币：默认 1 枚；已经投满 2 枚就跳过
      if (this.coinGiven >= 2) {
        skipped.push('投币');
      } else {
        await InteractiveService.addCoin(aid, 1, false, this.detail.authorMid);
        this.coined = true;
        this.coinGiven = Math.min(2, this.coinGiven + 1);
        this.syncCoinText(1);
        done.push('投币');
      }
      // 3) 收藏进默认收藏夹
      if (this.favored) {
        skipped.push('收藏');
      } else {
        const folders: Array<FavFolder> = await LibraryService.foldersOf(aid);
        if (folders.length === 0) {
          skipped.push('收藏（没有可用收藏夹）');
        } else {
          let target: FavFolder = folders[0];
          for (let i = 0; i < folders.length; i++) {
            if (folders[i].title.indexOf('默认') >= 0) {
              target = folders[i];
              break;
            }
          }
          await LibraryService.favDeal(aid, target.id, 0);
          target.contains = true;
          target.count = target.count + 1;
          this.favFolders = folders;
          this.syncFavored();
          done.push('收藏');
        }
      }
      const parts: Array<string> = [];
      if (done.length > 0) {
        parts.push(`已${done.join('、')}`);
      }
      if (skipped.length > 0) {
        parts.push(`${skipped.join('、')}已做过`);
      }
      this.toast(parts.length > 0 ? parts.join('；') : '三项都已经做过了');
    } catch (err) {
      const message: string = err instanceof Error ? err.message : '一键三连失败';
      this.toast(done.length > 0 ? `已完成${done.join('、')}，${message}` : message);
    } finally {
      this.tripleBusy = false;
    }
  }

  /** 加入稍后再看（在「我的 - 稍后再看」里查看） */
  private async addToWatchLater(): Promise<void> {
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再加入稍后再看');
      return;
    }
    if (this.detail.aid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    try {
      await LibraryService.addToView(this.detail.aid);
      this.toast('已加入稍后再看');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '加入稍后再看失败');
    }
  }

  /**
   * 写一条本机观看记录。
   * 本站播放不给 b 站发心跳，服务端历史里不会有本站的播放，
   * 所以「我的 - 观看历史」里能立刻看到刚看的这条，靠的就是它。
   */
  private recordHistory(seconds: number): void {
    if (this.detail.bvid.length === 0 || seconds <= 0) {
      return;
    }
    HistoryStore.record(this.context(), this.detail, seconds).catch(() => {
      // 本机记录失败不影响播放
    });
  }

  // ---------------- 弹幕 ----------------

  private startDanmakuLoop(): void {
    if (this.danmakuTimer !== -1) {
      return;
    }
    this.danmakuTimer = setInterval(() => {
      this.drawDanmakuFrame();
    }, DANMAKU_FRAME_MS);
  }

  private stopDanmakuLoop(): void {
    if (this.danmakuTimer === -1) {
      return;
    }
    clearInterval(this.danmakuTimer);
    this.danmakuTimer = -1;
  }

  /** 当前生效的播放倍率：弹幕位移必须按同一速率外推，否则长按加速时弹幕会被进度回调反复拽跳 */
  private danmakuPlaybackRate(): number {
    const rate: number = this.player.getSpeed();
    return rate > 0 ? rate : 1;
  }

  /** 把弹幕时钟按当前倍率结算到此刻，再作为新的锚点（切换倍速前后各调一次，保持位置连续） */
  private danmakuAnchor(): void {
    this.danmakuClockPos = this.danmakuNow();
    this.danmakuClockAt = Date.now();
  }

  /** 弹幕时钟：播放中按墙钟 × 当前倍率外推，暂停时停住；拖动进度条由界面直接改锚点 */
  private danmakuNow(): number {
    const rate: number = this.danmakuPlaybackRate();
    const base: number = this.danmakuClockPlaying
      ? this.danmakuClockPos + Math.max(0, Date.now() - this.danmakuClockAt) * rate
      : this.danmakuClockPos;
    if (this.durationMs > 0) {
      return Math.min(base, this.durationMs);
    }
    return base;
  }

  private danmakuSetClock(positionMs: number): void {
    this.danmakuClockPos = Math.max(0, positionMs);
    this.danmakuClockAt = Date.now();
  }

  /** 换视频 / 离页：弹幕列表、轨道、时钟一起清掉，避免上一条的弹幕串到新视频上 */
  private resetDanmaku(): void {
    this.danmakuToken += 1;
    this.danmakuList = [];
    this.danmakuActive = [];
    this.danmakuEmit = 0;
    this.danmakuCid = 0;
    this.danmakuLanes = [];
    this.danmakuLastPos = -1;
    this.danmakuWasOn = this.prefs.danmakuOn;
    this.danmakuSetClock(0);
    this.danmakuClockPlaying = false;
  }

  /**
   * 拉当前视频的弹幕。
   * token 用于丢弃过期响应：竖屏连播快速上滑时，上一条的弹幕不能落到新视频上。
   */
  private async loadDanmaku(): Promise<void> {
    const cid: number = this.videoParam.cid;
    const token: number = this.danmakuToken + 1;
    this.danmakuToken = token;
    this.danmakuList = [];
    this.danmakuActive = [];
    this.danmakuEmit = 0;
    this.danmakuLanes = [];
    this.danmakuLastPos = -1;
    this.danmakuCid = cid;
    if (cid <= 0 || !this.prefs.danmakuOn) {
      return;
    }
    try {
      const list: Array<DanmakuItem> = await DanmakuService.list(cid);
      if (token !== this.danmakuToken) {
        return;
      }
      this.danmakuList = list;
      // 列表回来时进度可能已经走了几秒：游标直接对齐当前位置，不要把开头几百条一次性倒出来
      this.danmakuEmit = this.danmakuLowerBound(this.danmakuNow());
      this.danmakuLastPos = this.danmakuNow();
    } catch (err) {
      console.warn(`MuLiVideo danmaku load failed: ${String(err)}`);
    }
  }

  /** 二分找第一条「时间严格大于 timeMs」的弹幕下标 */
  /**
   * CC 字幕（P0-3）：按当前视频拉字幕轨并取第一条可用字幕。
   * 优先中文人工轨，其次非 AI 轨，最后才用 AI 轨；任何失败都静默。
   */
  private async loadSubtitles(): Promise<void> {
    this.subtitleRequestKey = '';
    this.subtitleItems = [];
    this.subtitleText = '';
    const cid: number = this.videoParam.cid;
    // V2.2.6（需求 5.3）：字幕总开关在「我的-设置-辅助功能-字幕配置」，默认关；
    // 未开启总开关时不加载字幕轨，避免无谓的网络请求。
    const subtitleEnabled: boolean = AppStorage.get<boolean>(AppPrefs.KEY_SUBTITLE_ENABLED) ?? false;
    if (!this.prefs.subtitleOn || !subtitleEnabled || cid <= 0) {
      return;
    }
    const key: string = `${this.videoParam.bvid}#${cid}`;
    this.subtitleRequestKey = key;
    try {
      const tracks: Array<SubtitleTrack> = await VideoService.subtitles(this.videoParam.bvid, cid, this.videoParam.aid);
      if (this.subtitleRequestKey !== key) {
        return;
      }
      const track: SubtitleTrack | null = VideoPage.pickSubtitleTrack(tracks);
      if (track === null) {
        return;
      }
      const items: Array<SubtitleItem> = await VideoService.subtitleItems(track);
      if (this.subtitleRequestKey !== key) {
        return;
      }
      this.subtitleItems = items;
      this.syncSubtitle(this.positionRawMs);
    } catch (err) {
      console.warn(`MuLiVideo subtitle load failed: ${String(err)}`);
    }
  }

  /** 选一条字幕轨：中文人工 > 非 AI > 中文 AI > 任意 */
  private static pickSubtitleTrack(tracks: Array<SubtitleTrack>): SubtitleTrack | null {
    if (tracks.length === 0) {
      return null;
    }
    let nonAi: SubtitleTrack | null = null;
    let zhAi: SubtitleTrack | null = null;
    for (let i = 0; i < tracks.length; i++) {
      const track: SubtitleTrack = tracks[i];
      const lan: string = track.lan.toLowerCase();
      const zh: boolean = lan.indexOf('zh') === 0;
      if (!track.ai && zh) {
        return track;
      }
      if (!track.ai && nonAi === null) {
        nonAi = track;
      }
      if (track.ai && zh && zhAi === null) {
        zhAi = track;
      }
    }
    if (nonAi !== null) {
      return nonAi;
    }
    if (zhAi !== null) {
      return zhAi;
    }
    return tracks[0];
  }

  /** 让当前字幕句跟随播放进度；空字幕时只清一次状态，避免每个 tick 都触发重绘 */
  private syncSubtitle(positionMs: number): void {
    if (!this.prefs.subtitleOn || this.subtitleItems.length === 0) {
      if (this.subtitleText.length > 0) {
        this.subtitleText = '';
      }
      return;
    }
    const item: SubtitleItem | null = SubtitleParser.pick(this.subtitleItems, positionMs);
    const next: string = item === null ? '' : item.text;
    if (next !== this.subtitleText) {
      this.subtitleText = next;
    }
  }

  private danmakuLowerBound(timeMs: number): number {
    let low: number = 0;
    let high: number = this.danmakuList.length;
    while (low < high) {
      const mid: number = (low + high) >> 1;
      if (this.danmakuList[mid].timeMs <= timeMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /**
   * 把时间轴走到 now 的弹幕放进轨道。
   * 识别「大跨度跳转」（拖进度 / 切集）：超过 1.2s 回退或 2.5s 前进就重建游标并清空屏幕。
   */
  private pumpDanmaku(now: number): void {
    if (this.danmakuList.length === 0) {
      return;
    }
    if (this.danmakuLastPos >= 0 &&
      (now < this.danmakuLastPos - 1200 || now > this.danmakuLastPos + 2500)) {
      this.danmakuEmit = this.danmakuLowerBound(now);
      this.danmakuActive = [];
      this.danmakuLanes = [];
    }
    this.danmakuLastPos = now;
    while (this.danmakuEmit < this.danmakuList.length) {
      const item: DanmakuItem = this.danmakuList[this.danmakuEmit];
      if (item.timeMs > now) {
        break;
      }
      this.danmakuEmit += 1;
      this.spawnDanmaku(item, now);
    }
  }

  /** 弹幕可绘制的顶部安全边（V2.2.3 补充）：显示区域一律从视频区顶部 0 向下延伸，不再让位状态栏 */
  private danmakuTopPad(): number {
    return 0;
  }

  /**
   * 画布坐标是 vp，但 `ctx.font` 的 px 是物理像素（实测 26px 只画出 7vp 高），
   * 所以字号要乘屏幕密度；measureText 返回的也是物理像素，量到宽度后要除回去。
   */
  private danmakuPixelRatio(): number {
    if (this.danmakuRatio > 0) {
      return this.danmakuRatio;
    }
    try {
      this.danmakuRatio = this.getUIContext().vp2px(1);
    } catch (err) {
      this.danmakuRatio = 3;
    }
    if (!(this.danmakuRatio > 0)) {
      this.danmakuRatio = 3;
    }
    return this.danmakuRatio;
  }

  /**
   * 算出当前显示区域对应的轨道几何（spawn 与逐帧绘制共用同一套，避免两处算出来的行高不一致）。
   *
   * 关键改动：轨道数按区域高度**均分**（round 而不是 floor），
   * 这样 25% 这种小区域也能分出 2~3 条轨道，弹幕铺满整段区域；
   * 轨道高 = 区域高 / 轨道数，所以「轨道数 × 轨道高」正好等于用户选的显示区域高度。
   */
  private danmakuLayout(): DanmakuLayout {
    const size: number = this.prefs.danmakuSize > 0 ? this.prefs.danmakuSize : PlayerPrefs.DANMAKU_SIZE_DEFAULT;
    // 单条弹幕的行高下限：字号 × 1.6（含上下留白），太小会上下贴字
    const baseLane: number = Math.max(18, Math.round(size * 1.6));
    let ratio: number = this.prefs.danmakuArea;
    if (!(ratio > 0)) {
      ratio = 1;
    }
    if (ratio > 1) {
      ratio = 1;
    }
    const topPad: number = this.danmakuTopPad();
    const usable: number = Math.max(baseLane, this.danmakuHeight - topPad);
    // 至少留一条轨道的高度：25% 在矮画面上也不至于算出 0 条
    const band: number = Math.max(baseLane, usable * ratio);
    let lanes: number = Math.round(band / baseLane);
    if (lanes < 1) {
      lanes = 1;
    }
    const layout: DanmakuLayout = new DanmakuLayout();
    layout.top = topPad;
    layout.height = band;
    layout.lanes = lanes;
    layout.laneHeight = band / lanes;
    // 诊断用（V2.1.7）：几何只在变化时打一行，便于对照「选了 25% 实际掉到 75%」
    const sig: string = `${size}|${ratio}|${topPad}|${this.danmakuHeight}|${band}|${lanes}`;
    if (sig !== this.danmakuLogSig) {
      this.danmakuLogSig = sig;
      console.info(`MuLiDanmaku layout size=${size} ratio=${ratio} topPad=${topPad} w=${this.danmakuWidth} h=${this.danmakuHeight} band=${band} lanes=${lanes} laneH=${layout.laneHeight} fs=${this.fullscreen} pm=${this.portraitMode}`);
    }
    return layout;
  }

  /**
   * 按轨道分配位置；轨道全被占就丢弃这一条（弹幕海的正常处理方式）。
   * V2.2.6（需求 4.2）海量模式：参考 Pilink 的 `danmakuMassive`——轨道全满时不再丢弃，
   * 直接复用最早空出的轨道重叠显示（上屏条数上限同步放宽一倍）。
   */
  private spawnDanmaku(item: DanmakuItem, now: number): void {
    const massive: boolean = this.prefs.danmakuMassive;
    const ceiling: number = massive ? DANMAKU_MAX_ACTIVE_CEILING * 2 : DANMAKU_MAX_ACTIVE_CEILING;
    if (this.danmakuActive.length >= ceiling) {
      return;
    }
    if (this.danmakuWidth <= 1 || this.danmakuHeight <= 1) {
      return;
    }
    // 弹幕过滤词：命中任一词的弹幕直接不上屏
    if (PlayerPrefs.hitKeyword(item.text, PlayerPrefs.keywords(this.prefs.filterDanmaku))) {
      return;
    }
    const size: number = this.prefs.danmakuSize > 0 ? this.prefs.danmakuSize : PlayerPrefs.DANMAKU_SIZE_DEFAULT;
    const layout: DanmakuLayout = this.danmakuLayout();
    const lanes: number = layout.lanes;
    this.ensureDanmakuLanes(lanes);
    const fixed: boolean = item.mode === 4 || item.mode === 5;
    const pixelRatio: number = this.danmakuPixelRatio();
    this.danmakuCtx.font = `${Math.round(size * pixelRatio)}px sans-serif`;
    const width: number = Math.max(16, this.danmakuCtx.measureText(item.text).width / pixelRatio);
    let lane: number = -1;
    if (fixed && item.mode === 4) {
      for (let i = lanes - 1; i >= 0; i--) {
        if (this.danmakuLanes[i].freeAt <= now) {
          lane = i;
          break;
        }
      }
    } else {
      for (let i = 0; i < lanes; i++) {
        if (this.danmakuLanes[i].freeAt <= now) {
          lane = i;
          break;
        }
      }
    }
    // V2.2.3 补充：所有轨道都被占时，挑最早空出来的一条；只差一点（≤260ms）
    // 就直接复用，避免密集片段里大量弹幕被白白丢掉（官方弹幕海也允许轻微重叠）
    // V2.2.6（需求 4.2）海量模式：不做 260ms 限制，最早空出的轨道直接重叠
    if (lane < 0) {
      let bestLane: number = -1;
      let bestFreeAt: number = massive ? Number.MAX_VALUE : now + DANMAKU_REUSE_WINDOW_MS + 1;
      for (let i = 0; i < lanes; i++) {
        if (this.danmakuLanes[i].freeAt < bestFreeAt) {
          bestFreeAt = this.danmakuLanes[i].freeAt;
          bestLane = i;
        }
      }
      if (bestLane >= 0) {
        lane = bestLane;
      }
    }
    if (lane < 0) {
      return;
    }
    const speed: number = this.prefs.danmakuSpeed > 0 ? this.prefs.danmakuSpeed : 1;
    const duration: number = fixed ? DANMAKU_FIXED_MS : Math.round(DANMAKU_TRAVEL_MS / speed);
    const bullet: ActiveDanmaku = new ActiveDanmaku();
    bullet.text = item.text;
    bullet.color = item.color;
    bullet.lane = lane;
    bullet.fromBottom = fixed && item.mode === 4;
    bullet.fixed = fixed;
    bullet.bornMs = now;
    bullet.durationMs = duration;
    bullet.width = width;
    this.danmakuActive.push(bullet);
    // 轨道什么时候能再塞一条：滚动弹幕等到它整条进入画面（再留一点间距），固定弹幕等它整段停留结束
    const hold: number = fixed
      ? duration + 400
      : Math.round(duration * width / Math.max(1, this.danmakuWidth + width)) + 140;
    this.danmakuLanes[lane].freeAt = now + hold;
  }

  private ensureDanmakuLanes(lanes: number): void {
    if (this.danmakuLanes.length === lanes) {
      return;
    }
    const next: Array<DanmakuLane> = [];
    for (let i = 0; i < lanes; i++) {
      next.push(i < this.danmakuLanes.length ? this.danmakuLanes[i] : new DanmakuLane());
    }
    this.danmakuLanes = next;
  }

  /**
   * 每帧重绘。
   *
   * 用一块 Canvas 而不是几十个 Text 组件：位置全部按视频时间轴算，
   * 暂停、拖动、切集都能精确对上；30fps 重绘一次也比频繁增删组件便宜。
   */
  private drawDanmakuFrame(): void {
    if (!this.danmakuReady || this.danmakuWidth <= 1 || this.danmakuHeight <= 1) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.danmakuCtx;
    /**
     * 帧签名：暂停、弹幕关闭、画布尺寸没变的时候不重复重绘（V2.1.8）。
     *
     * 弹幕位置是按时间轴算的，暂停之后连续两帧的画面完全一样，此前仍然每 33ms 整块
     * clearRect + 逐条 fillText。手机 SoC 上这块开销跟播放解码抢同一个线程，
     * 播得越久越明显（用户反馈的「弹幕卡滞、画面发钝」）。签名相同就直接跳过。
     */
    const frameKey: string = `${this.prefs.danmakuOn ? 1 : 0}|${Math.round(this.danmakuNow())}|` +
      `${this.danmakuActive.length}|${this.danmakuWidth}x${this.danmakuHeight}|` +
      `${this.prefs.danmakuSize}|${this.prefs.danmakuWeight}|${this.prefs.danmakuOpacity}|${this.prefs.danmakuArea}`;
    if (frameKey === this.danmakuFrameKey) {
      return;
    }
    this.danmakuFrameKey = frameKey;
    /**
     * 画布上下文按 PX 单位构造（见 danmakuCtx 声明，V2.1.9）。
     *
     * CanvasRenderingContext2D 默认单位是 vp，而这里整套几何（清屏、x/y、measureText）都按
     * 物理像素算；单位不对齐时 y 会被放大一个屏幕密度，弹幕带就整体往画面下方坠——
     * 用户看到的就是「选 25%，弹幕却出现在 75% 那条线上」。显式指定 PX 之后三者同一坐标系。
     */
    // onAreaChange 报的是 vp，这里统一换算成 px：clearRect、x/y、measureText 都在同一坐标系。
    const ratio: number = this.danmakuPixelRatio();
    const canvasW: number = this.danmakuWidth * ratio;
    const canvasH: number = this.danmakuHeight * ratio;
    ctx.clearRect(0, 0, canvasW, canvasH);
    const now: number = this.danmakuNow();
    if (!this.prefs.danmakuOn) {
      if (this.danmakuWasOn) {
        this.danmakuWasOn = false;
        this.danmakuActive = [];
        this.danmakuLanes = [];
      }
      this.danmakuLastPos = now;
      return;
    }
    if (!this.danmakuWasOn) {
      this.danmakuWasOn = true;
      this.danmakuEmit = this.danmakuLowerBound(now);
      this.danmakuLastPos = now;
      if (this.danmakuList.length === 0 && this.danmakuCid > 0) {
        this.loadDanmaku();
      }
    }
    this.pumpDanmaku(now);
    if (this.danmakuActive.length === 0) {
      return;
    }
    const size: number = this.prefs.danmakuSize > 0 ? this.prefs.danmakuSize : PlayerPrefs.DANMAKU_SIZE_DEFAULT;
    // 轨道几何与 spawn 共用同一套算法：显示区域均分后行高、轨道数一起变，不再两处各算一遍
    const layout: DanmakuLayout = this.danmakuLayout();
    const laneHeight: number = layout.laneHeight;
    const opacity: number = this.prefs.danmakuOpacity > 0 ? this.prefs.danmakuOpacity : 1;
    // ratio / canvasW / canvasH 已在上面按 px 换算好，这里别重复声明。
    ctx.font = `${Math.round(size * ratio)}px sans-serif`;
    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    // V2.2.6（需求 4.1）：弹幕粗细。Canvas 的 font 字重支持不稳定，改用同色描边加粗：
    // 与填充同色、lineJoin 圆角，不会出现此前「描边逐帧抖动」的脏边。
    const weight: number = this.prefs.danmakuWeight > 0 ? this.prefs.danmakuWeight : 0;
    const strokeWidth: number = weight * ratio;
    if (strokeWidth > 0) {
      ctx.lineJoin = 'round';
      ctx.lineCap = 'round';
      ctx.lineWidth = strokeWidth;
    }
    /**
     * 不再给弹幕文字描边（V2.1.6）。
     *
     * 之前每帧都先 strokeText（1.2~2.6px 半透明黑边）再 fillText，本意是「浅色弹幕压在亮画面上也看得清」，
     * 实际在 30fps 逐帧重绘下，描边和填充的亚像素位置每帧都会挪一点：
     * 看起来就是字发虚、带一圈脏阴影，笔画密的地方还会裂成一条条细纹。
     * 现在的做法是只填一遍字，靠下面的 textShadow 做一次性轻微投影（只画一遍，不会抖）。
     */
    const alive: Array<ActiveDanmaku> = [];
    for (let i = 0; i < this.danmakuActive.length; i++) {
      const bullet: ActiveDanmaku = this.danmakuActive[i];
      if (bullet.durationMs <= 0) {
        continue;
      }
      const progress: number = (now - bullet.bornMs) / bullet.durationMs;
      if (progress >= 1 || progress < -0.5) {
        continue;
      }
      const p: number = Math.max(0, Math.min(1, progress));
      /**
       * 滚动弹幕的横坐标：从右侧完整划进、最后一个字平缓划过最左侧后整条出画。
       *
       * 坐标一律用 px（上面已换算）。此前把 vp 宽度直接当 px 用，弹幕只走了画布左侧
       * 约 1/密度那段就到边界、被 progress>=1 丢掉，看着像「飘到左边一半自己消失」。
       * 现在 x 从 canvasW（右边界外）匀速走到 -(bullet.width*ratio)（整条出左边界），
       * 最后一个字是慢慢划出去的，不做逐字渐隐。
       */
      const textW: number = bullet.width * ratio;
      const x: number = bullet.fixed ? 0 : canvasW - (canvasW + textW) * p;
      /**
       * 轨道号要夹在本次布局的轨道数内（V2.1.6）。
       *
       * 横竖屏切换 / 改显示区域后 lanes 会变少，而屏幕上还在飞的那些弹幕带的是旧轨道号；
       * 不夹的话它们会按旧行高画到区域之外（最典型的是落到 75% 那条线上），
       * 看上去就像「选了 25% 却只有一条线在显示」。
       */
      const lane: number = Math.max(0, Math.min(bullet.lane, layout.lanes - 1));
      /**
       * 所有弹幕（滚动 / 顶部固定 / 底部固定）都画在**用户选定的显示区域内**（V2.1.7）。
       *
       * 此前底部固定弹幕按整块画布底边定位（`canvasH - (lane+1)*laneHeight`），选了 25% 之后
       * 它们就落在画布底部：第一条正好是 `canvasH - band` —— 看起来就是「选了 25%，弹幕却出现在
       * 75% 那条线上」。底部固定弹幕的轨道号本来就是从轨道数组尾部往前分（见 spawnDanmaku），
       * 所以直接按区域顶边 + 轨道号排下来，落到区域最下面几行即可。
       */
      const y: number = (layout.top + lane * laneHeight) * ratio + 3 * ratio;
      // 顶部 / 底部固定弹幕停留到尾巴时整条淡出（它不出画，不淡会「啪」地消失）
      let fade: number = 1;
      if (bullet.fixed && p > 0.82) {
        fade = Math.max(0, (1 - p) / 0.18);
      }
      ctx.globalAlpha = Math.max(0, Math.min(1, opacity * fade));
      // V2.2.6（需求 4.1）：弹幕粗细用「与填充同色的圆角描边 + 填充」实现。
      // 此前只算了 strokeWidth 却没有真正调用 strokeText，所以切换粗细档位毫无变化。
      if (bullet.fixed) {
        // 固定弹幕必须真居中：按文本中心对齐画布中线，不再依赖「画布宽 - 量出的文本宽」的估算
        // （之前偏右就是因为宽度估算与实际绘制宽度有差，误差全跑到了右边）
        ctx.textAlign = 'center';
        const centerX: number = canvasW / 2;
        ctx.fillStyle = bullet.color;
        if (strokeWidth > 0) {
          ctx.strokeStyle = bullet.color;
          ctx.strokeText(bullet.text, centerX, y);
        }
        ctx.fillText(bullet.text, centerX, y);
        ctx.textAlign = 'left';
      } else {
        ctx.fillStyle = bullet.color;
        if (strokeWidth > 0) {
          ctx.strokeStyle = bullet.color;
          ctx.strokeText(bullet.text, x, y);
        }
        ctx.fillText(bullet.text, x, y);
      }
      alive.push(bullet);
    }
    this.danmakuActive = alive;
    ctx.globalAlpha = 1;
  }

  /** 总开关（工具行 / 竖屏操作行 / 设置面板三处共用） */
  private toggleDanmaku(): void {
    this.prefs.danmakuOn = !this.prefs.danmakuOn;
    this.prefs.save(this.context(), 'danmakuOn', this.prefs.danmakuOn);
    if (this.prefs.danmakuOn && this.danmakuList.length === 0) {
      this.loadDanmaku();
    }
    this.toast(this.prefs.danmakuOn ? '弹幕已开启' : '弹幕已关闭');
  }

  private openDanmakuComposer(): void {
    if (!BiliCookie.isLogin()) {
      this.toast('请先登录后再发弹幕');
      return;
    }
    if (this.detail.cid <= 0) {
      this.toast('视频信息还没就绪');
      return;
    }
    this.danmakuDraft = '';
    // 发弹幕时自动暂停：输入 / 选表情期间画面不动，方便对时间点；发送或关闭后自动续播
    this.danmakuResume = this.playing;
    if (this.danmakuResume) {
      this.player.pause();
    }
    this.danmakuComposerVisible = true;
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(DANMAKU_INPUT_ID);
      } catch (err) {
        // 申请不到焦点也能手点输入框
      }
    }, 120);
  }

  private closeDanmakuComposer(): void {
    this.danmakuComposerVisible = false;
    this.danmakuDraft = '';
    this.resumeAfterDanmaku();
  }

  /** 关掉弹幕浮层后接着播（原本就是暂停态的不动） */
  private resumeAfterDanmaku(): void {
    if (!this.danmakuResume) {
      return;
    }
    this.danmakuResume = false;
    this.player.play();
  }

  private async sendDanmaku(): Promise<void> {
    const text: string = this.danmakuDraft.trim();
    if (text.length === 0) {
      this.toast('说点什么吧');
      return;
    }
    if (this.danmakuSending) {
      return;
    }
    this.danmakuSending = true;
    try {
      const now: number = this.danmakuNow();
      await DanmakuService.send(this.detail.cid, this.detail.bvid, text, now);
      // 自己发的弹幕立刻上屏（b 站同款体验），不必等服务端回刷
      this.spawnDanmaku(new DanmakuItem(now, 1, '#FFFFFF', text), now);
      this.closeDanmakuComposer();
      this.toast('弹幕已发送');
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '弹幕发送失败');
    } finally {
      this.danmakuSending = false;
    }
  }

  // ---------------- 评论 ----------------

  /** 换视频时清空评论，回到第一页 */
  private resetComments(): void {
    this.comments = [];
    this.commentPinned = [];
    this.commentCursor = '';
    this.commentEnd = false;
    this.commentLoaded = false;
    this.commentTotal = 0;
    this.commentsError = '';
    this.collapseSub();
    this.closeComposer();
  }

  // ---------------- 评论长按操作 ----------------

  /** 长按某条评论：弹出底部操作面板（复制评论 / 分享评论 / 举报评论 / 删隐评论） */
  private openCommentSheet(item: VideoComment, isSub: boolean): void {
    this.sheetComment = item;
    this.sheetCommentIsSub = isSub;
    this.openSheet(SHEET_COMMENT);
  }

  /** 自己的评论是「删除评论」，别人的是「删隐评论」（只对自己隐藏，本地记名单） */
  private sheetDeleteLabel(): string {
    return this.isMyComment() ? '删除评论' : '删隐评论';
  }

  private isMyComment(): boolean {
    const myMid: number = BiliCookie.mid();
    return myMid > 0 && this.sheetComment.mid === myMid;
  }

  /** 复制评论正文（表情在 clipboard 里就是原始 `[doge]` 标记，和 b 站一致） */
  private async copyComment(): Promise<void> {
    const text: string = this.sheetComment.message;
    if (text.length === 0) {
      this.toast('这条评论没有正文');
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('已复制');
    } catch (err) {
      console.warn(`MuLiVideo copy failed: ${String(err)}`);
      this.toast('复制失败');
    }
  }

  /** V2.1.9：打开自由复制面板，正文可选中，用户自己决定复制范围 */
  private openFreeCopyComment(): void {
    if (this.sheetComment.message.length === 0) {
      this.toast('这条评论没有正文');
      return;
    }
    this.openSheet(SHEET_COPY_COMMENT);
  }

  // ---------------- 评论配图预览（V2.1.8） ----------------

  /** 点开某条评论里的某张图：整组图一起传给预览层，支持左右滑 */
  private openPictureViewer(item: VideoComment, index: number): void {
    if (item.pictures.length === 0) {
      return;
    }
    const list: Array<CommentPicture> = [];
    for (let i = 0; i < item.pictures.length; i++) {
      list.push(item.pictures[i]);
    }
    this.viewerImages = list;
    this.viewerIndex = Math.max(0, Math.min(index, list.length - 1));
    this.viewerVisible = true;
  }

  private closePictureViewer(): void {
    this.viewerVisible = false;
  }

  /**
   * 点赞 / 取消点赞评论（顶层与楼中楼共用）。
   *
   * 先本地翻状态再发请求：点赞是个高频轻动作，等一个来回才变色会像「点了没反应」；
   * 失败再原样回滚，并把服务端的原因提示出来。
   */
  private async toggleCommentLike(item: VideoComment, isSub: boolean): Promise<void> {
    if (!AuthService.isLogin()) {
      this.toast('登录后才能点赞');
      return;
    }
    const next: boolean = !item.liked;
    item.liked = next;
    item.like = Math.max(0, item.like + (next ? 1 : -1));
    this.commentLikeTick = this.commentLikeTick + 1;
    if (isSub) {
      this.subComments = this.subComments.slice();
      // 楼中楼列表挂在带参 @Builder 里，只改 subComments 不一定能重建那一层；
      // 顺带换掉 comments 的引用，让顶层的 ForEach 重新生成行，子回复才会跟着刷新。
      this.comments = this.comments.slice();
    } else {
      this.comments = this.comments.slice();
    }
    try {
      await CommentService.like(this.detail.aid, item.rpid, next);
    } catch (err) {
      item.liked = !next;
      item.like = Math.max(0, item.like + (next ? -1 : 1));
      this.commentLikeTick = this.commentLikeTick + 1;
      if (isSub) {
        this.subComments = this.subComments.slice();
        this.comments = this.comments.slice();
      } else {
        this.comments = this.comments.slice();
      }
      this.toast(err instanceof Error ? err.message : '点赞失败');
    }
  }

  /** 分享一条评论：文案 + 视频链接，和 b 站网页端「分享评论」的形态一致 */
  private async shareComment(): Promise<void> {
    const item: VideoComment = this.sheetComment;
    if (item.message.length === 0 && item.rpid.length === 0) {
      this.toast('这条评论没有可分享的内容');
      return;
    }
    try {
      const title: string = this.detail.title.length > 0 ? this.detail.title : '沐哩视频';
      const link: string = this.detail.bvid.length > 0
        ? `https://www.bilibili.com/video/${this.detail.bvid}` : '';
      const content: string = `${item.name}：${item.message}${link.length > 0 ? ` ${link}` : ''}`;
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: title,
        content: content
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`MuLiVideo share comment failed: ${String(err)}`);
      this.toast('分享未完成');
    }
  }

  // ---------------- 评论配图发送（V2.1.8） ----------------

  /** 从相册选图（最多补到 9 张），选完立即逐张上传；上传期间发送按钮会挡一下 */
  private async pickComposerPictures(): Promise<void> {
    if (!AuthService.isLogin()) {
      this.toast('登录后才能发表带图评论');
      return;
    }
    const remain: number = COMMENT_PICTURE_MAX - this.composerPics.length;
    if (remain <= 0) {
      this.toast(`最多只能发 ${COMMENT_PICTURE_MAX} 张图`);
      return;
    }
    try {
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = remain;
      const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const result: photoAccessHelper.PhotoSelectResult = await picker.select(options);
      if (result.photoUris.length === 0) {
        return;
      }
      const added: Array<ComposerPicture> = [];
      for (let i = 0; i < result.photoUris.length; i++) {
        const pic: ComposerPicture = new ComposerPicture();
        pic.uri = result.photoUris[i];
        pic.uploading = true;
        added.push(pic);
      }
      this.composerPics = this.composerPics.concat(added);
      for (let i = 0; i < added.length; i++) {
        this.uploadComposerPicture(added[i]);
      }
    } catch (err) {
      console.warn(`MuLiVideo pick pictures failed: ${String(err)}`);
      this.toast('选图未完成');
    }
  }

  /** 单张图上传：结果写回同一个对象，再整体重赋数组触发刷新 */
  private async uploadComposerPicture(pic: ComposerPicture): Promise<void> {
    try {
      const uploaded: CommentPicture = await CommentImageService.upload(pic.uri);
      pic.url = uploaded.url;
      pic.width = uploaded.width;
      pic.height = uploaded.height;
      pic.uploading = false;
      pic.failed = false;
    } catch (err) {
      pic.uploading = false;
      pic.failed = true;
      const message: string = err instanceof Error ? err.message : '图片上传失败';
      this.toast(message);
    } finally {
      this.composerPics = this.composerPics.slice();
    }
  }

  /** 移除一张待发送的图（上传中的也允许移除，只是结果不再采用） */
  private removeComposerPicture(index: number): void {
    if (index < 0 || index >= this.composerPics.length) {
      return;
    }
    const kept: Array<ComposerPicture> = [];
    for (let i = 0; i < this.composerPics.length; i++) {
      if (i !== index) {
        kept.push(this.composerPics[i]);
      }
    }
    this.composerPics = kept;
  }

  /** 待发送的图里还有没有在传 / 传失败的（挡住发送并给一句人话） */
  private composerPicturesBlocked(): boolean {
    for (let i = 0; i < this.composerPics.length; i++) {
      if (this.composerPics[i].uploading) {
        this.toast('图片还在上传，稍等一下');
        return true;
      }
      if (this.composerPics[i].failed || this.composerPics[i].url.length === 0) {
        this.toast('有图片没传上去，先删掉它再发');
        return true;
      }
    }
    return false;
  }

  /** 把已上传的图整理成发送用的列表 */
  private composerPicturePayload(): Array<CommentPicture> {
    const out: Array<CommentPicture> = [];
    for (let i = 0; i < this.composerPics.length; i++) {
      const pic: ComposerPicture = this.composerPics[i];
      if (pic.url.length === 0) {
        continue;
      }
      const item: CommentPicture = new CommentPicture();
      item.url = pic.url;
      item.width = pic.width;
      item.height = pic.height;
      out.push(item);
    }
    return out;
  }

  /** 删除自己的评论 / 把别人的评论删隐（仅自己不可见） */
  private async deleteOrHideComment(): Promise<void> {
    const item: VideoComment = this.sheetComment;
    if (item.rpid.length === 0) {
      return;
    }
    if (this.isMyComment()) {
      try {
        await CommentService.remove(this.detail.aid, item.rpid);
        this.dropCommentLocally(item.rpid, this.sheetCommentIsSub);
        this.toast('已删除');
      } catch (err) {
        this.toast(err instanceof Error ? err.message : '删除失败');
      }
      return;
    }
    await HiddenCommentStore.hide(this.context(), item.rpid);
    this.dropCommentLocally(item.rpid, this.sheetCommentIsSub);
    this.toast('已删隐，仅自己不可见');
  }

  /** 过滤掉被「删隐」的评论（本地黑名单，只影响自己） */
  private filterHidden(items: Array<VideoComment>): Array<VideoComment> {
    const out: Array<VideoComment> = [];
    for (let i = 0; i < items.length; i++) {
      if (!HiddenCommentStore.isHidden(items[i].rpid)) {
        out.push(items[i]);
      }
    }
    return out;
  }

  /** 单条评论是否命中评论过滤（P1-7） */
  private commentBlocked(item: VideoComment): boolean {
    const tier: number = this.prefs.commentFilterTier;
    const words: Array<string> = CommentFilterService.splitWords(this.prefs.commentFilterWords);
    const names: Array<string> = CommentFilterService.splitWords(this.prefs.commentFilterNames);
    if (CommentFilterService.nameHit(item.name, tier, names)) {
      return true;
    }
    return CommentFilterService.textHit(item.message, tier, words);
  }

  /**
   * 评论过滤（P1-7）：主评论按楼层规则处理，楼中楼按单条处理。
   * subMode 0 只滤楼中楼（同步减少回复数）/ 1 任一子回复命中即隐藏整楼 / 2 不管楼中楼。
   */
  private filterComments(items: Array<VideoComment>, subList: boolean = false): Array<VideoComment> {
    if (!this.prefs.commentFilterOn) {
      return items;
    }
    if (subList) {
      return items.filter((c: VideoComment) => !this.commentBlocked(c));
    }
    const subMode: number = this.prefs.commentFilterSub;
    const out: Array<VideoComment> = [];
    for (let i = 0; i < items.length; i++) {
      const c: VideoComment = items[i];
      if (this.commentBlocked(c)) {
        continue;
      }
      if (subMode !== 2 && c.preview.length > 0) {
        const kept: Array<VideoComment> = c.preview.filter((p: VideoComment) => !this.commentBlocked(p));
        if (kept.length !== c.preview.length) {
          if (subMode === 1) {
            continue;
          }
          const removed: number = c.preview.length - kept.length;
          c.preview = kept;
          c.rcount = Math.max(0, c.rcount - removed);
        }
      }
      out.push(c);
    }
    return out;
  }

  /** 评论过滤设置变化：重新读偏好并清空评论缓存立即重载 */
  private onCommentFilterChanged(): void {
    PlayerPrefs.load(this.context()).then((loaded: PlayerPrefs) => {
      this.prefs = loaded;
      this.applyCommentFilterChanged();
    }).catch(() => {
      this.applyCommentFilterChanged();
    });
  }

  private applyCommentFilterChanged(): void {
    this.collapseSub();
    if (!this.commentLoaded) {
      return;
    }
    this.commentCursor = '';
    this.commentEnd = false;
    this.commentPinned = [];
    this.comments = [];
    this.commentTotal = 0;
    this.loadComments(true);
  }

  /** 播放器偏好变化（设置页改动）：重新读取偏好，后续起播 / 重载按新配置 */
  private onPlayerPrefsChanged(): void {
    PlayerPrefs.load(this.context()).then((loaded: PlayerPrefs) => {
      this.prefs = loaded;
    }).catch(() => {
    });
  }

  /** 从当前列表里摘掉一条（删除 / 删隐之后立刻生效，不必等刷新） */
  private dropCommentLocally(rpid: string, isSub: boolean): void {
    if (isSub) {
      this.subComments = this.subComments.filter((c: VideoComment) => c.rpid !== rpid);
      if (this.subTotal > 0) {
        this.subTotal -= 1;
      }
      return;
    }
    this.comments = this.comments.filter((c: VideoComment) => c.rpid !== rpid);
    if (this.commentTotal > 0) {
      this.commentTotal -= 1;
    }
    if (this.expandedRpid === rpid) {
      this.collapseSub();
    }
  }

  // ---------------- 楼中楼 ----------------

  /** 收起楼中楼 */
  private collapseSub(): void {
    this.expandedRpid = '';
    this.subRoot = '';
    this.subComments = [];
    this.subTotal = 0;
    this.subPage = 1;
    this.subEnd = true;
    this.subLoading = false;
  }

  /**
   * 展开 / 收起某条评论的楼中楼。
   * 展开时先用 reply/main 自带的预览顶上（避免空白等待），再拉第一页完整数据覆盖。
   */
  private toggleSub(item: VideoComment): void {
    if (this.expandedRpid === item.rpid) {
      this.collapseSub();
      return;
    }
    this.expandedRpid = item.rpid;
    this.subRoot = item.rpid;
    this.subPage = 1;
    this.subTotal = item.rcount;
    this.subEnd = false;
    this.subLoading = false;
    // 预览先上，接口回来再覆盖；预览里父级昵称同样需要解析
    const preview: Array<VideoComment> = item.preview.slice();
    CommentService.resolveReplyTargets(preview, item);
    const shown: Array<VideoComment> = this.filterComments(preview, true);
    if (this.prefs.commentFilterOn && shown.length !== preview.length) {
      this.subTotal = Math.max(0, this.subTotal - (preview.length - shown.length));
    }
    this.subComments = shown;
    this.loadSub(true);
  }

  /** 载入楼中楼：reset = true 回到第 1 页，否则续接下一页 */
  private async loadSub(reset: boolean): Promise<void> {
    if (this.subLoading || this.subRoot.length === 0) {
      return;
    }
    if (!reset && this.subEnd) {
      return;
    }
    const rootRpid: string = this.subRoot;
    const nextPage: number = reset ? 1 : this.subPage + 1;
    this.subLoading = true;
    try {
      const feed: SubReplyFeed = await CommentService.subList(this.detail.aid, rootRpid, nextPage);
      // 请求期间用户可能已切到别的楼层：丢弃过期响应
      if (this.subRoot !== rootRpid) {
        return;
      }
      const items: Array<VideoComment> = this.filterComments(this.filterHidden(
        CommentService.markUpper(feed.items, this.detail.authorMid)), true);
      // 父评论可能在上一条楼层或更后面，这里把本楼层已知的 rpid -> 昵称补全
      const root: VideoComment | undefined = this.comments.find((c: VideoComment) => c.rpid === rootRpid);
      if (root !== undefined) {
        CommentService.resolveReplyTargets(items, root);
      }
      if (reset) {
        this.subComments = items;
      } else {
        const merged: Array<VideoComment> = this.subComments.slice();
        for (let i = 0; i < items.length; i++) {
          merged.push(items[i]);
        }
        this.subComments = merged;
      }
      if (feed.total > 0) {
        this.subTotal = feed.total;
      }
      this.subPage = nextPage;
      this.subEnd = !feed.hasMore;
    } catch (err) {
      if (reset && this.subComments.length === 0) {
        this.toast(err instanceof Error ? err.message : '回复加载失败');
      }
      this.subEnd = true;
    } finally {
      this.subLoading = false;
    }
  }

  /** 刷新当前楼中楼（回复成功后用） */
  private refreshSub(): void {
    if (this.subRoot.length === 0) {
      return;
    }
    this.subPage = 1;
    this.subEnd = false;
    this.loadSub(true);
  }

  // ---------------- 评论输入 ----------------

  /** 打开输入浮层：target 为空 = 发顶层评论 */
  private openComposer(root: string, parent: string, target: string): void {
    this.composerRoot = root;
    this.composerParent = parent;
    this.composerTarget = target;
    this.composerText = '';
    this.composerPanel = '';
    this.mentionSearchVisible = false;
    this.mentionKeyword = '';
    this.mentionUsers = [];
    this.mentionTick++;
    this.composerVisible = true;
    // 卡片是这一帧才创建的，等挂载后把空 StyledString 灌进富文本编辑器再送焦点，键盘才会随之弹出
    setTimeout(() => {
      try {
        this.composerController.setStyledString(new StyledString(''));
        this.getUIContext().getFocusController().requestFocus(COMPOSER_INPUT_ID);
      } catch (err) {
        // 焦点申请失败不影响手动点输入框
      }
    }, 120);
  }

  private closeComposer(): void {
    this.composerVisible = false;
    this.composerText = '';
    this.composerTarget = '';
    this.composerRoot = '';
    this.composerParent = '';
    this.composerPanel = '';
    this.selStart = -1;
    this.selEnd = -1;
    this.mentionSearchVisible = false;
    this.mentionKeyword = '';
    this.mentionUsers = [];
    this.mentionTick++;
    // 配图跟着输入卡一起清：下次发评论不该继承上一次没发出去的图
    this.composerPics = [];
  }

  /** 打开 / 收起输入框下方的表情面板；打开面板时先收键盘，面板才不会和键盘抢位置 */
  private toggleComposerPanel(panel: string): void {
    if (this.composerPanel === panel) {
      this.composerPanel = '';
      return;
    }
    this.composerPanel = panel;
    if (panel === 'emoji') {
      // 每次打开表情面板都重新拉取完整表情包（不再只拉一次缓存）
      this.loadComposerEmotes(true);
    }
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch (err) {
      // 取不到焦点控制器时忽略，面板照样展示
    }
  }

  /**
   * 拉取表情面板数据（按表情包分组）。
   * force=true 时即使已有数据也重新请求（每次打开面板 / 点刷新）；
   * 请求失败时若已有旧数据则继续展示旧数据，不把已有表情清空。
   */
  private async loadComposerEmotes(force: boolean = false): Promise<void> {
    if (this.composerEmotesLoading) {
      return;
    }
    if (!force && this.composerPackages.length > 0) {
      return;
    }
    this.composerEmotesLoading = true;
    this.composerEmotesError = false;
    try {
      const list: Array<CommentEmotePackage> = await CommentService.emotePanel();
      if (list.length > 0) {
        this.composerPackages = list;
        if (this.composerPkgIndex >= list.length) {
          this.composerPkgIndex = 0;
        }
      } else if (this.composerPackages.length === 0) {
        this.composerEmotesError = true;
      }
    } catch (err) {
      if (this.composerPackages.length === 0) {
        this.composerEmotesError = true;
      }
    } finally {
      this.composerEmotesLoading = false;
    }
  }

  /** 当前选中的表情包（下标越界时退回第一个） */
  private currentEmotePackage(): CommentEmotePackage | null {
    if (this.composerPackages.length === 0) {
      return null;
    }
    const idx: number = this.composerPkgIndex >= 0 && this.composerPkgIndex < this.composerPackages.length
      ? this.composerPkgIndex : 0;
    return this.composerPackages[idx];
  }

  /** 按光标位置插入片段（表情），没有光标就追加到末尾 */
  private insertChunk(chunk: string): void {
    const text: string = this.composerText;
    const hasSel: boolean = this.selStart >= 0 && this.selStart <= text.length;
    const from: number = hasSel ? this.selStart : text.length;
    const to: number = hasSel && this.selEnd >= this.selStart ? Math.min(this.selEnd, text.length) : from;
    this.composerText = text.substring(0, from) + chunk + text.substring(to);
    this.selStart = from + chunk.length;
    this.selEnd = this.selStart;
    // 富文本编辑器：用 StyledString 全量替换，保持输入卡内容与编辑器一致
    try {
      const ms: MutableStyledString = new MutableStyledString(this.composerText);
      this.composerController.setStyledString(ms);
      this.composerController.setCaretOffset(this.selStart);
    } catch (err) {
      // 编辑器未挂载时忽略，文本状态 already 更新
    }
  }

  // ---------------- V2.1.9 @ 搜索用户 ----------------

  /** 编辑器内容同步到 composerText（setStyledString 不触发内容回调，需手动同步） */
  private syncComposerText(): void {
    try {
      const styled: MutableStyledString = this.composerController.getStyledString();
      this.composerText = styled ? styled.getString() : '';
    } catch (err) {
      // 编辑器未绑定控制器时忽略
    }
  }

  /** 文本变化后检测光标前的 @ 查询串，命中则弹出搜索框 */
  private detectMentionTrigger(): void {
    const text: string = this.composerText;
    let caret: number = -1;
    try {
      caret = this.composerController.getCaretOffset();
    } catch (err) {
      caret = -1;
    }
    if (caret < 0) {
      caret = text.length;
    }
    const before: string = text.substring(0, caret);
    const at: number = before.lastIndexOf('@');
    if (at < 0) {
      this.mentionSearchVisible = false;
      return;
    }
    const keyword: string = before.substring(at + 1);
    // @ 后跟空白 / 换行，或超出 12 字，视作普通文本不弹搜索
    if (keyword.length > 12 || /[\s\n]/.test(keyword)) {
      this.mentionSearchVisible = false;
      return;
    }
    this.mentionKeyword = keyword;
    this.mentionSearchVisible = true;
    this.searchMentionUsers(keyword);
  }

  /** 按关键词异步搜索用户；mentionTick 防过期结果覆盖新查询 */
  private async searchMentionUsers(keyword: string): Promise<void> {
    const tick: number = ++this.mentionTick;
    this.mentionLoading = true;
    try {
      const batch: SearchBatch = await SearchService.search(SearchService.TYPE_USER, keyword, 1, '');
      if (tick !== this.mentionTick) {
        return;
      }
      this.mentionUsers = batch.users.slice(0, 8);
    } catch (err) {
      if (tick === this.mentionTick) {
        this.mentionUsers = [];
      }
    } finally {
      if (tick === this.mentionTick) {
        this.mentionLoading = false;
      }
    }
  }

  /** 点选搜索结果：把 @用户名（带尾空格）以品牌粉色替换进编辑器，位置落在光标所在 @ 处 */
  private pickMentionUser(user: SearchUser): void {
    const name: string = user.uname.replace(/[\s\n]/g, '');
    if (name.length === 0) {
      return;
    }
    try {
      let text: string = '';
      let caret: number = 0;
      const styled: MutableStyledString = this.composerController.getStyledString();
      if (styled) {
        text = styled.getString();
        caret = this.composerController.getCaretOffset();
        if (caret < 0) {
          caret = text.length;
        }
      } else {
        text = this.composerText;
        caret = text.length;
      }
      const at: number = text.lastIndexOf('@', Math.max(0, caret));
      if (at < 0) {
        return;
      }
      const mentionText: string = `@${name} `;
      const red: MutableStyledString = new MutableStyledString(mentionText, [{
        start: 0,
        length: mentionText.length,
        styledKey: StyledStringKey.FONT,
        styledValue: new TextStyle({ fontColor: $r('app.color.brand_primary') })
      }]);
      const ms: MutableStyledString = styled ?? new MutableStyledString(text);
      ms.replaceStyledString(at, Math.max(0, caret - at), red);
      this.composerController.setStyledString(ms);
      this.composerText = ms.getString();
      const next: number = at + mentionText.length;
      this.composerController.setCaretOffset(next);
      this.selStart = next;
      this.selEnd = next;
    } catch (err) {
      // 编辑器异常时退回普通文本插入：替换光标前最后一个 @ 后的查询串
      const caret: number = this.selStart >= 0 ? this.selStart : this.composerText.length;
      const at: number = this.composerText.lastIndexOf('@', Math.max(0, caret));
      if (at >= 0) {
        this.composerText = this.composerText.substring(0, at) + `@${user.uname} ` +
          this.composerText.substring(Math.min(this.composerText.length, caret));
      }
    }
    this.mentionSearchVisible = false;
    this.mentionUsers = [];
  }

  private async sendComment(): Promise<void> {
    const text: string = this.composerText.trim();
    if (this.composerPics.length > 0 && this.composerPicturesBlocked()) {
      return;
    }
    const pictures: Array<CommentPicture> = this.composerPicturePayload();
    if (text.length === 0 && pictures.length === 0) {
      this.toast('先说点什么吧');
      return;
    }
    if (this.composerSending) {
      return;
    }
    this.composerSending = true;
    try {
      await CommentService.post(this.detail.aid, text, this.composerRoot, this.composerParent, pictures);
      const isReply: boolean = this.composerRoot.length > 0;
      const rootRpid: string = this.composerRoot;
      const parentRpid: string = this.composerParent;
      const targetName: string = this.composerTarget;
      this.closeComposer();
      this.toast(isReply ? '回复已发布' : '评论已发布');
      /**
       * V2.1.8：发布成功后直接把这条插进列表，**不再整页 refresh**。
       *
       * 服务端的评论列表有缓存 / 审核延迟，刚发的回复经常要几秒才出现在 reply/reply 里；
       * 原先「回复完立刻 refreshSub」会把列表换回没有新回复的旧数据，看起来就是「回复后不显示」。
       * 现在先本地落一条（rpid 用 local_ 前缀，仅本次会话有效），下次手动刷新时自然被服务端数据替换。
       */
      if (isReply) {
        this.appendLocalReply(text, pictures, rootRpid, parentRpid, targetName);
      } else {
        this.appendLocalComment(text, pictures);
      }
    } catch (err) {
      this.toast(err instanceof Error ? err.message : '发布失败');
    } finally {
      this.composerSending = false;
    }
  }

  /** 本地构造「我」的一条评论（发布成功后的即时展示用） */
  private buildLocalComment(text: string, pictures: Array<CommentPicture>): VideoComment {
    const me: UserProfile = AuthService.current();
    const item: VideoComment = new VideoComment();
    item.rpid = `local_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    item.mid = me.mid;
    item.name = me.name.length > 0 ? me.name : '我';
    item.face = me.face;
    item.level = me.level;
    item.message = text;
    item.ctime = Math.floor(Date.now() / 1000);
    item.pictures = pictures;
    item.fromUp = me.mid > 0 && me.mid === this.detail.authorMid;
    item.liked = false;
    return item;
  }

  /** 顶层评论即时插入：放在置顶之后、普通列表之前 */
  private appendLocalComment(text: string, pictures: Array<CommentPicture>): void {
    const item: VideoComment = this.buildLocalComment(text, pictures);
    const list: Array<VideoComment> = this.comments.slice();
    let at: number = 0;
    while (at < list.length) {
      const current: VideoComment = list[at];
      const pinnedTop: boolean = current.isUpTop ||
        (this.pinnedComment !== null && current.rpid === this.pinnedComment.rpid);
      if (!pinnedTop) {
        break;
      }
      at++;
    }
    list.splice(at, 0, item);
    this.comments = list;
    this.commentTotal = this.commentTotal + 1;
    this.commentLoaded = true;
    this.scrollToComment(item.rpid);
  }

  /** 楼中楼回复即时插入：挂在被回复的那条下面，回复数与总数同步 +1 */
  private appendLocalReply(text: string, pictures: Array<CommentPicture>, rootRpid: string,
    parentRpid: string, targetName: string): void {
    if (this.subRoot !== rootRpid) {
      // 用户发完已经收起 / 切了楼层：不硬塞，下次展开时服务端会带出来
      return;
    }
    const item: VideoComment = this.buildLocalComment(text, pictures);
    item.parentRpid = parentRpid.length > 0 ? parentRpid : rootRpid;
    item.replyToName = targetName;
    const list: Array<VideoComment> = this.subComments.slice();
    list.push(item);
    this.subComments = list;
    this.subTotal = this.subTotal + 1;
    this.subEnd = false;
    for (let i = 0; i < this.comments.length; i++) {
      if (this.comments[i].rpid === rootRpid) {
        this.comments[i].rcount = this.comments[i].rcount + 1;
      }
    }
    this.comments = this.comments.slice();
  }

  /** 载入评论：reset = true 从第一页重来，否则续接游标 */
  /**
   * 把消息定位到的那条评论贴回列表首位（V2.1.6）。
   *
   * 已存在就把它挪到最前（而不是复制一份），不存在才插入。
   */
  /**
   * 把置顶评论贴回列表首位（V2.1.7）。
   *
   * 排序只影响普通评论；UP 置顶始终在最前，且和分页、定位评论互不重复。
   * 优先级：消息定位评论 > UP 置顶 > 普通列表。
   */
  private withPinned(list: Array<VideoComment>): Array<VideoComment> {
    const out: Array<VideoComment> = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    const pinned: VideoComment | null = this.pinnedComment;
    if (pinned !== null && pinned.rpid.length > 0 && !seen.has(pinned.rpid)) {
      seen.set(pinned.rpid, true);
      out.push(pinned);
    }
    for (let i = 0; i < this.commentPinned.length; i++) {
      const top: VideoComment = this.commentPinned[i];
      if (top.rpid.length === 0 || seen.has(top.rpid)) {
        continue;
      }
      seen.set(top.rpid, true);
      out.push(top);
    }
    for (let i = 0; i < list.length; i++) {
      const item: VideoComment = list[i];
      if (item.rpid.length === 0 || seen.has(item.rpid)) {
        continue;
      }
      seen.set(item.rpid, true);
      out.push(item);
    }
    return out;
  }

  private async loadComments(reset: boolean): Promise<void> {
    if (this.commentsLoading) {
      return;
    }
    if (!reset && this.commentEnd) {
      return;
    }
    this.commentsLoading = true;
    this.commentsError = '';
    try {
      const feed: CommentFeed = await CommentService.list(
        this.detail.aid, this.commentSort, reset ? '' : this.commentCursor);
      const items: Array<VideoComment> = this.filterComments(this.filterHidden(
        CommentService.markUpper(feed.items, this.detail.authorMid)));
      // 置顶评论保留（不被品牌词过滤误伤）
      const pinnedItems: Array<VideoComment> = this.filterHidden(
        CommentService.markUpper(feed.pinned, this.detail.authorMid));
      if (reset) {
        this.commentPinned = pinnedItems;
      } else if (this.commentPinned.length === 0 && pinnedItems.length > 0) {
        // 首页请求失败后再翻页时也能补上置顶
        this.commentPinned = pinnedItems;
      }
      if (feed.total > 0) {
        this.commentTotal = feed.total;
      }
      this.commentCursor = feed.cursor;
      this.commentEnd = feed.isEnd || feed.items.length === 0;
      if (reset) {
        this.comments = this.withPinned(items);
      } else {
        const merged: Array<VideoComment> = this.comments.slice();
        for (let i = 0; i < items.length; i++) {
          merged.push(items[i]);
        }
        this.comments = this.withPinned(merged);
      }
    } catch (err) {
      this.commentsError = err instanceof Error ? err.message : '评论加载失败';
    } finally {
      this.commentsLoading = false;
      this.commentLoaded = true;
    }
  }

  /** 下拉刷新：忽略已翻页状态，从第一页重拉（排序不变），方便看到最新评论 */
  private async refreshComments(): Promise<void> {
    if (this.commentsLoading) {
      // 已有请求在跑：别再叠一个，直接收起转圈，避免两份响应互相覆盖
      this.commentRefreshing = false;
      return;
    }
    this.commentCursor = '';
    this.commentEnd = false;
    this.commentLoaded = true;
    await this.loadComments(true);
    this.commentRefreshing = false;
    if (this.commentsError.length > 0) {
      this.toast(this.commentsError);
    }
  }

  /** 切换排序方式：换到新排序时重新从第一页拉取 */
  private switchSort(sort: number): void {
    if (this.commentSort === sort) {
      return;
    }
    this.commentSort = sort;
    this.resetComments();
    this.loadComments(true);
  }

  /** 工具行 / 滑动切换三版块：两者都改 tabIndex，保证文字高亮与 Tabs 同步 */
  private switchTab(index: number): void {
    const clamped: number = index < 0 ? 0 : (index > 2 ? 2 : index);
    if (this.infoTabIndex === clamped) {
      return;
    }
    this.infoTabIndex = clamped;
    this.infoTab = TAB_KEYS[clamped];
    try {
      this.tabsController.changeIndex(clamped);
    } catch (err) {
      // Tabs 尚未挂载时忽略
    }
    if (clamped === 1 && !this.commentLoaded) {
      this.loadComments(true);
    }
  }

  private onTabChanged(index: number): void {
    if (index === this.infoTabIndex && this.infoTab === TAB_KEYS[index]) {
      return;
    }
    this.infoTabIndex = index;
    this.infoTab = TAB_KEYS[index];
    if (index === 1 && !this.commentLoaded) {
      this.loadComments(true);
    }
  }

  /** 换视频后回到「简介」版块 */
  private resetTab(): void {
    this.infoTabIndex = 0;
    this.infoTab = TAB_KEYS[0];
    try {
      this.tabsController.changeIndex(0);
    } catch (err) {
      // Tabs 未挂载（加载中）时忽略
    }
  }

  /** 评论数：接口拿到总数用它，否则退回视频详情里的文案 */
  private commentCountText(): string {
    if (this.commentTotal > 0) {
      return plainCount(this.commentTotal);
    }
    const text: string = this.detail.replyText;
    return text.length > 0 ? text : '0';
  }

  private onSurfaceReady(): void {
    const surfaceId: string = this.xController.getXComponentSurfaceId();
    console.info(`MuLiVideo surface ready tail=${surfaceId.length > 6 ? surfaceId.slice(-6) : surfaceId} page=${this.pipPageId}`);
    if (surfaceId.length === 0) {
      this.waitForSurface();
      return;
    }
    this.player.attachSurface(surfaceId);
    // P0-4：画面已重新挂上，静帧兜底退场
    this.restoringStill = '';
    // P0-4：若是「小窗还原」认领回的播放器，画面挂上即交接完成，托管方据此解除登记
    if (PiPHost.holderPage() === this.pipPageId) {
      PiPHost.onPageSurfaceRecreated(this.pipPageId);
    }
  }

  /** 兜底：每 100ms 试取一次 surfaceId，最多 30 次（约 3 秒） */
  private waitForSurface(): void {
    if (this.surfaceWatch >= 30) {
      return;
    }
    this.surfaceWatch += 1;
    setTimeout(() => {
      const surfaceId: string = this.xController.getXComponentSurfaceId();
      if (surfaceId.length > 0) {
        this.player.attachSurface(surfaceId);
        if (PiPHost.holderPage() === this.pipPageId) {
          PiPHost.onPageSurfaceRecreated(this.pipPageId);
        }
      } else {
        this.waitForSurface();
      }
    }, 100);
  }

  private async togglePlay(): Promise<void> {
    if (this.playerLocked) {
      return;
    }
    if (this.playError.length === 0) {
      // V2.1.9：记录用户主动暂停意图，供所有自动续播路径判断是否该保持暂停
      this.setUserPaused(this.player.isPlaying);
      // V2.2.3：手动起播模式下，用户点了播放 / 双击播放，等待态立刻结束（不等 playing 回调）
      if (!this.player.isPlaying) {
        this.manualPending = false;
      }
      await this.player.toggle();
      this.showControls();
    }
  }

  private formatMs(ms: number): string {
    const total: number = Math.floor(ms / 1000);
    return durationText(total);
  }

  /** 控制条：显示并重置自动隐藏计时。手势 / 点按都会调用 */
  private showControls(): void {
    if (this.playerLocked) {
      this.controlsVisible = false;
      return;
    }
    this.controlsVisible = true;
    if (this.controlTimer !== -1) {
      clearTimeout(this.controlTimer);
    }
    this.controlTimer = setTimeout(() => {
      // 拖动 / 长按 / 滑动中不隐藏
      // V2.2.3：非自动播放模式下，等用户点播放（manualPending）和暂停态都保持控制条可见 ——
      // 否则左侧的播放 / 暂停按钮刚露一下就收走，用户想手动起播还得先点一下屏幕。
      const manualHold: boolean = !this.autoAllowed && this.started && this.playError.length === 0
        && (this.manualPending || !this.playing);
      if (!this.dragging && this.gestureMode.length === 0 && !this.holdSpeedActive && !manualHold) {
        this.controlsVisible = false;
      }
      this.controlTimer = -1;
    }, CONTROL_HIDE_MS);
  }

  private toggleControls(): void {
    if (this.playerLocked) {
      return;
    }
    if (this.controlsVisible) {
      if (this.controlTimer !== -1) {
        clearTimeout(this.controlTimer);
        this.controlTimer = -1;
      }
      this.controlsVisible = false;
    } else {
      this.showControls();
    }
  }

  private showHud(text: string): void {
    this.hudText = text;
    this.hudVisible = true;
    if (this.hudTimer !== -1) {
      clearTimeout(this.hudTimer);
    }
    this.hudTimer = setTimeout(() => {
      this.hudVisible = false;
      this.hudTimer = -1;
    }, HUD_HIDE_MS);
  }

  /** V2.2.3 补充：切换全屏锁定。锁定时隐藏控制条、屏蔽手势；只留锁定图标用于解锁 */
  private togglePlayerLock(): void {
    this.playerLocked = !this.playerLocked;
    if (this.playerLocked) {
      if (this.controlTimer !== -1) {
        clearTimeout(this.controlTimer);
        this.controlTimer = -1;
      }
      this.controlsVisible = false;
    } else {
      this.showControls();
    }
  }

  /** V2.2.3 补充：全屏锁定按钮（按设置里的「全屏模式锁定位置」贴左 / 右侧居中） */
  @Builder
  fullscreenLockButton() {
    if (this.fullscreen && (this.controlsVisible || this.playerLocked)) {
      Row() {
        SymbolGlyph(this.playerLocked ? $r('sys.symbol.lock_fill') : $r('sys.symbol.lock_open'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.scrim'))
      .borderRadius(18)
      .position({
        x: this.prefs.lockPos === 1 ? this.surfaceWidth - 48 : 12,
        y: Math.max(0, this.surfaceHeight / 2 - 18)
      })
      .onClick(() => {
        this.togglePlayerLock();
      })
    }
  }

  private async enterFullscreen(): Promise<void> {
    this.fullscreen = true;
    this.playerLocked = false;
    try {
      const win: window.Window = await window.getLastWindow(this.context());
      await win.setPreferredOrientation(window.Orientation.LANDSCAPE);
      await win.setWindowSystemBarEnable([]);
    } catch (err) {
      console.warn(`MuLiVideo fullscreen failed: ${String(err)}`);
    }
  }

  /** 竖屏连播里点「全屏」：切成横屏全屏播放，退出时回到连播（而不是普通播放页） */
  private async enterFullscreenFromPortrait(): Promise<void> {
    if (this.fullscreen) {
      return;
    }
    this.fullscreenFromPortrait = true;
    // 全屏沿用普通播放页那套控制条，连播的浮层与拖动位移先收掉
    this.portraitMode = false;
    this.resetPortraitSwitchState();
    this.controlsVisible = true;
    await this.enterFullscreen();
    this.showControls();
  }

  private async restorePortrait(): Promise<void> {
    if (!this.fullscreen) {
      return;
    }
    this.fullscreen = false;
    this.playerLocked = false;
    const backToPortrait: boolean = this.fullscreenFromPortrait;
    this.fullscreenFromPortrait = false;
    try {
      const win: window.Window = await window.getLastWindow(this.context());
      this.mainWin = win;
      await win.setPreferredOrientation(window.Orientation.PORTRAIT);
      await win.setWindowSystemBarEnable(['status']);
      // V2.2.6（需求 2）：恢复系统栏后必须重新下发内容颜色。
      // 系统栏重排、横竖屏切换都可能把内容颜色重置为默认深色，这里延迟补两次兜底。
      this.reassertStatusBar();
    } catch (err) {
      console.warn(`MuLiVideo restore failed: ${String(err)}`);
    }
    if (backToPortrait) {
      // 从连播进来的全屏：退出来要回到连播
      this.portraitMode = true;
      this.resetPortraitSwitchState();
      this.showControls();
      this.prefetchNextPortrait();
      // 竖屏连播的画面铺到屏幕上沿，状态栏固定压深色背景，补一次浅色兜底
      this.reassertStatusBar();
    }
    setTimeout(() => {
      this.syncCanvasSize();
    }, 320);
  }

  /**
   * 横屏（普通播放页）/ 横屏全屏里按返回：**一步到位**——起画中画小窗，同时把本页退掉，
   * 小窗和播放器交给 PiPHost 接着放（用户自己拖掉小窗即结束）。
   *
   * 小窗刚被用户关掉时（pipSuppressed）这一次返回必须真的退出，
   * 否则「返回 → 起小窗 → 关小窗 → 返回」会一直打转，退不出播放页。
   */
  private backToPiP(): void {
    // 小窗已经在放：直接退页，窗口由 PiPHost 接着托管
    if (this.pipActive || this.pipStarting) {
      this.pipSuppressed = false;
      this.popAfterPiP(6);
      return;
    }
    if (this.pipSuppressed) {
      this.pipSuppressed = false;
      if (this.fullscreen) {
        this.restorePortrait();
        return;
      }
      if (this.portraitMode) {
        this.portraitMode = false;
        this.syncCanvasSize();
        return;
      }
      // V2.2.3：普通播放页（横屏）里小窗被用户关掉过，这一次返回就是真的退出，不再反复起窗
      this.leaveNormally();
      return;
    }
    this.enterPiP();
    // 等窗口真正起来再退页：起窗只要几百毫秒，失败就留在本页，别把播放一起关掉
    this.popAfterPiP(10);
  }

  /** 不保留小窗、直接离开播放页：先停声再出栈 */
  private leaveNormally(): void {
    this.pauseForLeave();
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  /** 横屏（普通播放页）按返回：小窗可用就起小窗再退到上一页（推荐页），否则照旧直接退出 */
  private backFromNormalPage(): void {
    if (this.pipEnabled && PiPWindow.isPiPEnabled() && this.videoParam.bvid.length > 0) {
      this.backToPiP();
      return;
    }
    this.leaveNormally();
  }

  /**
   * 竖屏连播按返回（V2.2.3）：只退一级 —— 回到这条视频的「横屏」即普通播放页（16:9 常规排版），
   * 不退出页面、不起小窗；到了普通播放页再按返回才 backFromNormalPage() → 小窗 + 回推荐页。
   */
  private exitPortraitToNormal(): void {
    this.portraitMode = false;
    this.resetPortraitSwitchState();
    setTimeout(() => {
      this.syncCanvasSize();
    }, 60);
    this.showControls();
    // V2.2.6（需求 2）：竖屏连播返回普通播放页时状态栏图标会丢失，这里按普通页规则重算
    this.reassertStatusBar();
  }

  /** 等到小窗真的起来再退本页；起窗失败则原地不动 */
  private popAfterPiP(tries: number): void {
    if (this.pipStarting && tries > 0) {
      setTimeout(() => {
        this.popAfterPiP(tries - 1);
      }, 150);
      return;
    }
    if (!this.pipActive) {
      return;
    }
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  private onBack(): void {
    if (this.fullscreen) {
      // V2.2.3：全屏返回只退一级 —— 回到进入全屏前的普通播放页 / 竖屏连播，
      // 再按返回才走后续的「竖屏 → 普通页 → 小窗 + 推荐页」层次
      this.restorePortrait();
      return;
    }
    if (this.portraitMode) {
      // 设置面板开着时，返回键先收面板，再按一次才回到横屏（普通播放页）
      if (this.sheetVisible && this.sheetKind === SHEET_SETTINGS) {
        this.closeSheet();
        return;
      }
      // V2.2.3：竖屏模式的返回只退一级 —— 回到这条视频的横屏（普通播放页），不退出页面、不起小窗；
      // 到了横屏再按返回才走 backFromNormalPage()：退出到推荐页并打开小窗。
      this.exitPortraitToNormal();
      return;
    }
    // V2.2.3：横屏（普通播放页）返回 = 退出到推荐页并打开小窗（小窗不可用时仍直接退出）
    this.backFromNormalPage();
  }

  /** 离开播放页（回上一级）时立刻停声，别等页面销毁或兜底看门狗 */
  private pauseForLeave(): void {
    this.leavingPage = true;
    this.pageVisible = false;
    this.hiddenAtMs = Date.now();
    this.clearHiddenWatchdog();
    this.stopDanmakuLoop();
    // 小窗已经在放：这是「带着小窗退页」，播放器要交给 PiPHost 继续放，不能停
    if (this.pipActive || this.pipStarting) {
      return;
    }
    this.player.pause();
    this.disarmPiPAutoStart();
    this.stopBackgroundTask();
  }

  /** 竖屏偏好设置「减推视频」（V2.2.3 二次补充）：记录到首页减推列表并广播刷新，移出下方相关推荐 */
  private reduceCurrentVideo(): void {
    const bvid: string = this.videoParam.bvid;
    if (bvid.length === 0) {
      this.toast('暂无减推目标');
      return;
    }
    const raw: string = AppStorage.get<string>('muli_reducedVideos') ?? '';
    const all: Array<string> = raw.length > 0 ? raw.split(',') : [];
    if (all.indexOf(bvid) < 0) {
      all.push(bvid);
      AppStorage.setOrCreate('muli_reducedVideos', all.join(','));
    }
    AppStorage.setOrCreate('muli_reducedTick', (AppStorage.get<number>('muli_reducedTick') ?? 0) + 1);
    const rest: Array<VideoCard> = [];
    for (let i = 0; i < this.recommendList.length; i++) {
      if (this.recommendList[i].bvid !== bvid) {
        rest.push(this.recommendList[i]);
      }
    }
    this.recommendList = rest;
    this.toast('已减少这类推荐');
  }

  /** 竖屏顶部「分享」：调起系统分享面板，把标题 + b 站链接作为纯文本分享出去 */
  private async shareVideo(): Promise<void> {
    try {
      const title: string = this.detail.title.length > 0 ? this.detail.title : '沐哩视频';
      const bvid: string = this.detail.bvid;
      const content: string = bvid.length > 0
        ? `${title} https://www.bilibili.com/video/${bvid}` : title;
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        title: title,
        content: content
      };
      const data: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      await controller.show(this.context(), {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (err) {
      console.warn(`MuLiVideo share failed: ${String(err)}`);
      this.toast('分享未完成');
    }
  }

  private toast(text: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 1600 });
    } catch (err) {
      // 忽略
    }
  }

  // ---------------- 手势：亮度 / 音量 / 快进快退 / 长按倍速 ----------------

  private gestureZone(event: GestureEvent): string {
    const localX: number = event.fingerList.length > 0 ? event.fingerList[0].localX : this.surfaceWidth / 2;
    const localY: number = event.fingerList.length > 0 ? event.fingerList[0].localY : this.surfaceHeight / 2;
    // 竖屏连播：视频区固定铺满，按上下半分区。
    // 下半 50%（全宽）：上下切换视频；上半 50%：左 20% 亮度 / 右 20% 音量，中间盲区。
    if (this.portraitMode && !this.fullscreen) {
      if (localY >= this.surfaceHeight / 2) {
        return 'portraitSwitch';
      }
      const portraitBound: number = this.surfaceWidth * PORTRAIT_SIDE_ZONE_RATIO;
      if (localX < portraitBound) {
        return 'brightness';
      }
      if (localX > this.surfaceWidth - portraitBound) {
        return 'volume';
      }
      return 'center';
    }
    // 全屏锁定图标所在的那条边留 52vp 不接亮度 / 音量手势，避免拖到图标时误触发（V2.2.3 补充）
    if (this.fullscreen) {
      const lockEdge: number = 52;
      if (this.prefs.lockPos === 1 ? localX > this.surfaceWidth - lockEdge : localX < lockEdge) {
        return 'center';
      }
    }
    // 其它模式（普通竖屏 / 全屏）保持原判定：左 35% 亮度 / 右 35% 音量，中间盲区。
    const bound: number = this.surfaceWidth * SIDE_ZONE_RATIO;
    if (localX < bound) {
      return 'brightness';
    }
    if (localX > this.surfaceWidth - bound) {
      return 'volume';
    }
    return 'center';
  }

  private async onVerticalStart(event: GestureEvent): Promise<void> {
    // 切换动画进行中忽略新手势，避免动画未完又叠加位移
    if (!this.prefs.quickGestures || this.portraitSwitching || this.playerLocked) {
      return;
    }
    const zone: string = this.gestureZone(event);
    // 竖屏连播下半屏由 gestureZone 直接判为 portraitSwitch（上下拖动切换视频），
    // 不初始化亮度/音量；上半屏左右两侧仍走原亮度/音量，中间盲区空处理。
    // 与水平快进、单击双击、长按都互不干扰。
    if (zone === 'portraitSwitch') {
      this.gestureMode = 'portraitSwitch';
      this.portraitDragY = 0;
      // 预取没备好就现场补一次：多数情况下换完上一条就已经备好了
      if (this.portraitPrefetch === null) {
        this.prefetchNextPortrait();
      }
      return;
    }
    this.gestureMode = zone;
    try {
      const manager: audio.AudioManager = audio.getAudioManager();
      this.startVolume = await manager.getVolume(audio.AudioVolumeType.MEDIA);
    } catch (err) {
      this.startVolume = 8;
    }
    try {
      const win: window.Window = await window.getLastWindow(this.context());
      const brightness: number = win.getWindowProperties().brightness;
      if (brightness > 0) {
        this.startBrightness = brightness;
        if (this.originalBrightness < 0) {
          this.originalBrightness = brightness;
        }
      }
    } catch (err) {
      this.startBrightness = 0.5;
    }
    this.showControls();
  }

  private async onVerticalUpdate(event: GestureEvent): Promise<void> {
    if (!this.prefs.quickGestures || this.gestureMode.length === 0 || this.gestureMode === 'center') {
      return;
    }
    const dy: number = event.offsetY;
    // 竖屏下半屏：视频与浮层跟随手指上下移动（跟手），松手再决定切换或回弹。
    // 向下拖动只给 0.35 阻尼并限制在较小范围，作为「取消切换」的反馈。
    if (this.gestureMode === 'portraitSwitch') {
      const limit: number = this.switchShift();
      // 上滑：全程跟手（下一支）；下滑：有历史记录才能跟手回上一条，
      // 已经到头了就只给 0.35 阻尼，手感上是「拉不动」而不是完全没反应。
      if (dy > 0 && this.portraitHistory.length === 0) {
        this.portraitDragY = Math.min(limit * 0.35, dy * 0.35);
      } else {
        this.portraitDragY = Math.max(-limit, Math.min(limit, dy));
      }
      return;
    }
    if (this.gestureMode === 'brightness') {
      const brightness: number = Math.max(0.05, Math.min(1, this.startBrightness - dy / 500));
      try {
        const win: window.Window = await window.getLastWindow(this.context());
        await win.setWindowBrightness(brightness);
      } catch (err) {
        // 部分设备不允许改窗口亮度
      }
      this.showHud(`亮度 ${Math.round(brightness * 100)}%`);
    } else if (this.gestureMode === 'volume') {
      const manager: audio.AudioManager = audio.getAudioManager();
      const maxVolume: number = await manager.getMaxVolume(audio.AudioVolumeType.MEDIA);
      const ceiling: number = maxVolume > 0 ? maxVolume : 15;
      // V2.2.4 补充 P2-3：音频设置「最高音量」限制手势可达到的系统媒体音量上限
      const capPct: number = Math.max(20, Math.min(100, this.prefs.audioMaxVolume));
      const limit: number = Math.max(1, Math.round(ceiling * capPct / 100));
      const volume: number = Math.max(0, Math.min(limit,
        Math.round(this.startVolume - dy / 500 * limit)));
      try {
        await manager.setVolume(audio.AudioVolumeType.MEDIA, volume);
      } catch (err) {
        // 忽略
      }
      this.showHud(`音量 ${volume}/${limit}`);
    }
  }

  private onVerticalEnd(event?: GestureEvent): void {
    // 竖屏下半屏：松手按「位移 + 甩动速度」决定——向上滑到下一个、向下滑回上一个，
    // 都不够就回弹。位移基准是画面盒高度（≈210~470vp），取 22%、夹在 30~60vp，
    // 短滑几十 vp 就能切换；位移不够但甩得快（≥780 vp/s）同样算数。
    if (this.gestureMode === 'portraitSwitch') {
      const dy: number = event !== undefined ? event.offsetY : 0;
      const velocity: number = event !== undefined ? event.velocityY : 0;
      this.gestureMode = '';
      this.hudVisible = false;
      const limit: number = this.switchShift();
      const trigger: number = Math.max(30, Math.min(PORTRAIT_SWITCH_TRIGGER_VP, limit * 0.22));
      const flick: boolean = Math.abs(velocity) >= PORTRAIT_SWITCH_VELOCITY;
      const goUp: boolean = dy < 0 && (dy <= -trigger || flick);
      const goDown: boolean = dy > 0 && this.portraitHistory.length > 0 && (dy >= trigger || flick);
      if (goUp) {
        this.runPortraitSwitch(-1);
      } else if (goDown) {
        this.runPortraitSwitch(1);
      } else {
        this.animatePortraitY(0, PORTRAIT_SLIDE_OUT_MS);
      }
      return;
    }
    this.gestureMode = '';
    this.showControls();
  }

  /** 竖屏连播：把视频/浮层位移动画到目标值，返回 Promise 便于串联滑出 → 切换 → 滑入 */
  private animatePortraitY(target: number, duration: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      try {
        this.getUIContext().animateTo({
          duration: duration,
          curve: Curve.EaseOut,
          onFinish: () => {
            resolve();
          }
        }, () => {
          this.portraitDragY = target;
        });
      } catch (err) {
        this.portraitDragY = target;
        resolve();
      }
    });
  }

  /**
   * 竖屏连播：画面盒里的内容滑出去 → 换源 → 新画面就地接上。
   *
   * direction = -1 上滑（下一个），+1 下滑（上一个）。
   * 换源前先把旧视频暂停：否则旧视频的音频会跟着漂在新画面上（用户反馈的「音频还是上一个视频的」）。
   * 换源优先用预热好的结果，正常情况松手后几百毫秒就能出画。
   *
   * 位移基准是「画面盒高度」而不是整屏：滑到底时目标封面正好落进画面盒，
   * 这时把位移归零、换成新视频就行，不需要再反向滑一遍，也不会整屏闪一张封面。
   */
  private async runPortraitSwitch(direction: number, auto: boolean = false): Promise<void> {
    if (this.portraitSwitching) {
      return;
    }
    this.portraitSwitching = true;
    const h: number = this.switchShift();
    const before: PortraitEntry = new PortraitEntry(
      new VideoOpenParam(this.videoParam.bvid, this.videoParam.aid, this.videoParam.cid),
      this.detail.cover);
    const beforeBvid: string = this.videoParam.bvid;

    // 1) 先停掉旧视频：静音比画面晚一步会让人以为切错片
    this.player.pause();

    // 2) 当前画面滑出画面盒（目标封面正好滑进来）
    // V2.2.2 补充：要前进回刚才那条时，滑出期间先亮出它的封面（applyPrevPortrait 清过 next cover）
    if (direction < 0 && this.portraitForward.length > 0 &&
      Date.now() - this.portraitEnterAt <= PORTRAIT_FORWARD_TTL_MS) {
      const forwardCover: string = this.portraitForward[this.portraitForward.length - 1].cover;
      if (forwardCover.length > 0) {
        this.portraitNextCover = forwardCover;
      }
    }
    await this.animatePortraitY(direction < 0 ? -h : h, PORTRAIT_SLIDE_OUT_MS);

    // 3) 换源（画面盒里此刻露的是目标视频的封面，不是黑屏）
    let switched: boolean = false;
    if (direction < 0) {
      switched = await this.applyNextPortrait(before, auto);
    } else {
      switched = await this.applyPrevPortrait();
    }

    // 4) 失败：把原视频拉回画面盒
    if (!switched) {
      if (this.videoParam.bvid !== beforeBvid) {
        this.videoParam = before.param;
        await this.loadDetail();
      } else {
        this.player.play();
      }
      await this.animatePortraitY(0, PORTRAIT_SLIDE_IN_MS);
      this.toast('切换失败，已返回');
      this.portraitSwitching = false;
      return;
    }
    // 5) 新视频就地接上：位移归零，画面盒里换成的正是刚才那张封面（detail.cover），像素级无缝
    this.portraitDragY = 0;
    this.portraitNextCover = '';
    this.portraitPrevCover = this.portraitHistory.length > 0
      ? this.portraitHistory[this.portraitHistory.length - 1].cover : '';
    this.portraitSwitching = false;
    // 换完立刻预热下一条，下一次上滑才不会又等几秒
    this.prefetchNextPortrait();
  }

  /** 上滑切到下一条：优先用预取结果，没有就现场随机取一条 */
  private async applyNextPortrait(before: PortraitEntry, auto: boolean = false): Promise<boolean> {
    /**
     * V2.2.2 补充：前进历史优先。
     *
     * 旧逻辑上滑只认「预取的新一条」：A→B→C 下滑回 B 后，预取在回退时被作废，
     * 再上滑只能现场抽新视频（D）——用户看到的 B 被跳过去了。
     * 现在：回退时把被退掉的视频压入前进栈；5 秒内再上滑就弹栈回到它。
     */
    if (!auto && this.portraitForward.length > 0 &&
      Date.now() - this.portraitEnterAt <= PORTRAIT_FORWARD_TTL_MS) {
      const target: PortraitEntry | undefined = this.portraitForward.pop();
      if (target !== undefined && target.param.bvid.length > 0 && target.param.bvid !== before.param.bvid) {
        this.portraitPrefetch = null;
        this.portraitPrefetchBvid = '';
        this.portraitNextCover = target.cover;
        this.portraitHistory.push(before);
        this.portraitPrevCover = before.cover;
        this.videoParam = new VideoOpenParam(target.param.bvid, target.param.aid, target.param.cid);
        await this.loadDetail(null, true);
        return this.videoParam.bvid === target.param.bvid && this.detail.bvid.length > 0 &&
          this.playError.length === 0;
      }
    }
    // 自动连播 / 前进历史已过期：之后上滑一律取新视频
    this.portraitForward = [];
    let prefetched: PortraitPrefetch | null = this.portraitPrefetch;
    this.portraitPrefetch = null;
    this.portraitPrefetchBvid = '';
    // V2.1.9 合集循环：手动上滑(auto=false)要跳出合集进新视频，
    // 但预热里备的是合集下一集——作废它，走现场随机的新视频。
    if (!auto && this.prefs.portraitPlayMode === 3 && prefetched !== null && prefetched.kind === 'season') {
      prefetched = null;
    }
    // 注意：这里不清 portraitNextCover —— 换源期间画面盒里正显示着这张封面，清了会闪黑
    if (prefetched !== null) {
      this.portraitHistory.push(before);
      this.portraitPrevCover = before.cover;
      this.videoParam = prefetched.param;
      await this.loadDetail(prefetched);
      return this.videoParam.bvid === prefetched.param.bvid && this.detail.bvid.length > 0 &&
        this.playError.length === 0;
    }
    const beforeBvid: string = this.videoParam.bvid;
    await this.playRandomNext();
    if (this.videoParam.bvid === beforeBvid) {
      return false;
    }
    this.portraitHistory.push(before);
    this.portraitPrevCover = before.cover;
    return this.playError.length === 0;
  }

  /** 下滑回到上一条 */
  private async applyPrevPortrait(): Promise<boolean> {
    if (this.portraitHistory.length === 0) {
      return false;
    }
    const entry: PortraitEntry | undefined = this.portraitHistory.pop();
    if (entry === undefined || entry.param.bvid.length === 0) {
      return false;
    }
    // V2.2.2 补充：被回退掉的当前视频压入前进栈——短时间内再上滑要回到它，而不是抽新的
    if (this.videoParam.bvid.length > 0 && this.videoParam.bvid !== entry.param.bvid) {
      this.portraitForward.push(new PortraitEntry(
        new VideoOpenParam(this.videoParam.bvid, this.videoParam.aid, this.videoParam.cid), this.detail.cover));
    }
    // 预热的是「随机下一条」，回退后已经不成立了，直接作废
    this.portraitPrefetch = null;
    this.portraitPrefetchBvid = '';
    this.portraitNextCover = '';
    // portraitPrevCover 留给切换动画当预览，切完由 runPortraitSwitch 重置为新的历史栈顶
    this.videoParam = entry.param;
    await this.loadDetail(null, true);
    return this.videoParam.bvid === entry.param.bvid && this.playError.length === 0;
  }

  /**
   * 竖屏连播：后台预热下一条（详情 + 取流）。
   *
   * 上滑黑屏的根因是「松手之后才去请求详情和播放地址」，网络 + prepare 三五秒就过去了。
   * 这里在当前视频开始播之后就先把下一条备好，松手时只剩一次 setSource。
   */
  private async prefetchNextPortrait(): Promise<void> {
    if (!this.portraitMode || this.fullscreen) {
      return;
    }
    if (this.portraitPrefetching || this.portraitPrefetch !== null) {
      return;
    }
    const pmode: number = this.prefs.portraitPlayMode;
    // V2.1.9：合集连播(2)/合集循环(3)优先取合集的下一集；其余（含默认随机连播1）走信息流随机。
    let seasonEp: SeasonEpisode | null = null;
    if ((pmode === 2 || pmode === 3) && this.detail.season !== null) {
      const eps: Array<SeasonEpisode> = this.detail.season.episodes;
      const idx: number = this.detail.season.indexOf(this.videoParam.bvid);
      if (eps.length > 1 && idx >= 0) {
        if (idx + 1 < eps.length) {
          seasonEp = eps[idx + 1];
        } else if (pmode === 3) {
          // 合集循环：末集之后回到第 0 集（用户手动上滑跳过合集，走 applyNextPortrait 的 breakout）
          seasonEp = eps[0];
        }
        // 合集连播在末集：seasonEp 保持 null → 落到随机新视频，即「播完后自动进入下一个新视频」
      }
    }
    this.portraitPrefetching = true;
    try {
      let bvid: string = '';
      let aid: number = 0;
      let cid: number = 0;
      let kind: string = 'random';
      if (seasonEp !== null) {
        bvid = seasonEp.bvid;
        aid = seasonEp.aid;
        cid = seasonEp.cid;
        kind = 'season';
      } else {
        // 竖屏是刷视频的场景：下一条从首页信息流里随机挑（什么分区都可能），
        // 不再跟着当前视频找相似——那样会越刷越窄，和「竖屏连播」的预期相反
        const cards: Array<VideoCard> = await RecommendService.feedPool(20);
        const blocked: Array<string> = PlayerPrefs.keywords(this.prefs.filterRecommend);
        const pool: Array<VideoCard> = [];
        for (let i = 0; i < cards.length; i++) {
          if (cards[i].bvid.length > 0 && cards[i].bvid !== this.videoParam.bvid &&
            !PlayerPrefs.hitKeyword(cards[i].title, blocked)) {
            pool.push(cards[i]);
          }
        }
        const picked: VideoCard | null = pool.length > 0 ? pool[Math.floor(Math.random() * pool.length)] : null;
        if (picked === null) {
          return;
        }
        bvid = picked.bvid;
        aid = picked.aid;
        cid = picked.cid;
      }
      if (bvid.length === 0) {
        return;
      }
      const info: VideoDetail = await VideoService.detail(bvid, aid);
      if (info.bvid.length === 0) {
        return;
      }
      const useCid: number = cid > 0 ? cid : info.cid;
      const source: PlaySource = await VideoService.playSource(info.bvid, useCid, info.aid,
        this.resolvePlayQn(), this.tryLookEnabled(), this.prefs.audioPreferCodecs);
      if (source.url.length === 0) {
        return;
      }
      // 期间可能已经退出连播 / 已经切走：目标还成立才收下
      if (!this.portraitMode || this.fullscreen || this.portraitPrefetch !== null) {
        return;
      }
      const target: PortraitPrefetch = new PortraitPrefetch(
        new VideoOpenParam(info.bvid, info.aid, useCid), info, source);
      target.kind = kind;
      this.portraitPrefetch = target;
      this.portraitPrefetchBvid = info.bvid;
      this.portraitNextCover = info.cover.length > 0 ? info.cover
        : (seasonEp !== null ? seasonEp.cover : '');
    } catch (err) {
      console.warn(`MuLiVideo prefetch ignored: ${String(err)}`);
    } finally {
      this.portraitPrefetching = false;
    }
  }

  /** 退出连播 / 换片时把预热与切换相关的临时状态清干净 */
  private resetPortraitSwitchState(): void {
    // 退出连播 / 换片：设置面板一并收起，避免下次进连播还挂着
    if (this.sheetVisible && this.sheetKind === SHEET_SETTINGS) {
      this.closeSheet();
    }
    this.portraitDragY = 0;
    this.portraitPrefetch = null;
    this.portraitPrefetchBvid = '';
    this.portraitPrefetching = false;
    this.portraitHistory = [];
    this.portraitForward = [];
    this.portraitEnterAt = 0;
    this.portraitNextCover = '';
    this.portraitPrevCover = '';
  }

  private restoreBrightness(): void {
    if (this.originalBrightness < 0) {
      return;
    }
    const brightness: number = this.originalBrightness;
    this.originalBrightness = -1;
    window.getLastWindow(this.context()).then((win: window.Window): void => {
      win.setWindowBrightness(brightness).catch((): void => {
        // 忽略
      });
    }).catch((): void => {
      // 忽略
    });
  }

  /** 左右滑动：每 60vp 一档 5s，松手（离开屏幕）才真正跳转 */
  private onSeekStart(): void {
    if (!this.prefs.quickGestures || this.playerLocked) {
      return;
    }
    this.gestureMode = 'seek';
    this.seekBaseMs = this.positionRawMs;
    this.seekPreviewMs = this.positionRawMs;
    this.seekSteps = 0;
    this.showControls();
  }

  private onSeekUpdate(event: GestureEvent): void {
    if (!this.prefs.quickGestures || this.gestureMode !== 'seek') {
      return;
    }
    const steps: number = Math.trunc(event.offsetX / SEEK_STEP_VP);
    if (steps === this.seekSteps) {
      return;
    }
    this.seekSteps = steps;
    const duration: number = this.durationMs;
    this.seekPreviewMs = Math.max(0, Math.min(
      this.seekBaseMs + steps * SEEK_STEP_MS, duration > 0 ? duration : this.seekBaseMs + steps * SEEK_STEP_MS));
    const forward: boolean = steps > 0;
    this.showHud(`${forward ? '快进' : '快退'} ${this.formatMs(Math.abs(steps * SEEK_STEP_MS))}`);
  }

  private onSeekEnd(): void {
    if (this.gestureMode === 'seek') {
      if (this.seekSteps !== 0) {
        this.player.seek(this.seekPreviewMs);
        this.positionMs = this.seekPreviewMs;
      this.positionRawMs = this.seekPreviewMs;
      }
      this.showControls();
    }
    this.gestureMode = '';
  }

  /** 长按：用设置里的默认倍速播放，松手恢复原倍速 */
  private onHoldSpeed(): void {
    if (!this.prefs.quickGestures || !this.started || this.playerLocked) {
      return;
    }
    if (!this.holdSpeedActive) {
      // V2.2.4：先按旧倍率把弹幕时钟结算到此刻，再切倍率，弹幕位置不会出现跳变
      this.danmakuAnchor();
      this.holdSpeedActive = true;
      this.player.setSpeed(this.prefs.longPressSpeed);
      this.showHud(`${this.prefs.longPressSpeed.toFixed(2)}x 倍速播放`);
    }
  }

  private onHoldSpeedEnd(): void {
    if (this.holdSpeedActive) {
      this.danmakuAnchor();
      this.holdSpeedActive = false;
      this.player.setSpeed(1);
    }
  }

  // ---------------- 播放模式：循环 / 随机连播 / 停止推荐 ----------------

  private onPlayCompleted(): void {
    // V2.2.6（需求 3.1）：播完即清掉这条的进度记录，下次点开从头播，不再停在结尾
    if (this.prefs.continuePlay && this.videoParam.bvid.length > 0) {
      PlayerPrefs.saveProgress(this.context(), this.videoParam.bvid, 0);
    }
    // V2.1.9：竖屏 / 横屏播放模式各自独立（横屏保持原状）。
    // 竖屏：0 单集循环；1 随机连播（默认，菜单不显示）；2 合集连播；3 合集循环。
    // 合集连播/循环的下一条由 prefetchNextPortrait 按模式预取（末集进新视频或回到第 0 集）。
    if (this.portraitMode) {
      const pmode: number = this.prefs.portraitPlayMode;
      if (pmode === 0) {
        this.playEnded = false;
        // 用串行的「从头重播」而不是 seek(0)+play()：completed 终态下两者会抢时序，进度回不到 0
        this.player.replay();
        this.showHud('单集循环');
        return;
      }
      // 随机连播 / 合集连播 / 合集循环：都按预取好的下一条滑过去。
      // auto=true 让合集循环在「播完自动」时按合集走；手动上滑(auto=false)则跳出合集进新视频。
      this.playEnded = false;
      this.runPortraitSwitch(-1, true);
      return;
    }
    // 横屏原状：0 单集循环 → 从头再放；1 随机连播 → 压栈下一条；2 停止推荐 → 黑屏只留推荐。
    const mode: number = this.prefs.playMode;
    if (mode === 0) {
      this.playEnded = false;
      this.player.replay();
      this.showHud('单集循环');
      return;
    }
    if (mode === 1) {
      this.playEnded = false;
      this.playRandomNext();
      return;
    }
    // 停止推荐：视频区黑屏，只展示推荐内容与「重播视频」
    this.playEnded = true;
    this.showRecommendCard = true;
    this.controlsVisible = true;
    this.loadRecommendCard();
    this.loadRecommendList(this.videoParam.bvid);
  }

  /** 重播刚刚播完的这条：清掉结束态，从头开始 */
  private replayVideo(): void {
    this.playEnded = false;
    this.showRecommendCard = false;
    this.positionMs = 0;
    this.positionRawMs = 0;
    this.lastShownSec = -1;
    this.danmakuSetClock(0);
    this.player.replay();
    this.showControls();
  }

  /** 播完后的推荐卡：取相关推荐里第一条（相关度最高），不再从首页信息流随机抽 */
  private async loadRecommendCard(): Promise<void> {
    try {
      const cards: Array<VideoCard> = await RecommendService.relatedOrFeed(this.videoParam.bvid, 20);
      const blocked: Array<string> = PlayerPrefs.keywords(this.prefs.filterRecommend);
      let picked: VideoCard | null = null;
      for (let i = 0; i < cards.length; i++) {
        if (cards[i].bvid.length > 0 && cards[i].bvid !== this.videoParam.bvid &&
          !PlayerPrefs.hitKeyword(cards[i].title, blocked)) {
          picked = cards[i];
          break;
        }
      }
      if (picked !== null) {
        this.recommendCard = picked;
      }
    } catch (err) {
      console.warn(`MuLiVideo recommend card failed: ${String(err)}`);
    }
  }

  private async playRandomNext(): Promise<void> {
    try {
      // 竖屏的「随机」就是真随机：从首页信息流里抽（什么类型都可能）。
      // 横屏播完的连播仍走相关推荐，避免压栈出来的下一条跟当前毫无关系。
      const cards: Array<VideoCard> = this.portraitMode
        ? await RecommendService.feedPool(24)
        : await RecommendService.relatedOrFeed(this.videoParam.bvid, 20);
      const blocked: Array<string> = PlayerPrefs.keywords(this.prefs.filterRecommend);
      const pool: Array<VideoCard> = [];
      for (let i = 0; i < cards.length; i++) {
        if (cards[i].bvid.length > 0 && cards[i].bvid !== this.videoParam.bvid &&
          !PlayerPrefs.hitKeyword(cards[i].title, blocked)) {
          pool.push(cards[i]);
        }
      }
      const picked: VideoCard | null = pool.length > 0 ? pool[Math.floor(Math.random() * pool.length)] : null;
      if (picked === null || picked.bvid.length === 0) {
        this.toast('暂无可连播的推荐视频');
        return;
      }
      // 竖屏连播：先在盒子里滑出再换源，无法压栈（要保持跟手连续），仍走原地换源
      if (!this.portraitMode && this.pathStack !== undefined) {
        // 横屏：压一个新播放页，覆盖在当前视频上——返回就能回到上一条，不会直接退到首页
        this.holdSpeedActive = false;
        this.pushChild('video', new VideoOpenParam(picked.bvid, picked.aid, picked.cid));
        return;
      }
      // 竖屏连播：先把目标封面挂到切换垫层上，即使取流慢也不会是一屏纯黑
      if (this.portraitMode && picked.cover.length > 0) {
        this.portraitNextCover = picked.cover;
      }
      this.videoParam = new VideoOpenParam(picked.bvid, picked.aid, picked.cid);
      this.holdSpeedActive = false;
      await this.loadDetail();
    } catch (err) {
      this.toast('连播加载失败，请重试');
    }
  }

  /** 点击推荐卡：横屏压栈打开新视频（返回回到当前这条），竖屏连播内原地换源 */
  private openCard(card: VideoCard): void {
    if (card.bvid.length === 0) {
      return;
    }
    this.holdSpeedActive = false;
    if (!this.portraitMode && this.pathStack !== undefined) {
      this.pushChild('video', new VideoOpenParam(card.bvid, card.aid, card.cid));
      return;
    }
    this.briefExpanded = false;
    this.resetTab();
    this.videoParam = new VideoOpenParam(card.bvid, card.aid, card.cid);
    this.loadDetail();
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
  }

  private async onSettingsChanged(key: string, value: number | boolean | string): Promise<void> {
    if (key === 'quality') {
      this.showHud('清晰度已切换，正在重载');
      await this.loadPlayUrl();
    } else if (key === 'longPressSpeed' && typeof value === 'number') {
      this.showHud(`长按倍速 ${value.toFixed(2)}x`);
    } else if (key === 'danmakuOn') {
      // 设置面板里重新打开：之前关着时没拉列表，这里补一次
      if (value === true && this.danmakuList.length === 0 && this.videoParam.cid > 0) {
        this.loadDanmaku();
      }
    } else if (key === 'subtitleOn') {
      // 设置面板里开关字幕：打开就现拉，关掉立刻清屏
      if (value === true) {
        this.loadSubtitles();
      } else {
        this.subtitleRequestKey = '';
        this.subtitleItems = [];
        this.subtitleText = '';
      }
    } else if (key === 'filterRecommend') {
      // 过滤词改了：下方推荐与结束态推荐卡都按新词重拉
      this.loadRecommendList(this.videoParam.bvid);
      if (this.showRecommendCard) {
        this.loadRecommendCard();
      }
      this.showHud('推荐过滤已更新');
    } else if (key === 'filterDanmaku') {
      // 弹幕过滤词是逐帧读取的，清一下屏上已存在的即可立即见效
      this.danmakuActive = [];
      this.showHud('弹幕过滤已更新');
    }
    this.showControls();
  }

  // ---------------- UI ----------------

  @Builder
  topBar() {
    Row({ space: 8 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(20)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(17)
      .onClick(() => {
        this.onBack();
      })

      // 一键回首页：推荐视频层层压栈后，不必一层层返回
      Row() {
        SymbolGlyph($r('sys.symbol.house'))
          .fontSize(17)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(17)
      .onClick(() => {
        this.goHome();
      })

      Blank()

      // 分享（调起系统分享面板）
      Row() {
        SymbolGlyph($r('sys.symbol.share'))
          .fontSize(17)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(17)
      .onClick(() => {
        this.shareVideo();
      })

      // 悬浮窗（xfcb 白色填充，与其他按钮同用 scrim 半透明圆底）
      Row() {
        Image($r('app.media.xfcb'))
          .width(18)
          .height(18)
          .objectFit(ImageFit.Contain)
          .draggable(false)
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(17)
      .onClick(() => {
        this.enterPiP();
      })
    }
    .width('100%')
    .height(PLAYER_BAR_HEIGHT + this.topSafe())
    // 画布压到状态栏下面了，返回键与标题要让开状态栏，否则会和时间 / 电量挤在一行
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 4 + this.topSafe() })
    .alignItems(VerticalAlign.Center)
  }

  /** 状态栏占位：全屏时系统栏已隐藏；不沉浸时那一条由增量色块本身占住，控件不用再让 */
  private topSafe(): number {
    if (this.fullscreen) {
      return 0;
    }
    return this.topImmersive ? this.topInset : 0;
  }

  /** 关闭沉浸时顶部增量条的颜色 */
  private insetColor(): ResourceColor {
    return this.topInsetColor === 1 ? Color.White : Color.Black;
  }

  /** 状态栏文字 / 图标的明暗：压在黑底上用浅色，白色增量条上用深色 */
  private lightStatusBar(): boolean {
    // 竖屏连播 / 全屏时画布直接铺到屏幕上沿，状态栏压在视频画面上，固定用浅色；
    // 普通播放页按「顶部沉浸 / 增量条颜色」决定。
    return this.portraitMode || this.fullscreen || this.topImmersive || this.topInsetColor === 0;
  }

  /** 设置页改了沉浸 / 增量颜色：立刻同步状态栏图标明暗（窗口属性只在下发时生效） */
  private onTopStyleChanged(): void {
    if (this.fullscreen || this.mainWin === undefined || !this.pageVisible || !this.statusBarAlive) {
      return;
    }
    this.applyStatusBarContent(this.mainWin, this.lightStatusBar());
  }

  /**
   * 空降片段刻度（V2.2.1）：把片段画在滑轨上。slider 的 selected 色不支持下钻，
   * 所以在 Slider 下方叠一条 2px 的刻度线，按百分比定位到片段区间。
   */
  @Builder
  sbSegmentMarks(trackWidthPercent: number) {
    if (this.sbEnabled && this.sponsorSegments.length > 0 && this.durationMs > 0) {
      ForEach(this.sponsorSegments, (seg: SponsorSegment) => {
        Column()
          .width(`${((seg.endMs - seg.startMs) / this.durationMs * 100).toFixed(2)}%`)
          .height(2)
          .backgroundColor(SponsorCategory.color(seg.category))
          .margin({ left: `${(seg.startMs / this.durationMs * 100).toFixed(2)}%` })
      }, (seg: SponsorSegment) => seg.uuid)
    }
  }

  @Builder
  bottomBar() {
    // V2.2.3：非自动播放（手动起播）模式下底部控制条改走紧凑样式：少留一行间距、总高收窄，
    // 并在起始时间左侧加「暂停 / 播放」按钮，方便用户手动起播与暂停；双击等原手势不变。
    Column({ space: this.autoAllowed ? 4 : 0 }) {
      // 空降刻度线：叠在滑轨正下方，宽度与滑轨一致（两端时间文本占位各 ~34vp，用 layoutWeight 补齐）
      Row() {
        Text(this.formatMs(this.positionMs))
          .fontSize(11)
          .fontColor($r('app.color.text_on_media'))
          .opacity(0)
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .layoutWeight(1)
          Row() {
            this.sbSegmentMarks(100)
          }
          .layoutWeight(1)
        }
        .layoutWeight(1)
        Text(this.formatMs(this.durationMs))
          .fontSize(11)
          .fontColor($r('app.color.text_on_media'))
          .opacity(0)
      }
      Row({ space: this.autoAllowed ? 8 : 6 }) {
        // V2.2.3：手动起播模式的播放 / 暂停按钮（暂停中显示播放三角，播放中显示暂停双竖线）；
        // V2.2.6（需求 3.2）：竖屏 / 横屏的进度条左侧都常驻这一枚，不再只限于手动起播或全屏
        SymbolGlyph(this.playing ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_media')])
          .onClick(() => {
            this.togglePlay();
          })
        Text(this.formatMs(this.positionMs))
          .fontSize(11)
          .fontColor($r('app.color.text_on_media'))
        Slider({
        value: this.positionMs,
        min: 0,
        max: this.durationMs > 0 ? this.durationMs : 1,
        style: SliderStyle.OutSet
      })
        .selectedColor($r('app.color.brand_primary'))
        .trackColor($r('app.color.overlay'))
        .blockColor($r('app.color.text_on_media'))
        .trackThickness(2)
        .layoutWeight(1)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.dragging = mode !== SliderChangeMode.End;
          this.positionMs = value;
          this.positionRawMs = value;
          this.lastShownSec = Math.floor(value / 1000);
          // 弹幕跟着进度条走：拖动时立刻按新位置重排，松手 seek 后不用再等一次同步
          this.danmakuSetClock(value);
          if (mode === SliderChangeMode.End) {
            this.player.seek(value);
            this.showControls();
          }
        })
      Text(this.formatMs(this.durationMs))
        .fontSize(11)
        .fontColor($r('app.color.text_on_media'))
      // 播完后（停止推荐模式）控制条右侧出现「重播视频」，不必回到顶部再点一次播放
      if (this.playEnded) {
        Text('重播视频')
          .fontSize(11)
          .fontColor($r('app.color.text_on_media'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor($r('app.color.scrim'))
          .borderRadius(12)
          .margin({ right: 4 })
          .onClick(() => {
            this.replayVideo();
          })
      }
      SymbolGlyph(this.fullscreen || this.portraitMode
        ? $r('sys.symbol.arrow_down_right_and_arrow_up_left')
        : $r('sys.symbol.arrow_up_left_and_arrow_down_right'))
        .fontSize(17)
        .fontColor([$r('app.color.text_on_media')])
        .onClick(() => {
          if (this.fullscreen) {
            this.restorePortrait();
          } else if (this.portraitMode) {
            this.portraitMode = false;
            this.syncCanvasSize();
          } else {
            this.enterFullscreen();
          }
        })
    }
    .width('100%')
    .height(this.autoAllowed ? PLAYER_CTRL_HEIGHT + 20 : PLAYER_CTRL_HEIGHT + 10)
    .padding({
      left: this.autoAllowed ? PAGE_PADDING : 12,
      right: this.autoAllowed ? PAGE_PADDING : 12
    })
    .alignItems(VerticalAlign.Center)
    }
  }

  /**
   * 竖屏连播的画面盒几何。
   *
   * - 竖屏视频（高 > 宽）：宽度直接铺满屏幕，高度按真实比例算（`width * aspect`），从顶栏下方起排。
   *   不再按「顶栏下方 ~ 信息区上方」那段空间去压缩 —— 一压缩，9:16 的画面只剩约七成宽，
   *   两侧留出黑边，看起来像视频被缩小了；超出底部的那截由底部浮层（渐变转黑）盖住，与常见竖屏流的观感一致。
   * - 横屏视频：仍按 16:9 自然高度算，再把「顶栏下方 ~ 信息区上方」的剩余空间上下平分，避免贴在顶部晾一大片黑。
   */
  private portraitFrame(): PortraitFrame {
    const stage: number = this.stageH > 0 ? this.stageH : 780;
    const width: number = this.surfaceWidth > 0 ? this.surfaceWidth : 360;
    const aspect: number = this.videoAspect > 0 ? this.videoAspect : 9 / 16;
    const topLimit: number = this.topInset + PLAYER_BAR_HEIGHT + PORTRAIT_TOP_GAP;
    const natural: number = Math.round(width * aspect);

    if (aspect > 1.02) {
      // 屏宽定宽、等比定高：9:16 的片子高度会接近整屏，底部那一截自然落到浮层（渐变转黑）下面，
      // 顶部仍从顶栏下方起算，状态栏 / 返回图标不会压在亮画面上。
      const height: number = Math.min(natural, Math.round(stage));
      return new PortraitFrame(topLimit, height);
    }

    const room: number = Math.max(160, stage - PORTRAIT_BOTTOM_RESERVE - topLimit);
    const height: number = Math.min(Math.max(natural, 120), room);
    const top: number = topLimit + Math.max(0, Math.round((room - height) / 2));
    return new PortraitFrame(top, height);
  }

  /** 竖屏连播的画面盒高度；其它模式仍然铺满父容器 */
  private videoBoxHeight(): Length {
    if (!this.portraitMode || this.fullscreen) {
      return '100%';
    }
    return this.portraitFrame().height;
  }

  /** 竖屏连播画面盒距屏幕顶部的距离；其它模式不偏移 */
  private portraitVideoTop(): number {
    if (!this.portraitMode || this.fullscreen) {
      return 0;
    }
    return this.portraitFrame().top;
  }

  /** 画布 + 叠层控制（尺寸由外层决定，竖屏 16:9 / 竖屏摆放铺满 / 全屏铺满） */
  @Builder
  playerLayer() {
    Stack({ alignContent: this.portraitMode && !this.fullscreen ? Alignment.Top : Alignment.Center }) {
      // 画面视口：竖屏连播时它就是一个「画面盒」，上下切换的当前画面与上/下一条封面
      // 都在盒子里滑动，并被裁在盒内——不会再整屏铺一张封面，也不会冲进顶栏/底栏。
      // 其它模式视口就是整块画布，行为与原来一致。
      Stack({ alignContent: Alignment.Top }) {
        // 上一条的封面：下滑时从盒子上方滑进来
        if (this.portraitMode && !this.fullscreen && this.portraitDragY > 0 &&
          this.portraitPrevCover.length > 0) {
          Image(this.portraitPrevCover)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
            .translate({ y: this.portraitDragY - this.switchShift() })
        }

        Column() {
          Stack({ alignContent: Alignment.Center }) {
            XComponent({
              id: 'muli_video_canvas',
              type: XComponentType.SURFACE,
              controller: this.xController
            })
              .width('100%')
              .height('100%')
              .onLoad(() => {
                this.onSurfaceReady();
              })

            // P0-4：还原 / 切换时画布重挂的瞬间先铺最近一帧，避免黑屏
            if (this.restoringStill.length > 0) {
              Image(this.restoringStill)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Contain)
                .alt($r('app.color.bg_field'))
                .draggable(false)
            }

            // 画布首帧之前用封面占位，避免黑屏。
            // 这里用 Contain 而不是 Cover：b 站封面多是 16:10，Cover 会上下裁掉一截，
            // 叠在底部工具行上方时看起来就像「视频被白条盖住了」。
            // V2.2.3：手动起播等待态（已 prepared 但用户还没点播放）没有首帧，继续用封面占位，
            // 用户点了播放才让位给画布。
            if (this.restoringStill.length === 0 &&
              (!this.started || this.manualPending || this.playError.length > 0)) {
              Image(this.detail.cover)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Contain)
                .alt($r('app.color.bg_field'))
                .draggable(false)
            }

            // 弹幕层已移到外层 Stack（V2.2.3 补充）：竖屏连播时它要显示在视频区上方空白，
            // 不能跟着画面盒一起被裁剪 / 平移，见下方 Canvas 节点。

            // V2.2.2 补充：加载 / 缓冲提示。换片拉详情、起播等首帧、播放中网络缓冲、
            // 画面停帧自救期间都给出转圈，让用户分得清「在加载」还是「卡死了」。
            // 不拦截手势（点击 / 长按 / 滑动照常生效），出错时让位给错误层。
            // V2.2.3：manualPending 时播放器停在 prepared、不出首帧，videoBuffering 会一直为 true，
            // 那不是「在缓冲」—— 这一段交给封面 + 底部播放按钮，不要转圈。
            if (this.playError.length === 0 && (this.loading || !this.started || (this.videoBuffering && !this.manualPending))) {
              Column({ space: 8 }) {
                LoadingProgress()
                  .width(32)
                  .height(32)
                  .color($r('app.color.text_on_media'))
                Text(this.loading || !this.started ? '正在加载…' : '缓冲中…')
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_media'))
              }
              .padding({ left: 16, right: 16, top: 12, bottom: 10 })
              .borderRadius(12)
              .backgroundColor($r('app.color.scrim'))
              .hitTestBehavior(HitTestMode.None)
            }

            if (this.playError.length > 0) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
                  .fontSize(26)
                  .fontColor([$r('app.color.text_on_media')])
                Text(this.playError)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_media'))
                Text('点击重试')
                  .fontSize(12)
                  .fontColor($r('app.color.brand_primary'))
                  .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                  .backgroundColor($r('app.color.scrim'))
                  .borderRadius(14)
                  .onClick(() => {
                    this.playError = '';
                    this.loadPlayUrl();
                  })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.scrim'))
            }

            // CC 字幕（P0-3）：贴画面底部显示，控制条出现时上移避开；不拦截手势
            if (this.subtitleText.length > 0) {
              Column() {
                Text(this.subtitleText)
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_on_media'))
                  .textAlign(TextAlign.Center)
                  .lineHeight(22)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                  .backgroundColor($r('app.color.scrim'))
                  .borderRadius(6)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.End)
              .padding({
                left: 16,
                right: 16,
                bottom: this.controlsVisible && !this.portraitMode ? PLAYER_CTRL_HEIGHT + 22 : 14
              })
              .hitTestBehavior(HitTestMode.None)
            }
          }
          .width('100%')
          .height('100%')
        }
        .width('100%')
        .height('100%')
        // 竖屏连播：当前画面跟随手指上下移动（其它模式恒为 0）
        .translate({ y: this.portraitMode && !this.fullscreen ? this.portraitDragY : 0 })

        // 下一条的封面：上滑时从盒子下方滑进来
        if (this.portraitMode && !this.fullscreen && this.portraitDragY < 0 &&
          this.portraitNextCover.length > 0) {
          Image(this.portraitNextCover)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
            .translate({ y: this.portraitDragY + this.switchShift() })
        }
      }
      .width('100%')
      .height(this.videoBoxHeight())
      .margin({ top: this.portraitVideoTop() })
      .backgroundColor(Color.Black)
      .clip(true)

      // 弹幕层（V2.2.3 补充）：竖屏连播时画布放在视频区上方的空白里 —— 从状态栏下沿
      // 起算（0）到视频区顶部（100%），不再跟着画面盒被裁剪；其余模式仍铺满画面区域。
      // 不拦截手势。
      Canvas(this.danmakuCtx)
        .width('100%')
        .height(this.portraitMode && !this.fullscreen
          ? Math.max(1, this.portraitVideoTop() - this.topInset) : '100%')
        .margin({ top: this.portraitMode && !this.fullscreen ? this.topInset : 0 })
        .onReady(() => {
          this.danmakuReady = true;
        })
        .onAreaChange((oldValue: Area, newValue: Area) => {
          const width: number = Number(newValue.width);
          const height: number = Number(newValue.height);
          if (width > 0 && height > 0) {
            this.danmakuWidth = width;
            this.danmakuHeight = height;
            this.danmakuReady = true;
            console.info(`MuLiDanmaku area w=${width} h=${height} pos=${newValue.position.x},${newValue.position.y} global=${newValue.globalPosition.x},${newValue.globalPosition.y} fs=${this.fullscreen} pm=${this.portraitMode} inset=${this.topInset}`);
          }
        })
        .hitTestBehavior(HitTestMode.None)

      // 控制层：4s 无操作自动隐藏。竖屏连播模式不再复用这套控制条，
      // 顶栏 / 进度条 / 操作行改由独立的底部浮层承载，避免两套进度条和顶栏重复。
      if (this.controlsVisible && !this.portraitMode) {
        Column() {
          this.topBar()

          // 中央播放图标只作暂停态视觉提示，不绑 onClick：
          // 暂停/继续统一交给 GestureGroup 的双击分支，单击只切换控制条（隐藏/显示 UP 区），
          // 否则单击空白想收起 UP 区时会被这里的 onClick 判成暂停（手势冲突）。
          Column() {
            // V2.2.3：开头加载 / 手动起播等待（未点过播放）时不显示中央播放图标 ——
            // 它原本会和开头的加载转圈叠在一起；开始播过之后，暂停 / 缓冲再显示它作暂停态提示。
            if (!this.playing && this.started && this.playError.length === 0 && !this.loading
              && !this.manualPending && !this.videoBuffering) {
              SymbolGlyph($r('sys.symbol.play_circle_fill'))
                .fontSize(54)
                .fontColor([$r('app.color.text_on_media')])
            }
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .hitTestBehavior(HitTestMode.None)

          if (this.started) {
            this.bottomBar()
          } else {
            Row()
              .width('100%')
              .height(PLAYER_CTRL_HEIGHT + 20)
          }
        }
        .width('100%')
        .height('100%')
        .transition({ type: TransitionType.Insert, opacity: 0 })
        .transition({ type: TransitionType.Delete, opacity: 0 })
      }

      // 迷你进度条：无操作把界面收干净后，只在视频区域最低边留这一条。
      // 竖屏连播模式由独立底部浮层的固定进度条承载，不需要这条迷你进度条。
      if (!this.controlsVisible && this.prefs.miniProgress && this.started && !this.portraitMode && !this.playerLocked) {
        Column() {
          Blank()
          Progress({
            value: this.positionMs,
            total: this.durationMs > 0 ? this.durationMs : 1,
            type: ProgressType.Linear
          })
            .width('100%')
            .height(2)
            .color($r('app.color.brand_primary'))
            .backgroundColor($r('app.color.overlay'))
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
      }

      // 手势 HUD
      if (this.hudVisible) {
        Row() {
          Text(this.hudText)
            .fontSize(13)
            .fontColor($r('app.color.text_on_media'))
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        }
        .backgroundColor($r('app.color.scrim'))
        .borderRadius(16)
        // 竖屏连播里 Stack 是顶对齐，HUD 原本会顶到状态栏；下移到画面盒上沿附近
        .margin({ top: this.portraitMode && !this.fullscreen ? this.portraitFrame().top + 12 : 0 })
      }

    }
    .width('100%')
    .height('100%')
    // 手势组：单击显示/隐藏控制条，双击播放暂停（Exclusive 避免互相抢占）
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction(() => {
        this.togglePlay();
      }),
      TapGesture().onAction(() => {
        // 竖屏连播：控制条已移除，单击只切换 up 信息 + 视频名称的显隐；
        // 顶栏、固定进度条、操作行不受影响。其余模式仍切控制条。
        if (this.portraitMode && !this.fullscreen) {
          this.portraitInfoVisible = !this.portraitInfoVisible;
        } else {
          this.toggleControls();
        }
      })
    ))
    // 水平：快进快退（每档 5s，松手跳转）
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 20 })
      .onActionStart(() => {
        this.onSeekStart();
      })
      .onActionUpdate((event: GestureEvent) => {
        this.onSeekUpdate(event);
      })
      .onActionEnd(() => {
        this.onSeekEnd();
      }))
    // 垂直：左侧亮度 / 右侧音量 / 竖屏连播下半屏上下切换视频
    // distance 调到 10：原来 20vp 的起手阈值会让手指先「空走」一段，切换显得迟钝
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 10 })
      .onActionStart((event: GestureEvent) => {
        this.onVerticalStart(event);
      })
      .onActionUpdate((event: GestureEvent) => {
        this.onVerticalUpdate(event);
      })
      .onActionEnd((event: GestureEvent) => {
        this.onVerticalEnd(event);
      }))
    // 长按：加速播放
    .gesture(LongPressGesture({ repeat: true, duration: 500 })
      .onAction(() => {
        this.onHoldSpeed();
      })
      .onActionEnd(() => {
        this.onHoldSpeedEnd();
      }))
  }

  /**
   * 竖屏连播切换的位移距离：就是画面盒的高度。
   *
   * 切换时只有画面盒里的内容上下滑一屏，上一条正好滑出盒子、下一条正好滑进来；
   * 原来用整屏高度，等于让整页（含底栏）一起飞出屏幕，才会出现「一拖动就整屏黑/闪封面」。
   */
  private switchShift(): number {
    if (this.portraitMode && !this.fullscreen) {
      return Math.max(60, this.portraitFrame().height);
    }
    return this.stageH > 0 ? this.stageH : (this.pageH > 0 ? this.pageH : 1000);
  }

  // ---------------- 竖屏化视频（9:16）在横屏区的展示 ----------------

  /** 当前这条是不是竖屏视频（高 > 宽） */
  private isVerticalVideo(): boolean {
    return this.videoAspect > 1.02;
  }

  /**
   * 是否允许把画面往下拉、撑高后进竖屏。
   *
   * V2.1.0 修正：这里不再看「竖屏视频展示」开关。那个开关只负责推荐流里要不要混排竖屏视频，
   * 和「这条视频能不能拉进竖屏」无关；之前挂在开关上，关着开关时任何竖屏视频都拖不动
   * 工具行那颗箭头，从搜索进来看竖屏视频就永远进不了竖屏模式。
   */
  private canExpandVertical(): boolean {
    return !this.fullscreen && !this.portraitMode && this.isVerticalVideo();
  }

  /** 拉伸上限：整屏的 80%，把下方推荐压下去但不吃掉 */
  private displayMax(): number {
    const stage: number = this.stageH > 0 ? this.stageH : 780;
    return Math.max(this.canvasHeight, Math.round(stage * VERTICAL_MAX_STAGE_RATIO));
  }

  /** 横屏区画布高度：16:9 基准 + 用户拉高的量，夹在基准与上限之间 */
  private normalCanvasHeight(): number {
    if (!this.canExpandVertical()) {
      return this.canvasHeight;
    }
    const target: number = this.canvasHeight + Math.max(0, this.displayExtra);
    return Math.min(Math.max(target, this.canvasHeight), this.displayMax());
  }

  private onDisplayDragUpdate(dy: number): void {
    const max: number = this.displayMax();
    this.displayExtra = Math.min(Math.max(0, this.displayDragBase + dy), max - this.canvasHeight);
  }

  /** 松手：拉到底直接进竖屏模式，否则停手位置就地保留（最小回落到 16:9） */
  private onDisplayDragEnd(): void {
    const height: number = this.normalCanvasHeight();
    const stage: number = this.stageH > 0 ? this.stageH : 780;
    if (height >= stage * VERTICAL_ENTER_RATIO) {
      this.displayExtra = 0;
      this.toast('已进入竖屏模式');
      this.togglePortraitMode();
      return;
    }
    if (height < this.canvasHeight + 24) {
      this.displayExtra = 0;
      return;
    }
    this.showHud(`画面已放大到 ${Math.round(height)}`);
  }

  /** 一键回首页：整条播放栈清掉（连点多个推荐视频后不用一层层返回） */
  private goHome(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.clear();
    }
  }


  /**
   * 竖屏连播浮层：盖在视频区上方的独立图层（视频在下、浮层在上）。
   * - 顶栏固定显示，不随点击隐藏；
   * - 底部四块：up 信息 + 视频名称点击屏幕时隐藏/恢复，固定进度条 + 操作行始终显示；
   * - 顶栏与底部之间不渲染任何组件（SpaceBetween 留空），点击可穿透到视频手势。
   */
  @Builder
  portraitOverlay() {
    Column() {
      this.portraitTopBar()

      // 播完（停止推荐）：画面里已经是「结束态推荐卡」，底部这几块（up 信息 / 进度条 / 操作行）
      // 一起让位，否则两套按钮会叠在一起；顶栏保留，返回与回首页仍然可点。
      if (!this.playEnded) {
        Column() {
          if (this.portraitInfoVisible) {
            this.portraitInfoOverlay()
          }
          // 进度条固定显示，位于简介区与操作行之间（与普通播放区同款可拖动 Slider）
          this.portraitProgressBar()
          this.portraitActionBar()
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    // 浮层挂在展开到屏幕上沿的根 Stack 下，不像主 Column 那样自带状态栏 padding。
    // 这里补上等价避让：沉浸时状态栏透明浮在画面上、非沉浸时是增量条，两种都要让开一个状态栏高度。
    .padding({ top: this.fullscreen ? 0 : this.topInset })
    .justifyContent(FlexAlign.SpaceBetween)
    // 切换时只让画面盒里的内容上下滑，顶栏与底部四块保持不动（整页飞出去会晃眼）
    // 容器自身不拦截点击，让视频区的单击/滑动手势能穿透（顶栏与底部子组件仍可点）
    .hitTestBehavior(HitTestMode.Transparent)
  }

  /** 工具行的页签文字：选中态用品牌色 + 加粗，与参考图一致 */
  @Builder
  infoTabText(label: string, key: string, index: number) {
    Text(label)
      .fontSize(14)
      .fontWeight(this.infoTab === key ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.infoTab === key ? $r('app.color.brand_primary') : $r('app.color.text_secondary'))
      .onClick(() => {
        this.switchTab(index);
      })
  }

  // ==================== 竖屏连播沉浸模式（参考 Pilihos verticalExpanded） ====================

  /** 竖屏顶部操作栏：返回 / 悬浮窗(占位) / 分享(系统分享) / 设置(底部弹窗) */
  @Builder
  portraitTopBar() {
    Row() {
      // 返回
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(20)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.onBack();
      })

      // 一键回首页：连播一路滑下来以后直接清栈回去
      Row() {
        SymbolGlyph($r('sys.symbol.house'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.goHome();
      })

      Blank()

      // 全屏（横屏）：与普通播放页的展开按钮同一个入口，退出全屏回到连播
      Row() {
        SymbolGlyph($r('sys.symbol.arrow_up_left_and_arrow_down_right'))
          .fontSize(17)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.enterFullscreenFromPortrait();
      })

      // 悬浮窗（进系统画中画；图标用素材 xfcb.svg，白色填充；与其他按钮同用半透明圆底，不再单独铺白底）
      Row() {
        Image($r('app.media.xfcb'))
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
          .draggable(false)
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.enterPiP();
      })

      // 分享（调起系统分享面板）
      Row() {
        SymbolGlyph($r('sys.symbol.share'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.shareVideo();
      })

      // 设置（底部弹窗，内容与播放区设置面板一致）
      Row() {
        SymbolGlyph($r('sys.symbol.gearshape'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(TOP_ICON_CHIP_BG ? $r('app.color.scrim') : Color.Transparent)
      .borderRadius(18)
      .onClick(() => {
        this.openSheet(SHEET_SETTINGS);
      })
    }
    .width('100%')
    .height(PLAYER_BAR_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .alignItems(VerticalAlign.Center)
  }

  /** 系统半模态的内容分发：一个 bindSheet 按 sheetKind 承载面板（收藏夹 / 投币 / 播放设置 / 评论长按 / 合集选集） */
  @Builder
  sheetContent() {
    if (this.sheetKind === SHEET_FAV) {
      this.favoriteSheet()
    } else if (this.sheetKind === SHEET_COIN) {
      // V2.2.1 投币面板：横竖屏共用
      this.coinSheet()
    } else if (this.sheetKind === SHEET_SETTINGS) {
      this.portraitSettingsSheet()
    } else if (this.sheetKind === SHEET_COMMENT) {
      this.commentActionSheet()
    } else if (this.sheetKind === SHEET_COPY_COMMENT) {
      this.freeCopyCommentSheet()
    } else if (this.sheetKind === SHEET_SEASON) {
      this.seasonSheet()
    }
  }

  /**
   * 收藏夹选择面板（横竖屏共用，由系统半模态承载）。
   *
   * 参考 Pilihub / b 站 App 的收藏面板：两列封面墙 + 右上角勾选圈。
   * 勾选先记在本机，点「确定」才一次提交——一条视频可以同时收进好几个夹，
   * 取消某个夹的勾选就是把它移出，不像以前那样点一下立刻发一次请求。
   */
  @Builder
  favoriteSheet() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('收藏到')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(this.favSummary())
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        if (this.favFolders.length > 0 && !this.favLoading) {
          Text(this.allFavChecked() ? '全不选' : '全选')
            .fontSize(13)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 10, right: 2, top: 6, bottom: 6 })
            .onClick(() => {
              this.toggleAllFav();
            })
        }
      }
      .width('100%')
      .height(46)
      .alignItems(VerticalAlign.Center)

      if (this.favLoading) {
        Column({ space: 8 }) {
          LoadingProgress()
            .width(24)
            .height(24)
            .color($r('app.color.text_tertiary'))
          Text('正在读取收藏夹')
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.favFolders.length === 0) {
        Column({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.bookmark'))
            .fontSize(30)
            .fontColor([$r('app.color.text_tertiary')])
          Text('还没有收藏夹')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
          Text('先到网页端创建一个收藏夹，再回来收藏')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.favFolders, (folder: FavFolder) => {
            GridItem() {
              this.favFolderCard(folder)
            }
          }, (folder: FavFolder) => `fav_${folder.id}_${folder.cover.length > 0 ? 1 : 0}`)
        }
        .columnsTemplate('1fr 1fr')
        .columnsGap(10)
        .rowsGap(12)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')

        Row({ space: 10 }) {
          Text('取消')
            .fontSize(15)
            .fontColor($r('app.color.text_secondary'))
            .textAlign(TextAlign.Center)
            .height(44)
            .layoutWeight(1)
            .borderRadius(22)
            .backgroundColor($r('app.color.bg_field'))
            .onClick(() => {
              this.closeSheet();
            })

          Text(this.favBusy ? '保存中…' : '确定')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .textAlign(TextAlign.Center)
            .height(44)
            .layoutWeight(1)
            .borderRadius(22)
            .backgroundColor(this.favBusy ? $r('app.color.text_tertiary') : $r('app.color.brand_primary'))
            .onClick(() => {
              this.submitFavChecks();
            })
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 2, bottom: 16 })
  }

  /** 收藏面板里的一张夹卡片：封面 + 右上角勾选圈 + 名称 / 数量 */
  @Builder
  favFolderCard(folder: FavFolder) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        if (folder.cover.length > 0) {
          Image(folder.cover)
            .width('100%')
            .height(FOLDER_COVER_H)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
        } else {
          // 没设过封面的夹：用夹名首字 + 按 id 取的渐变色块，比一块灰底好看，也一眼能分开
          Column() {
            Text(this.folderInitial(folder))
              .fontSize(26)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .opacity(0.92)
          }
          .width('100%')
          .height(FOLDER_COVER_H)
          .justifyContent(FlexAlign.Center)
          .linearGradient({
            angle: 135,
            colors: [[this.folderTint(folder.id, false), 0.0], [this.folderTint(folder.id, true), 1.0]]
          })
        }

        Row() {
          if (this.isFolderChecked(folder)) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(12)
              .fontColor([$r('app.color.text_on_brand')])
          }
        }
        .width(20)
        .height(20)
        .justifyContent(FlexAlign.Center)
        .borderRadius(10)
        .backgroundColor(this.isFolderChecked(folder) ? $r('app.color.brand_primary') : '#66FFFFFF')
        .border({
          width: this.isFolderChecked(folder) ? 0 : 1.5,
          color: Color.White
        })
        .margin({ top: 6, right: 6 })
      }
      .width('100%')
      .height(FOLDER_COVER_H)
      .borderRadius(10)
      .clip(true)

      Column({ space: 1 }) {
        Text(folder.title)
          .fontSize(12.5)
          .fontWeight(this.isFolderChecked(folder) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${folder.count} 个视频`)
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 2, right: 2, top: 6 })
    }
    .width('100%')
    .onClick(() => {
      this.toggleFolderCheck(folder);
    })
  }

  /**
   * 空封面卡片的主色。
   * 收藏夹接口（created/list-all）根本不返回封面字段，所以只能自绘：
   * 按夹 id 散列到一组柔和色里，同一账号每次进来颜色固定。
   * 注意不能直接 id % n——这些 id 末位高度相似，取模会全部落到同一个颜色上。
   */
  private folderTint(id: number, deep: boolean): string {
    const light: Array<string> = ['#FF8FB0', '#9A88FF', '#6BA6FF', '#4FD2B4', '#FFB273'];
    const dark: Array<string> = ['#F2547F', '#6B4FE0', '#2F72D8', '#1E9B84', '#E8802F'];
    const pool: Array<string> = deep ? dark : light;
    // 用「各位数字之和」散列：相邻收藏夹的 id 只差最后几位，取模容易撞色
    let sum: number = 0;
    let value: number = Math.abs(id);
    while (value > 0) {
      sum += value % 10;
      value = Math.floor(value / 10);
    }
    return pool[sum % pool.length];
  }

  /** 空封面卡片上显示的首字（中文一个字、英文取前两个字符） */
  private folderInitial(folder: FavFolder): string {
    const title: string = folder.title.trim();
    if (title.length === 0) {
      return '收';
    }
    return title.substring(0, 1);
  }

  /** 收藏面板副标题：已选几个 */
  private favSummary(): string {    const picked: number = this.favChecked.length;
    return picked > 0 ? `已选 ${picked} 个收藏夹` : '选择要收进的收藏夹';
  }

  private allFavChecked(): boolean {
    return this.favFolders.length > 0 && this.favChecked.length >= this.favFolders.length;
  }

  private toggleAllFav(): void {
    if (this.allFavChecked()) {
      this.favChecked = [];
      return;
    }
    const ids: Array<number> = [];
    for (let i = 0; i < this.favFolders.length; i++) {
      ids.push(this.favFolders[i].id);
    }
    this.favChecked = ids;
  }

  /**
   * 竖屏「设置」：系统半模态承载（内容与播放区设置面板一致）。
   *
   * module.json5 已声明 ohos.arkui.UIMaterial.state = enable，bindSheet 属于默认吃沉浸光感的组件：
   * 面板由系统绘制（圆角、拖动条、蒙层、材质都在系统侧），所以这里既不铺背景色、也不加底部安全区。
   */
  @Builder
  portraitSettingsSheet() {
    Column() {
      // 只留标题：V2.1.3 按规格去掉右上角关闭按钮，收起靠下拉手势 / 点面板外空白
      Row() {
        Text('播放设置')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Center)

      Scroll() {
        PlayerSettingsPanel({
          prefs: $prefs,
          // V2.1.9：竖屏面板用竖屏口径——播放模式显示 3 项，默认随机连播不显示
          isPortrait: true,
          onChanged: (key: string, value: number | boolean | string): void => {
            this.onSettingsChanged(key, value);
          },
          onShare: (): void => {
            this.shareVideo();
          },
          onReduce: (): void => {
            this.reduceCurrentVideo();
          },
          // V2.2.1：空降助手「去配置」/ 字幕「去配置」跳 我的-设置-辅助功能
          onOpenAccessibility: (): void => {
            this.openAccessibilitySettings();
          }
        })
      }
      .scrollBar(BarState.Off)
      .width('100%')
      // 用固定 vp 而不是百分比：面板按内容自适应高度时，百分比会解析成整屏，内容反而溢出面板
      .constraintSize({ maxHeight: 470 })
      .align(Alignment.Top)
    }
    .width('100%')
    // 底部留出手势条：面板按内容自适应高度时，系统不会替内容让开安全区
    .padding({ left: 16, right: 16, top: 2, bottom: 12 + this.bottomInset })
  }

  /**
   * 评论长按操作面板（底部弹窗）。
   *
   * 复制评论 = 把正文放进系统剪贴板（表情保留 `[doge]` 原始标记，和 b 站一致）；
   * 分享评论 / 举报评论 先做占位；
   * 最后一项「删隐评论」按作者判断：自己发的是走服务端删除，别人的是只写本地黑名单（仅自己不可见）。
   * V2.1.8 反馈：所有项统一为「xx评论」格式。
   */
  @Builder
  commentActionSheet() {
    Column() {
      // 评论预览：让人确认自己长按的是哪一条
      Text(this.sheetComment.message.length > 0 ? this.sheetComment.message : '（无正文）')
        .width('100%')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })

      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)

      // V2.1.8 反馈：文案统一为「xx评论」格式，与「删隐评论」一致，
      // 不再出现「复制 / 分享 / 举报」这类不带「评论」后缀的项。
      // V2.1.9：复制拆成「复制全部」与「自由复制」——后者让用户自己框选要复制的内容与长度。
      this.commentSheetAction('复制全部评论', false, () => {
        this.copyComment();
      })
      this.commentSheetAction('自由复制评论', false, () => {
        this.openFreeCopyComment();
      })
      this.commentSheetAction('分享评论', false, () => {
        this.shareComment();
      })
      this.commentSheetAction('举报评论', false, () => {
        this.toast('举报入口待接入');
      })
      this.commentSheetAction('删隐评论', true, () => {
        this.deleteOrHideComment();
      })

      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)
        .margin({ top: 4 })

      this.commentSheetAction('取消', false, () => {
        // 只关面板
      })
    }
    .width('100%')
    .padding({ bottom: 6 })
    .clip(true)
  }

  /**
   * V2.1.9：自由复制评论面板。
   * 正文用 .copyOption(LocalDevice) 打开系统选词菜单，用户长按后自己拖动把手选择要复制的内容与长度；
   * 应用不直接写剪贴板，选中内容由系统复制/分享菜单处理，做到「用户自定义复制文本内容和长度」。
   */
  @Builder
  freeCopyCommentSheet() {
    Column() {
      Text('自由复制评论')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 16, bottom: 10 })

      Text('长按下方文字，拖动选择要复制的内容')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ bottom: 12 })

      Scroll() {
        Text(this.sheetComment.message)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.LocalDevice)
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding(16)
      }
      .scrollBar(BarState.Auto)
      .constraintSize({ maxHeight: '50%' })

      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)

      this.commentSheetAction('完成', false, () => {
        // 只关面板，复制已由系统选词菜单完成
      })
    }
    .width('100%')
    .padding({ bottom: 6 })
    .clip(true)
  }

  /** 长按面板里的一行操作 */
  @Builder
  commentSheetAction(label: string, danger: boolean, action: () => void) {
    Text(label)
      .width('100%')
      .textAlign(TextAlign.Center)
      .fontSize(15)
      .fontColor(danger ? $r('app.color.danger') : $r('app.color.text_primary'))
      .padding({ top: 15, bottom: 15 })
      .onClick(() => {
        this.closeSheet();
        action();
      })
  }

  /** 竖屏视频下方独立信息区：UP 信息 + 简介（占据视频与操作栏之间的空位） */
  @Builder
  portraitInfoOverlay() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        if (this.detail.authorFace.length > 0) {
          Image(this.detail.authorFace)
            .width(38)
            .height(38)
            .borderRadius(19)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
            .onClick(() => {
              this.openAuthor();
            })
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
              .fontSize(38)
              .fontColor([$r('app.color.text_on_media')])
          }
          .width(38)
          .height(38)
        }

        Column({ space: 3 }) {
          Text(this.detail.authorName.length > 0 ? this.detail.authorName : 'UP 主')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_media'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.detail.followerText.length > 0) {
            Text(`${this.detail.followerText} 粉丝`)
              .fontSize(10)
              .fontColor($r('app.color.text_on_media'))
              .opacity(0.72)
              .maxLines(1)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: 3 }) {
          SymbolGlyph(this.authorFollowed ? $r('sys.symbol.checkmark') : $r('sys.symbol.plus'))
            .fontSize(12)
            .fontColor([this.authorFollowed ? $r('app.color.text_secondary') : $r('app.color.brand_primary')])
          Text(this.authorFollowed ? '已关注' : '关注')
            .fontSize(13)
            .fontColor(this.authorFollowed ? $r('app.color.text_secondary') : $r('app.color.brand_primary'))
        }
        .padding({ left: 10, right: 14, top: 6, bottom: 6 })
        .backgroundColor(this.authorFollowed ? $r('app.color.bg_field') : $r('app.color.brand_tint'))
        .borderRadius(15)
        .onClick(() => {
          this.toggleAuthorFollow();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.detail.title.length > 0) {
        Text(this.detail.title)
          .fontSize(12)
          .fontColor($r('app.color.text_on_media'))
          .opacity(0.88)
          .maxLines(this.portraitDescExpanded ? 12 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .onClick(() => {
            this.portraitDescExpanded = !this.portraitDescExpanded;
          })
      }
      // V2.1.6：竖屏简介下方挂同一张合集卡，点开还是那个选集面板
      this.portraitSeasonCard()
    }
    .width('100%')
    // 竖屏画面现在铺满屏宽、会一直伸到信息区后面：这里改用「透明 → 黑」的渐变收口，
    // 视频边缘不会被一块纯黑硬切出一条横线，文字也仍然压得住。
    .padding({ left: 16, right: 16, top: 30, bottom: 10 })
    .linearGradient({
      angle: 180,
      colors: [['#00000000', 0.0], ['#99000000', 0.28], ['#CC000000', 0.58], ['#E6000000', 1.0]]
    })
  }

  /**
   * 竖屏点赞项。
   *
   * 单独写一个 Builder 而不是复用 portraitActionCount：@Builder 的值传参不会随状态刷新，
   * 点赞态与数字必须在 Builder 内部直接读 @State，点完才会立刻变色。
   */
  @Builder
  likePortraitItem() {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.hand_thumbsup'))
          .fontSize(24)
          .fontColor([this.liked ? $r('app.color.brand_primary') : $r('app.color.text_on_media')])
        // V2.2.3 补充：长按三连的绕圈进度环，圈满触发，中途松手取消
        if (this.tripleHoldActive) {
          Progress({ value: this.tripleHoldPct, total: 100, type: ProgressType.Ring })
            .width(36)
            .height(36)
            .style({ strokeWidth: 2 })
            .color($r('app.color.brand_primary'))
        }
      }
      Text(this.likeTextUi.length > 0 ? this.bareCount(this.likeTextUi) : '赞')
        .fontSize(9)
        .fontColor(this.liked ? $r('app.color.brand_primary') : $r('app.color.text_on_media'))
        .opacity(this.liked ? 1 : 0.85)
        .maxLines(1)
    }
    .width(40)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      if (this.suppressLikeClick) {
        this.suppressLikeClick = false;
        return;
      }
      this.toggleLike();
    })
    // 长按点赞：绕圈走满触发一键三连（点赞 + 投 1 币 + 收藏到默认夹），中途松手取消
    .gesture(LongPressGesture({ repeat: false, duration: 300 })
      .onAction(() => {
        this.startTripleHold();
      })
      .onActionEnd(() => {
        this.cancelTripleHold();
      })
      .onActionCancel(() => {
        this.cancelTripleHold();
      }))
  }

  /** 竖屏操作行里的收藏项：与横屏同源，已收藏时常亮 */
  @Builder
  favPortraitItem() {
    Column({ space: 3 }) {
      SymbolGlyph($r('sys.symbol.star'))
        .fontSize(24)
        .fontColor([this.favored ? $r('app.color.brand_primary') : $r('app.color.text_on_media')])
      Text(this.detail.favText.length > 0 ? this.bareCount(this.detail.favText) : '藏')
        .fontSize(9)
        .fontColor(this.favored ? $r('app.color.brand_primary') : $r('app.color.text_on_media'))
        .opacity(this.favored ? 1 : 0.85)
        .maxLines(1)
    }
    .width(40)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      this.openFavSheet();
    })
  }

  /** 竖屏底部操作行：弹幕输入 + 互动图标横排 + 底部细进度线（黑底，参考 Pilihos） */
  @Builder
  portraitActionBar() {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        // 弹幕输入框（弹幕开关并入最右侧）
        Row() {
          SymbolGlyph($r('sys.symbol.waveform_bubble'))
            .fontSize(15)
            .fontColor([$r('app.color.text_tertiary')])
          Text('发弹幕')
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
            .layoutWeight(1)
            .margin({ left: 6 })
            .onClick(() => {
              this.openDanmakuComposer();
            })
          SymbolGlyph($r('sys.symbol.waveform_bubble'))
            .fontSize(16)
            .fontColor([this.prefs.danmakuOn
              ? $r('app.color.brand_primary') : $r('app.color.text_tertiary')])
            .onClick(() => {
              this.toggleDanmaku();
            })
        }
        .height(38)
        .layoutWeight(1)
        .padding({ left: 12, right: 10 })
        .backgroundColor($r('app.color.overlay'))
        .borderRadius(17)
        .alignItems(VerticalAlign.Center)

        this.likePortraitItem()
        this.portraitActionCount($r('sys.symbol.medal'),
          this.detail.coinText.length > 0 ? this.bareCount(this.detail.coinText) : '币', () => {
            // V2.2.1：竖屏操作行的币按钮同样打开投币面板
            this.openCoinSheet();
          }, $r('app.media.toubi'))
        this.favPortraitItem()
        // 评论：退出竖屏连播，回到普通播放页并直接切到评论区
        this.portraitActionCount($r('sys.symbol.message'),
          this.detail.replyText.length > 0 ? this.bareCount(this.detail.replyText) : '评',
          () => {
            this.exitPortraitToComments();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 8 + this.bottomInset })
    }
    .width('100%')
    .backgroundColor(Color.Black)
  }

  /** 竖屏连播进度条：与普通播放区 bottomBar 同款可拖动 Slider，夹在简介区与操作行之间 */
  @Builder
  portraitProgressBar() {
    Row({ space: 8 }) {
      // V2.2.6（需求 3.2）：竖屏进度条左侧常驻暂停 / 播放按钮，与横屏底部控制条一致
      SymbolGlyph(this.playing ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
        .fontSize(18)
        .fontColor([$r('app.color.text_on_media')])
        .onClick(() => {
          this.togglePlay();
        })
      Text(this.formatMs(this.positionMs))
        .fontSize(11)
        .fontColor($r('app.color.text_on_media'))
      Slider({
        value: this.positionMs,
        min: 0,
        max: this.durationMs > 0 ? this.durationMs : 1,
        style: SliderStyle.OutSet
      })
        .selectedColor($r('app.color.brand_primary'))
        .trackColor($r('app.color.overlay'))
        .blockColor($r('app.color.text_on_media'))
        .trackThickness(2)
        .layoutWeight(1)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.dragging = mode !== SliderChangeMode.End;
          this.positionMs = value;
          this.positionRawMs = value;
          this.lastShownSec = Math.floor(value / 1000);
          // 弹幕跟着进度条走：拖动时立刻按新位置重排，松手 seek 后不用再等一次同步
          this.danmakuSetClock(value);
          if (mode === SliderChangeMode.End) {
            this.player.seek(value);
            this.showControls();
          }
        })
      Text(this.formatMs(this.durationMs))
        .fontSize(11)
        .fontColor($r('app.color.text_on_media'))
    }
    .width('100%')
    .height(PLAYER_CTRL_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    .backgroundColor(Color.Black)
  }

  /** 竖屏底部单个互动项（图标 + 数字）。action 传入则替换默认的占位 toast */
  @Builder
  portraitActionCount(icon: Resource, label: string, action?: () => void, imageIcon?: Resource) {
    Column({ space: 3 }) {
      if (imageIcon !== undefined) {
        Image(imageIcon)
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
          .fillColor($r('app.color.text_on_media'))
          .draggable(false)
      } else {
        SymbolGlyph(icon)
          .fontSize(24)
          .fontColor([$r('app.color.text_on_media')])
      }
      Text(label)
        .fontSize(9)
        .fontColor($r('app.color.text_on_media'))
        .opacity(0.85)
        .maxLines(1)
    }
    .width(40)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      if (action !== undefined) {
        action();
      } else {
        this.toast(`${label} 功能待接入`);
      }
    })
  }

  /** 工具行：左侧简介 / 评论 / 设置 · 正中竖屏连播入口 · 右侧弹幕输入（总开关并入其中） */
  @Builder
  actionBar() {
    Stack({ alignContent: Alignment.Center }) {
      Row() {
        Row({ space: 18 }) {
          this.infoTabText('简介', 'brief', 0)
          this.infoTabText('评论', 'comments', 1)
          this.infoTabText('设置', 'settings', 2)
        }

        Blank()

        // 弹幕输入与总开关合成一颗胶囊：开关就贴在输入框最右侧，不再单独占一个图标位
        Row() {
          Text('发一条弹幕')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .onClick(() => {
              this.openDanmakuComposer();
            })

          SymbolGlyph($r('sys.symbol.waveform_bubble'))
            .fontSize(16)
            .fontColor([this.prefs.danmakuOn
              ? $r('app.color.brand_primary') : $r('app.color.text_tertiary')])
            .onClick(() => {
              this.toggleDanmaku();
            })
        }
        .width(132)
        .height(30)
        .padding({ left: 12, right: 10 })
        .backgroundColor($r('app.color.bg_field'))
        .borderRadius(15)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 这一行的正中间：竖屏连播入口（下箭头 = 画面向下铺满，进入后变上箭头收起）。
      // V2.1.0：原「画面下方那条横线把手」已并入这颗箭头 ——
      //   轻点：立刻进出竖屏；按住往下拖：像拉把手一样把画面逐步撑高，拖到 76% 屏高松手即进竖屏。
      // 用互斥手势组（不是同时挂 onClick + PanGesture）：Tap 与 Pan 谁先成立谁生效，不会一下点两次。
      Row() {
        SymbolGlyph(this.portraitMode
          ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(16)
          // 画面已被拖高时箭头跟着变品牌色：既是「正在拉」的反馈，也提示还能继续拖
          .fontColor([!this.portraitMode && this.displayExtra > 0
            ? $r('app.color.brand_primary') : $r('app.color.text_secondary')])
      }
      .width(30)
      .height(30)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.bg_field'))
      .borderRadius(15)
      .gesture(GestureGroup(GestureMode.Exclusive,
        TapGesture({ count: 1 })
          .onAction(() => {
            this.togglePortraitMode();
          }),
        PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 6 })
          .onActionStart(() => {
            this.arrowDragging = false;
            this.displayDragBase = this.displayExtra;
          })
          .onActionUpdate((event: GestureEvent) => {
            // 只有竖屏化视频、且不在全屏 / 连播里，往下拖才有撑高画面的含义；其余情况只当点击
            if (!this.canExpandVertical() || this.playEnded) {
              return;
            }
            if (!this.arrowDragging && Math.abs(event.offsetY) >= 6) {
              this.arrowDragging = true;
            }
            if (this.arrowDragging) {
              this.onDisplayDragUpdate(event.offsetY);
            }
          })
          .onActionEnd(() => {
            if (!this.arrowDragging) {
              return;
            }
            this.arrowDragging = false;
            this.onDisplayDragEnd();
          })
          .onActionCancel(() => {
            if (this.arrowDragging) {
              this.arrowDragging = false;
              this.onDisplayDragEnd();
            }
          })))
      .accessibilityText(this.portraitMode
        ? '轻点退出竖屏模式' : '轻点进入竖屏模式，按住向下拖可逐步放大画面')
    }
    .width('100%')
    .height(ACTION_BAR_HEIGHT)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    // 用页面底色而不是纯白：纯白条紧贴视频下沿时，看起来像一层白膜盖住了画面
    .backgroundColor($r('app.color.bg_page'))
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  /** service 层的计数带「播放 / 弹幕」后缀，参考图只要数字 */
  private bareCount(text: string): string {
    return text.replace('播放', '').replace('弹幕', '');
  }

  private two(value: number): string {
    return value < 10 ? `0${value}` : `${value}`;
  }

  /** 参考图的绝对发布时间：2026-11-21 11:47 */
  private publishAbsolute(ts: number): string {
    if (!Number.isFinite(ts) || ts <= 0) {
      return '';
    }
    const date: Date = new Date(Math.floor(ts) * 1000);
    return `${date.getFullYear()}-${this.two(date.getMonth() + 1)}-${this.two(date.getDate())}`
      + ` ${this.two(date.getHours())}:${this.two(date.getMinutes())}`;
  }

  /** 作者副标题：粉丝 / 投稿（接口没拿到就退回评论数，避免出现空行） */
  private authorSubText(): string {
    const parts: Array<string> = [];
    if (this.detail.followerText.length > 0) {
      parts.push(`${this.detail.followerText} 粉丝`);
    }
    if (this.detail.archiveText.length > 0) {
      parts.push(`${this.detail.archiveText} 投稿`);
    }
    if (parts.length === 0) {
      const reply: string = this.detail.replyText.length > 0 ? this.detail.replyText : '0';
      return `${reply} 条评论`;
    }
    return parts.join(' · ');
  }

  /** 向关系接口核对作者关注态：未登录 / 失败时保持原值，不闪 */
  private async refreshAuthorFollow(): Promise<void> {
    const mid: number = this.detail.authorMid;
    if (mid <= 0) {
      return;
    }
    try {
      const followed: boolean = await SpaceService.isFollowing(mid);
      // 查询期间可能已经切到别的视频，旧结果不能盖掉新作者的状态
      if (mid === this.detail.authorMid) {
        this.authorFollowed = followed;
      }
    } catch (err) {
      console.info(`MuLiVideo author follow refresh failed: ${err}`);
    }
  }

  /** 作者栏关注 / 取关：乐观更新，失败回滚 */
  private async toggleAuthorFollow(): Promise<void> {
    const mid: number = this.detail.authorMid;
    if (mid <= 0) {
      this.toast('UP 主信息还没就绪');
      return;
    }
    if (this.authorFollowBusy) {
      return;
    }
    if (!AuthService.isLogin()) {
      this.toast('请先登录后再关注');
      return;
    }
    const next: boolean = !this.authorFollowed;
    this.authorFollowBusy = true;
    this.authorFollowed = next;
    try {
      await SpaceService.setFollow(mid, next);
      this.toast(next ? '已关注' : '已取消关注');
    } catch (err) {
      this.authorFollowed = !next;
      this.toast(err instanceof Error ? err.message : '关注操作失败');
    } finally {
      this.authorFollowBusy = false;
    }
  }

  /** 进作者的个人主页（头像 / 昵称可点，关注按钮单独响应） */
  private openAuthor(): void {
    if (this.detail.authorMid <= 0) {
      this.toast('UP 主信息还没就绪');
      return;
    }
    if (this.pathStack !== undefined) {
      this.pushChild('user', new UserOpenParam(this.detail.authorMid));
    }
  }

  /** 作者行：头像 + 昵称 + 粉丝/投稿 + 关注（参考图） */
  @Builder
  authorBlock() {
    Row({ space: 10 }) {
      if (this.detail.authorFace.length > 0) {
        Image(this.detail.authorFace)
          .width(42)
          .height(42)
          .borderRadius(21)
          .objectFit(ImageFit.Cover)
          .alt($r('app.color.bg_field'))
          .draggable(false)
          .onClick(() => {
            this.openAuthor();
          })
      } else {
        Column() {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
            .fontSize(42)
            .fontColor([$r('app.color.text_tertiary')])
        }
        .width(42)
        .height(42)
      }

      Column({ space: 3 }) {
        Text(this.detail.authorName.length > 0 ? `@${this.detail.authorName}` : 'UP 主')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.authorSubText())
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        this.openAuthor();
      })

      Row({ space: 3 }) {
        SymbolGlyph(this.authorFollowed ? $r('sys.symbol.checkmark') : $r('sys.symbol.plus'))
          .fontSize(12)
          .fontColor([this.authorFollowed ? $r('app.color.text_secondary') : $r('app.color.brand_primary')])
        Text(this.authorFollowed ? '已关注' : '关注')
          .fontSize(13)
          .fontColor(this.authorFollowed ? $r('app.color.text_secondary') : $r('app.color.brand_primary'))
      }
      .padding({ left: 10, right: 14, top: 6, bottom: 6 })
      .backgroundColor(this.authorFollowed ? $r('app.color.bg_field') : $r('app.color.brand_tint'))
      .borderRadius(15)
      .onClick(() => {
        this.toggleAuthorFollow();
      })
    }
    .width('100%')
    .padding({ top: 12, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  /** 标题行：右侧箭头控制简介展开 */
  @Builder
  titleRow() {
    Row({ space: 8 }) {
      Text(this.detail.title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .lineHeight(24)
        .fontColor($r('app.color.text_primary'))
        .maxLines(this.briefExpanded ? 8 : 2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      SymbolGlyph(this.briefExpanded
        ? $r('sys.symbol.chevron_up')
        : $r('sys.symbol.chevron_down'))
        .fontSize(16)
        .fontColor([$r('app.color.text_tertiary')])
        .onClick(() => {
          this.briefExpanded = !this.briefExpanded;
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ bottom: 8 })
  }

  /** 元信息：播放量 · 弹幕数 · 发布时间（参考图顺序） */
  @Builder
  metaRow() {
    Row() {
      SymbolGlyph($r('sys.symbol.play_square'))
        .fontSize(13)
        .fontColor([$r('app.color.text_tertiary')])
      Text(this.bareCount(this.detail.viewText))
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ left: 3 })
      Text('·')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ left: 7, right: 7 })
      SymbolGlyph($r('sys.symbol.waveform_bubble'))
        .fontSize(13)
        .fontColor([$r('app.color.text_tertiary')])
      Text(this.detail.danmuText)
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ left: 3 })
      Text(`发布于 ${this.publishAbsolute(this.detail.pubTs)}`)
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ left: 12 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ bottom: 12 })
  }

  /** 单个互动项：图标在上、数字或动作名在下。action 传入则替换默认的占位 toast */
  @Builder
  actionItem(icon: Resource, label: string, action?: () => void, imageIcon?: Resource) {
    Column({ space: 5 }) {
      if (imageIcon !== undefined) {
        Image(imageIcon)
          .width(23)
          .height(23)
          .objectFit(ImageFit.Contain)
          .fillColor($r('app.color.text_primary'))
          .draggable(false)
      } else {
        SymbolGlyph(icon)
          .fontSize(23)
          .fontColor([$r('app.color.text_secondary')])
      }
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      if (action !== undefined) {
        action();
      } else {
        this.toast(`${label} 功能待接入`);
      }
    })
  }

  /** 互动行里的点赞项：同上，直接在 Builder 内读 @State，点完立刻变色 / 变数字 */
  @Builder
  likeActionItem() {
    Column({ space: 5 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.hand_thumbsup'))
          .fontSize(23)
          .fontColor([this.liked ? $r('app.color.brand_primary') : $r('app.color.text_secondary')])
        // V2.2.3 补充：长按三连的绕圈进度环，圈满触发，中途松手取消
        if (this.tripleHoldActive) {
          Progress({ value: this.tripleHoldPct, total: 100, type: ProgressType.Ring })
            .width(36)
            .height(36)
            .style({ strokeWidth: 2 })
            .color($r('app.color.brand_primary'))
        }
      }
      Text(this.likeTextUi.length > 0 ? this.likeTextUi : '点赞')
        .fontSize(11)
        .fontColor(this.liked ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      if (this.suppressLikeClick) {
        this.suppressLikeClick = false;
        return;
      }
      this.toggleLike();
    })
    // 长按点赞：绕圈走满触发一键三连（横屏互动行），中途松手取消
    .gesture(LongPressGesture({ repeat: false, duration: 300 })
      .onAction(() => {
        this.startTripleHold();
      })
      .onActionEnd(() => {
        this.cancelTripleHold();
      })
      .onActionCancel(() => {
        this.cancelTripleHold();
      }))
  }

  /** 互动行里的收藏项：已在收藏夹里就常亮，点开选择收藏夹 */
  @Builder
  favActionItem() {
    Column({ space: 5 }) {
      SymbolGlyph($r('sys.symbol.star'))
        .fontSize(23)
        .fontColor([this.favored ? $r('app.color.brand_primary') : $r('app.color.text_secondary')])
      Text(this.detail.favText.length > 0 ? this.detail.favText : '收藏')
        .fontSize(11)
        .fontColor(this.favored ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      this.openFavSheet();
    })
  }

  /** 六项互动：点赞 / 点踩 / toubi / 收藏 / 再看 / 分享（参考图） */
  @Builder
  actionRow() {
    Row() {
      this.likeActionItem()
      this.actionItem($r('sys.symbol.hand_thumbsdown'), '点踩')
      this.actionItem($r('sys.symbol.medal'),
        this.detail.coinText.length > 0 ? this.detail.coinText : '投币', () => {
          // V2.2.1：接投币面板（参考 PiliNara，web 端 coin/add）
          this.openCoinSheet();
        }, $r('app.media.toubi'))
      this.favActionItem()
      this.actionItem($r('sys.symbol.arrow_clockwise'), '再看', () => {
        this.addToWatchLater();
      })
      this.actionItem($r('sys.symbol.share'),
        this.detail.shareText.length > 0 ? this.detail.shareText : '分享', () => {
          this.shareVideo();
        })
    }
    .width('100%')
    .padding({ top: 4, bottom: 10 })
  }

  /**
   * 简介标签（V2.1.6）：接口单独拉取，包裹在简介区内。
   *
   * 一个标签都没拉到时整段不渲染 —— 不给空行留白。
   */
  @Builder
  tagRow() {
    if (this.tagList.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.tagList, (tag: string, index: number) => {
          Text(tag)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(9)
            .margin({ right: 6, bottom: 6 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }, (tag: string, index: number) => `${index}-${tag}`)
      }
      .width('100%')
      .padding({ top: 2 })
    }
  }

  /** 简介：标题右侧箭头展开后，在互动行下方直接向下铺开 */
  @Builder
  briefBlock() {
    Column({ space: 6 }) {
      Text(this.detail.desc.length > 0 ? this.detail.desc : '该视频没有简介')
        .width('100%')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(10)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        // V2.1.6：简介内容自由复制开关（默认开）——关掉后长按不再弹选择菜单
        .copyOption(this.briefCopy ? CopyOptions.LocalDevice : CopyOptions.None)
      Text(`BV号 ${this.detail.bvid}`)
        .width('100%')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .copyOption(this.briefCopy ? CopyOptions.LocalDevice : CopyOptions.None)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 4, bottom: 12 })
  }

  /**
   * 视频合集（V2.1.6）。
   *
   * 稿件属于某个合集时 view 接口会带 `ugc_season`。这里只放一张**单卡片**：
   * 左边合集名、右边下拉箭头，点开走系统半模态的选集面板（`seasonSheet`）。
   * 选集直接在本页视频区换源播放，不再压一个新的二级页。
   */
  @Builder
  seasonBlock() {
    if (this.detail.season !== null && this.detail.season.episodes.length > 0) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('合集')
            .fontSize(10)
            .fontColor($r('app.color.brand_primary'))
          Text(this.detail.season.title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(`共 ${this.detail.season.total} 集`)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_secondary')])
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 9, bottom: 9 })
      .backgroundColor($r('app.color.bg_field'))
      .borderRadius(12)
      .margin({ top: 4, bottom: 12 })
      .onClick(() => {
        this.openSheet(SHEET_SEASON);
      })
    }
  }

  /** 竖屏沉浸态里的合集卡：压在简介（标题）下方，半透明底不要抢画面 */
  @Builder
  portraitSeasonCard() {
    if (this.detail.season !== null && this.detail.season.episodes.length > 0) {
      Row({ space: 6 }) {
        Text('合集')
          .fontSize(10)
          .fontColor($r('app.color.text_on_media'))
          .opacity(0.72)
        Text(this.detail.season.title)
          .fontSize(11)
          .fontColor($r('app.color.text_on_media'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(`共 ${this.detail.season.total} 集`)
          .fontSize(10)
          .fontColor($r('app.color.text_on_media'))
          .opacity(0.6)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(11)
          .fontColor([$r('app.color.text_on_media')])
      }
      .width('100%')
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .backgroundColor('#33FFFFFF')
      .borderRadius(9)
      .margin({ top: 6 })
      .onClick(() => {
        this.openSheet(SHEET_SEASON);
      })
    }
  }

  /** 合集里全部集数（面板用），无合集时给空数组 */
  private seasonList(): Array<SeasonEpisode> {
    return this.detail.season !== null ? this.detail.season.episodes : [];
  }

  /**
   * 合集选集面板（系统半模态）：左封面、右信息，上滑浏览全部。
   * 点一条直接在本页视频区换源，并切进竖屏沉浸模式。
   */
  @Builder
  seasonSheet() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.detail.season !== null ? `合集 · ${this.detail.season.title}` : '合集')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`共 ${this.seasonList().length} 集 · 点一集直接在本页播放`)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 4, bottom: 10 })

      List({ space: 2 }) {
        ForEach(this.seasonList(), (ep: SeasonEpisode, index: number) => {
          ListItem() {
            this.seasonSheetRow(ep, index)
          }
        }, (ep: SeasonEpisode, index: number) => `${index}-${ep.bvid}`)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 10, right: 10 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row()
        .width('100%')
        .height(this.bottomInset + 8)
    }
    .width('100%')
    .height('100%')
  }

  /** 选集面板里的一行：左封面、右标题与时长/播放量，当前集用主题色 */
  @Builder
  seasonSheetRow(ep: SeasonEpisode, index: number) {
    Row({ space: 10 }) {
      if (ep.cover.length > 0) {
        Image(ep.cover)
          .width(112)
          .height(63)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .alt($r('app.color.bg_field'))
          .draggable(false)
      } else {
        Column()
          .width(112)
          .height(63)
          .borderRadius(8)
          .backgroundColor($r('app.color.bg_field'))
      }

      Column({ space: 4 }) {
        Text(ep.title.length > 0 ? ep.title : '未命名')
          .fontSize(13)
          .fontColor(ep.bvid === this.detail.bvid
            ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.seasonRowMeta(ep, index))
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (ep.bvid === this.detail.bvid) {
        Text('正在播放')
          .fontSize(10)
          .fontColor($r('app.color.brand_primary'))
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 7, bottom: 7 })
    .borderRadius(10)
    .onClick(() => {
      this.playSeasonEpisode(ep, index);
    })
  }

  /** 选集行副标题：第 N 集 · 时长 · 播放量 */
  private seasonRowMeta(ep: SeasonEpisode, index: number): string {
    const parts: Array<string> = [`第 ${index + 1} 集`];
    if (ep.duration > 0) {
      parts.push(durationText(ep.duration));
    }
    if (ep.viewText.length > 0) {
      parts.push(`${ep.viewText} 播放`);
    }
    return parts.join(' · ');
  }

  /**
   * 选集播放：**不压新页面**，直接在本页视频区换源；并切进竖屏沉浸模式。
   * 封面先挂到切换垫层，取流慢也不会是一屏纯黑。
   */
  private playSeasonEpisode(ep: SeasonEpisode, index: number): void {
    if (ep.bvid.length === 0) {
      return;
    }
    this.closeSheet();
    this.holdSpeedActive = false;
    if (ep.cover.length > 0) {
      this.portraitNextCover = ep.cover;
    }
    this.briefExpanded = false;
    this.resetTab();
    this.videoParam = new VideoOpenParam(ep.bvid, ep.aid, ep.cid);
    // 选集不再强制切竖屏沉浸：就在当前的横屏播放页里换源播放，
    // 想沉浸观看仍然可以自己点竖屏按钮。
    if (this.portraitMode) {
      this.portraitMode = false;
      setTimeout(() => {
        this.syncCanvasSize();
      }, 60);
    }
    this.loadDetail();
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.toast(`正在播放第 ${index + 1} 集`);
  }

  /** 设置页签：内联向下列表，不占用侧边栏 */
  @Builder
  settingsBlock() {
    Column() {
      Text('播放设置')
        .width('100%')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .padding({ top: 14 })
      PlayerSettingsPanel({
        prefs: $prefs,
        onChanged: (key: string, value: number | boolean | string): void => {
          this.onSettingsChanged(key, value);
        },
        onShare: (): void => {
          this.shareVideo();
        },
        onReduce: (): void => {
          this.reduceCurrentVideo();
        },
        onOpenAccessibility: (): void => {
          this.openAccessibilitySettings();
        }
      })
    }
    .width('100%')
  }

  /** 推荐列表项：左封面右文案（参考图） */
  @Builder
  recommendRow(card: VideoCard) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(card.cover)
          .width(132)
          .height(74)
          .objectFit(ImageFit.Cover)
          .borderRadius(6)
          .alt($r('app.color.bg_field'))
          .draggable(false)
        if (card.duration > 0) {
          Text(durationText(card.duration))
            .fontSize(10)
            .fontColor($r('app.color.text_on_media'))
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .backgroundColor($r('app.color.overlay'))
            .borderRadius(3)
            .margin({ right: 4, bottom: 4 })
        }
      }
      .width(132)
      .height(74)

      // 右侧信息区三行（V2.2.2）：
      //   第一行 视频名称（两行截断）
      //   第二行 (已关注) UP 主——去掉 @ 前缀，已关注时给同款标记
      //   第三行 播放量 + 弹幕数 + 投币数（图标 + 数字）
      Column({ space: 4 }) {
        Text(card.title)
          .fontSize(14)
          .lineHeight(19)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 4 }) {
          if (card.followed) {
            Text('已关注')
              .fontSize(9)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 3, right: 3, top: 1, bottom: 1 })
              .border({ width: 0.5, color: $r('app.color.brand_line') })
              .borderRadius(3)
              .flexShrink(0)
          }
          Text(this.recommendAuthor(card))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        VideoStats({
          play: card.viewText,
          danmu: card.danmuText,
          coin: card.coinText ?? '',
          iconSize: 11,
          textSize: 11,
          tint: $r('app.color.text_tertiary')
        })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Top)
    .onClick(() => {
      this.openCard(card);
    })
  }

  /** 推荐行第二行：UP 主名（没有 @ 前缀；没有 UP 名时退回分区名，免得整行空着） */
  private recommendAuthor(card: VideoCard): string {
    if (card.author.length > 0) {
      return card.author;
    }
    return card.tname !== undefined ? card.tname : '';
  }

  @Builder
  recommendBlock() {
    Column() {
      Divider().color($r('app.color.divider'))
      Row() {
        Text('相关推荐')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        if (this.recommendLoading) {
          Text('加载中…')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
        }
      }
      .width('100%')
      .padding({ top: 12, bottom: 4 })

      if (this.recommendList.length === 0 && !this.recommendLoading) {
        Text('暂无推荐内容')
          .width('100%')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .padding({ top: 8, bottom: 16 })
      } else {
        ForEach(this.recommendList, (card: VideoCard) => {
          this.recommendRow(card)
        }, (card: VideoCard) => `rcmd_${card.bvid}`)
      }
    }
    .width('100%')
  }

  /** 评论头部：总数 + 排序（按时间 / 按热度，用系统菜单切换） */
  @Builder
  commentHeader() {
    Row() {
      Text(`评论 ${this.commentCountText()}`)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Blank()
      Row({ space: 3 }) {
        Text(this.commentSort === CommentService.MODE_TIME ? '按时间' : '按热度')
          .fontSize(12)
          .fontColor($r('app.color.brand_primary'))
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(11)
          .fontColor([$r('app.color.brand_primary')])
      }
      .padding({ left: 8, right: 4, top: 4, bottom: 4 })
      .onClick(() => {
        // 点击整体在「时间 / 热度」之间来回切，保持交互一步到位
        this.switchSort(this.commentSort === CommentService.MODE_TIME
          ? CommentService.MODE_HOT : CommentService.MODE_TIME);
      })
    }
    .width('100%')
    .height(46)
    .alignItems(VerticalAlign.Center)
  }

  /** 单条评论：头像 + 昵称 / 等级 + 正文 + 时间与互动 */
  /**
   * 把评论正文按「表情标记」切成 文本 / 图片 片段。
   * 接口 content.emote 给出 `[doge]` → 图片地址，渲染时用 ImageSpan 内联成图，
   * 避免正文直接露出 `[doge]` 这种文字标记。
   */
  private splitComment(message: string, emotes: Array<CommentEmote>): Array<CommentSegment> {
    const segments: Array<CommentSegment> = [];
    if (message.length === 0) {
      return segments;
    }
    if (emotes.length === 0) {
      this.pushTextSegments(segments, message);
      return segments;
    }
    let rest: string = message;
    let guard: number = 0;
    while (rest.length > 0 && guard < 500) {
      guard += 1;
      // 在剩余串里找位置最靠前的表情标记（多个表情都在场时按出现顺序切）
      let hitIndex: number = -1;
      let hitUrl: string = '';
      let hitLen: number = 0;
      for (let i = 0; i < emotes.length; i++) {
        if (emotes[i].text.length === 0) {
          continue;
        }
        const pos: number = rest.indexOf(emotes[i].text);
        if (pos >= 0 && (hitIndex < 0 || pos < hitIndex)) {
          hitIndex = pos;
          hitUrl = emotes[i].url;
          hitLen = emotes[i].text.length;
        }
      }
      if (hitIndex < 0) {
        this.pushTextSegments(segments, rest);
        break;
      }
      if (hitIndex > 0) {
        this.pushTextSegments(segments, rest.substring(0, hitIndex));
      }
      segments.push(new CommentSegment('', hitUrl));
      rest = rest.substring(hitIndex + hitLen);
    }
    if (segments.length === 0) {
      this.pushTextSegments(segments, message);
    }
    return segments;
  }

  /** 把一段纯文本按 @昵称 / URL 再切一次，命中片段单独上色并支持点击 */
  private pushTextSegments(out: Array<CommentSegment>, text: string): void {
    if (text.length === 0) {
      return;
    }
    const parts: Array<CommentSegment> = this.splitRichText(text);
    for (let i = 0; i < parts.length; i++) {
      out.push(parts[i]);
    }
  }

  /** 切分纯文本：mention = true 为「@ + 昵称」，link 非空为超链接，其余为普通文本 */
  private splitRichText(text: string): Array<CommentSegment> {
    const out: Array<CommentSegment> = [];
    const total: number = text.length;
    let cursor: number = 0;
    let i: number = 0;
    while (i < total) {
      // 链接优先（URL 里可能含 @，避免被 @ 分支截断）
      const link: string = this.matchUrlAt(text, i);
      if (link.length > 0) {
        if (i > cursor) {
          out.push(new CommentSegment(text.substring(cursor, i), ''));
        }
        out.push(new CommentSegment(link, '', false, link));
        i += link.length;
        cursor = i;
        continue;
      }
      if (text.charAt(i) === '@') {
        let end: number = i + 1;
        while (end < total && this.isNameChar(text.charAt(end))) {
          end += 1;
        }
        // 光一个 @ 后面没有昵称字符：当普通文本
        if (end > i + 1) {
          if (i > cursor) {
            out.push(new CommentSegment(text.substring(cursor, i), ''));
          }
          out.push(new CommentSegment(text.substring(i, end), '', true));
          cursor = end;
          i = end;
          continue;
        }
      }
      i += 1;
    }
    if (cursor < total) {
      out.push(new CommentSegment(text.substring(cursor), ''));
    }
    return out;
  }

  /** 从 start 起尝试识别 URL（http/https/www），命中返回完整串，否则空串 */
  private matchUrlAt(text: string, start: number): string {
    const total: number = text.length;
    const probe: string = text.substring(start, Math.min(total, start + 8)).toLowerCase();
    let prefixLen: number = 0;
    if (probe.startsWith('https://')) {
      prefixLen = 8;
    } else if (probe.startsWith('http://')) {
      prefixLen = 7;
    } else if (probe.startsWith('www.')) {
      prefixLen = 4;
    } else {
      return '';
    }
    let end: number = start + prefixLen;
    while (end < total && !this.isUrlStopChar(text.charAt(end))) {
      end += 1;
    }
    let url: string = text.substring(start, end);
    // 去掉结尾常见标点
    const trailing: string = '.,!?;:，。！？；：、）)】]}"\'”’';
    while (url.length > prefixLen && trailing.indexOf(url.charAt(url.length - 1)) >= 0) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /** URL 内容停止字符：空白与中文（中文多作正文标点，非链接本体） */
  private isUrlStopChar(ch: string): boolean {
    if (ch.length === 0) {
      return true;
    }
    if (ch === ' ' || ch === '\n' || ch === '\r' || ch === '\t') {
      return true;
    }
    return ch.charCodeAt(0) > 0x2e80;
  }

  /** 点击评论里的链接：打开通用网页二级页 */
  private openCommentLink(url: string): void {
    if (url.length === 0) {
      return;
    }
    let full: string = url;
    if (full.startsWith('www.')) {
      full = 'https://' + full;
    }
    const param: WebLinkParam = new WebLinkParam();
    param.url = full;
    param.title = '';
    this.pushChild('webLink', param);
  }

  /** @昵称 里允许出现的字符：中英数字、下划线、连字符 */
  private isNameChar(ch: string): boolean {
    if (ch.length === 0) {
      return false;
    }
    const code: number = ch.charCodeAt(0);
    if (code >= 48 && code <= 57) {
      return true;
    }
    if (code >= 65 && code <= 90) {
      return true;
    }
    if (code >= 97 && code <= 122) {
      return true;
    }
    if (code === 95 || code === 45) {
      return true;
    }
    // 中文（含扩展 A）、日文假名：b 站昵称常见
    return code >= 0x3040 && code <= 0x9fa5;
  }

  /** 评论正文：纯文本与表情图片在 Text 内混排（Span / ImageSpan），尺寸随字号自适应 */
  @Builder
  commentRichText(message: string, emotes: Array<CommentEmote>, fontSize: number, lineHeight: number, maxLines: number) {
    Text() {
      ForEach(this.splitComment(message, emotes), (seg: CommentSegment, index: number) => {
        if (seg.url.length > 0) {
          ImageSpan(seg.url)
            .width(fontSize + 5)
            .height(fontSize + 5)
            .objectFit(ImageFit.Contain)
            .verticalAlign(ImageSpanAlignment.CENTER)
        } else if (seg.link.length > 0) {
          // 链接文本：品牌粉 + 下划线 + 点击打开网页二级页
          Span(seg.text)
            .fontColor($r('app.color.brand_primary'))
            .fontWeight(FontWeight.Medium)
            .decoration({ type: TextDecorationType.Underline, color: $r('app.color.brand_primary') })
            .onClick(() => this.openCommentLink(seg.link))
        } else if (seg.mention) {
          // @某人：品牌粉 + 中等字重，和正文区分开（后续接点击跳主页）
          Span(seg.text)
            .fontColor($r('app.color.brand_primary'))
            .fontWeight(FontWeight.Medium)
        } else {
          Span(seg.text)
        }
      }, (seg: CommentSegment, index: number) => `cseg_${index}_${seg.text.length}_${seg.url.length}_${seg.link.length}`)
    }
    .width('100%')
    .fontSize(fontSize)
    .lineHeight(lineHeight)
    .fontColor($r('app.color.text_primary'))
    .maxLines(maxLines)
    .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  /** 评论配图缩略图边长（vp）：统一方形，横排一条，超出横向滑动 */
  private commentThumbSize(): number {
    return 104;
  }

  /**
   * 评论配图（V2.1.8）。
   *
   * 由「两列自动换行」改成「一个框内横排 + 横向滑动」：
   * 一条评论最多 9 张，铺开会把楼层撑得很高、也挤掉正文；横排只占一条高度，
   * 想看全的左右滑即可。点任意一张进全屏预览（左上角页码、右上角分享 / 下载）。
   */
  @Builder
  commentPictures(item: VideoComment) {
    if (item.pictures.length > 0) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(item.pictures, (pic: CommentPicture, index: number) => {
            Image(pic.url)
              .width(this.commentThumbSize())
              .height(this.commentThumbSize())
              .objectFit(ImageFit.Cover)
              .borderRadius(6)
              .alt($r('app.color.bg_field'))
              .draggable(false)
              .onClick(() => {
                this.openPictureViewer(item, index);
              })
          }, (pic: CommentPicture, index: number) => `cpic_${item.rpid}_${index}`)
        }
        .height(this.commentThumbSize())
        .alignItems(VerticalAlign.Center)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(this.commentThumbSize())
      .margin({ top: 6 })
      .align(Alignment.Start)
    }
  }

  @Builder
  commentRow(item: VideoComment) {
    Column() {
      Row({ space: 10 }) {
        if (item.face.length > 0) {
          Image(item.face)
            .width(38)
            .height(38)
            .borderRadius(19)
            .objectFit(ImageFit.Cover)
            .alt($r('app.color.bg_field'))
            .draggable(false)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
              .fontSize(38)
              .fontColor([$r('app.color.text_tertiary')])
          }
          .width(38)
          .height(38)
        }

        Column({ space: 5 }) {
          Row({ space: 5 }) {
            Text(item.name.length > 0 ? item.name : '匿名用户')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '62%' })
            if (item.level > 0) {
              LevelBadge({ level: item.level, badgeHeight: 18 })
            }
            if (item.fromUp) {
              Text('UP')
                .fontSize(9)
                .fontColor($r('app.color.text_on_brand'))
                .padding({ left: 3, right: 3, top: 1, bottom: 1 })
                .backgroundColor($r('app.color.brand_primary'))
                .borderRadius(3)
            }
            if (item.isUpTop) {
              Text('置顶')
                .fontSize(9)
                .fontColor($r('app.color.brand_primary'))
                .padding({ left: 3, right: 3, top: 1, bottom: 1 })
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius(3)
            }
          }
          .alignItems(VerticalAlign.Center)

          this.commentRichText(item.message, item.emotes, 14, 21, 8)
          this.commentPictures(item)

          Row({ space: 16 }) {
            if (this.isCommentThumbLeft()) {
              this.commentReplyEntry(item.rpid, '', item.name, 11, $r('app.color.text_tertiary'))
            }
            Text(item.timeText())
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.hand_thumbsup'))
                .fontSize(14)
                .fontColor([item.liked ? $r('app.color.brand_primary') : $r('app.color.text_tertiary')])
              if (item.like > 0) {
                Text(`${item.like}`)
                  .fontSize(11)
                  .fontColor(item.liked ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
              }
            }
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.toggleCommentLike(item, false);
            })
            // 共 N 条回复：移到时间 | 点赞同一行（时间|点赞|共N条回复|回复）
            if (item.rcount > 0) {
              Row({ space: 3 }) {
                Text(`共 ${item.rcount} 条回复`)
                  .fontSize(11)
                  .fontColor($r('app.color.brand_primary'))
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(10)
                  .fontColor([$r('app.color.brand_primary')])
                  .rotate({ angle: this.expandedRpid === item.rpid ? 180 : 0 })
              }
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.toggleSub(item);
              })
            }
            Blank()
            if (!this.isCommentThumbLeft()) {
              this.commentReplyEntry(item.rpid, '', item.name, 11, $r('app.color.text_tertiary'))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 1 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ top: 12, bottom: 12 })

      // 楼中楼：缩进展示，从属于当前楼层
      if (this.expandedRpid === item.rpid) {
        this.subReplyArea(item)
      }

      Divider()
        .color($r('app.color.divider'))
        .strokeWidth(0.5)
    }
    .width('100%')
    // 从消息中心定位过来的这条评论高亮一会儿，方便一眼找到（3.6 秒后由 focusedRpid 自动清掉）
    .backgroundColor(this.focusedRpid === item.rpid ? $r('app.color.brand_tint') : Color.Transparent)
    .borderRadius(this.focusedRpid === item.rpid ? 10 : 0)
    .padding({ left: this.focusedRpid === item.rpid ? 8 : 0, right: this.focusedRpid === item.rpid ? 8 : 0 })
    // 长按整条评论：底部弹出「复制 / 分享 / 举报 / 删除(删隐)」
    .gesture(LongPressGesture({ repeat: false, duration: 420 })
      .onAction(() => {
        this.openCommentSheet(item, false);
      }))
  }

  /**
   * 把扁平的楼中楼重排成「谁回复谁」的嵌套结构。
   *
   * 接口返回的回复是平铺的，只带 parent rpid：直接铺开会让「回复 B 的内容」和 B 平级，
   * 看起来像是回复楼主 A。这里按 parent 建树、深度优先输出，保证子回复紧跟在自己回的那条下面。
   * 找不到父级（父在更深的分页、已删除）当作直接回复楼主处理；depth 上限 2，避免缩进挤成一列。
   */
  private nestedSubRows(): Array<SubRow> {
    const rows: Array<SubRow> = [];
    if (this.subComments.length === 0) {
      return rows;
    }
    const known: Map<string, boolean> = new Map<string, boolean>();
    for (let i = 0; i < this.subComments.length; i++) {
      known.set(this.subComments[i].rpid, true);
    }
    const children: Map<string, Array<VideoComment>> = new Map<string, Array<VideoComment>>();
    const tops: Array<VideoComment> = [];
    for (let i = 0; i < this.subComments.length; i++) {
      const item: VideoComment = this.subComments[i];
      const parent: string = item.parentRpid;
      const isTop: boolean = parent.length === 0 || parent === this.subRoot || parent === item.rpid ||
        !known.has(parent);
      if (isTop) {
        tops.push(item);
        continue;
      }
      let kids: Array<VideoComment> | undefined = children.get(parent);
      if (kids === undefined) {
        kids = [];
        children.set(parent, kids);
      }
      kids.push(item);
    }
    // 深度优先：先输出父，紧接着输出它的子，再回到下一个兄弟——子回复才不会跑到列表末尾去
    const stack: Array<SubRow> = [];
    for (let i = tops.length - 1; i >= 0; i--) {
      stack.push(new SubRow(tops[i], 0));
    }
    const visited: Map<string, boolean> = new Map<string, boolean>();
    while (stack.length > 0) {
      const row: SubRow | undefined = stack.pop();
      if (row === undefined) {
        break;
      }
      if (visited.has(row.item.rpid)) {
        continue;
      }
      visited.set(row.item.rpid, true);
      rows.push(row);
      const kids: Array<VideoComment> | undefined = children.get(row.item.rpid);
      if (kids === undefined) {
        continue;
      }
      const nextDepth: number = row.depth >= 2 ? 2 : row.depth + 1;
      // 逆序压栈，出栈时才是原来的先后顺序
      for (let i = kids.length - 1; i >= 0; i--) {
        if (!visited.has(kids[i].rpid)) {
          stack.push(new SubRow(kids[i], nextDepth));
        }
      }
    }
    // 兜底：parent 指向自己形成环的，原序补在末尾，别让人看不见
    for (let i = 0; i < this.subComments.length; i++) {
      if (!visited.has(this.subComments[i].rpid)) {
        rows.push(new SubRow(this.subComments[i], 0));
      }
    }
    return rows;
  }

  /** 楼中楼区域：缩进 + 子回复列表 + 展开更多 */
  @Builder
  subReplyArea(root: VideoComment) {
    Column({ space: 0 }) {
      if (this.subComments.length === 0) {
        Row() {
          if (this.subLoading) {
            Text('正在加载回复…')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          } else {
            Text('暂无回复')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          }
        }
        .width('100%')
        .height(32)
        .alignItems(VerticalAlign.Center)
      } else {
        ForEach(this.nestedSubRows(), (row: SubRow) => {
          this.subCommentRow(row.item, root, row.depth)
          // 同理带上点赞状态，否则楼中楼点赞后数字与高亮都不刷新
        }, (row: SubRow) => `sub_${row.item.rpid}_${row.depth}_${row.item.liked ? 1 : 0}_${row.item.like}`)

        if (this.subLoading) {
          Row() {
            Text('正在加载…')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .height(32)
          .alignItems(VerticalAlign.Center)
        } else if (!this.subEnd) {
          Text(`展开更多回复（${this.subTotal}）`)
            .fontSize(11)
            .fontColor($r('app.color.brand_primary'))
            .padding({ top: 8, bottom: 8 })
            .onClick(() => {
              this.loadSub(false);
            })
        }
      }

    }
    .width('100%')
    .padding({ left: 48, top: 2, bottom: 6 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 单条子回复：头像 + 昵称 + 等级 / 「回复 @某人」+ 正文 + 时间与互动；depth 决定缩进层级 */
  @Builder
  subCommentRow(sub: VideoComment, root: VideoComment, depth: number) {
    Row({ space: 8 }) {
      if (sub.face.length > 0) {
        Image(sub.face)
          .width(26)
          .height(26)
          .borderRadius(13)
          .objectFit(ImageFit.Cover)
          .alt($r('app.color.bg_field'))
          .draggable(false)
      } else {
        Column() {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill_1'))
            .fontSize(26)
            .fontColor([$r('app.color.text_tertiary')])
        }
        .width(26)
        .height(26)
      }

      Column({ space: 3 }) {
        Row({ space: 5 }) {
          Text(sub.name.length > 0 ? sub.name : '匿名用户')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '50%' })
          if (sub.fromUp) {
            Text('UP')
              .fontSize(8)
              .fontColor($r('app.color.text_on_brand'))
              .padding({ left: 3, right: 3, top: 1, bottom: 1 })
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(3)
          }
          // 嵌套位置已经表明回的是谁，昵称后面不再重复「回复 @某人」；
          // 等级徽章始终显示（之前被那串前缀顶掉，导致自己的回复看不到 Lv）
          if (sub.level > 0) {
            LevelBadge({ level: sub.level, badgeHeight: 17 })
          }
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        this.commentRichText(sub.message, sub.emotes, 13, 19, 6)
        this.commentPictures(sub)

        Row({ space: 14 }) {
          if (this.isCommentThumbLeft()) {
            this.commentReplyEntry(root.rpid, sub.rpid, sub.name, 10, $r('app.color.text_secondary'))
          }
          Text(sub.timeText())
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
          Row({ space: 2 }) {
            SymbolGlyph($r('sys.symbol.hand_thumbsup'))
              .fontSize(11)
              .fontColor([sub.liked ? $r('app.color.brand_primary') : $r('app.color.text_tertiary')])
            if (sub.like > 0) {
              Text(`${sub.like}`)
                .fontSize(10)
                .fontColor(sub.liked ? $r('app.color.brand_primary') : $r('app.color.text_tertiary'))
            }
          }
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.toggleCommentLike(sub, true);
          })
          Blank()
          if (!this.isCommentThumbLeft()) {
            this.commentReplyEntry(root.rpid, sub.rpid, sub.name, 10, $r('app.color.text_secondary'))
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    // 嵌套回复按层级右移，视觉上能看出「这条是回上面那一条的」
    .padding({ left: depth * 20 + (this.focusedSubRpid === sub.rpid ? 6 : 0),
      right: this.focusedSubRpid === sub.rpid ? 6 : 0, top: 6, bottom: 6 })
    .backgroundColor(this.focusedSubRpid === sub.rpid ? $r('app.color.brand_tint') : Color.Transparent)
    .borderRadius(this.focusedSubRpid === sub.rpid ? 8 : 0)
    .alignItems(VerticalAlign.Top)
    // 长按子回复同样弹操作面板
    .gesture(LongPressGesture({ repeat: false, duration: 420 })
      .onAction(() => {
        this.openCommentSheet(sub, true);
      }))
  }

  /** 智感握持换边监听（V2.2.4 补充）：切换后仅重排评论入口，无需重拉数据 */
  onHoldSideChanged(): void {
  }

  /** 评论「评」悬浮钮与回复入口是否换到左侧（仅竖屏 + 智感握持开启 + 左手握持） */
  private isCommentThumbLeft(): boolean {
    if (!this.holdingHand || this.holdSide !== 'left' || this.fullscreen) {
      return false;
    }
    try {
      const d = display.getDefaultDisplaySync();
      if (d.width > d.height) {
        return false;
      }
    } catch (e) {
      // 取不到屏幕信息时按竖屏处理
    }
    return true;
  }

  /** 评论行/子回复的「回复」入口（位置随智感握持换边） */
  @Builder
  commentReplyEntry(rpid: string, parentRpid: string, name: string, fontSize: number, color: ResourceColor) {
    Text('回复')
      .fontSize(fontSize)
      .fontColor(color)
      .onClick(() => {
        this.openComposer(rpid, parentRpid, name);
      })
  }

  /** 评论版块：头部 + 列表（下拉刷新 / 滚到底自动续页）+ 发评论悬浮键（右下角，智感握持可换左侧） */
  @Builder
  commentsBlock() {
    Stack({ alignContent: this.isCommentThumbLeft() ? Alignment.BottomStart : Alignment.BottomEnd }) {
      // 下拉刷新：松手后从第一页重拉（排序不变），转圈由 commentRefreshing 控制
      Refresh({ refreshing: $$this.commentRefreshing }) {
        List({ scroller: this.commentScroller }) {
          ListItem() {
            this.commentHeader()
          }

          if (this.commentsLoading && this.comments.length === 0) {
            ListItem() {
              StateView({ kind: 'loading', message: '正在加载评论' })
            }
          } else if (this.commentsError.length > 0 && this.comments.length === 0) {
            ListItem() {
              StateView({
                kind: 'error',
                message: this.commentsError,
                hint: '评论接口偶发风控，稍后重试',
                onRetry: () => {
                  this.loadComments(true);
                }
              })
            }
          } else if (this.comments.length === 0) {
            ListItem() {
              StateView({ kind: 'empty', message: '还没有评论', hint: '来抢个沙发吧' })
            }
          } else {
            ForEach(this.comments, (item: VideoComment) => {
              ListItem() {
                this.commentRow(item)
              }
              // key 里要带上点赞状态：ForEach 只按 key 复用节点，key 不变则
              // 已有点赞的评论点了赞、数字变了也不会重建，看着就是「点赞没反应」。
              // commentLikeTick 让楼中楼点赞也能带动整行重建（子列表在带参 Builder 里）。
            }, (item: VideoComment) =>
              `cmt_${item.rpid}_${item.liked ? 1 : 0}_${item.like}_${this.commentLikeTick}`)

            ListItem() {
              if (this.commentsLoading) {
                ListFooter({ text: '正在加载更多评论' })
              } else if (this.commentEnd) {
                Row() {
                  Text(`已显示全部 ${this.comments.length} 条评论`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .width('100%')
                .height(52)
                .justifyContent(FlexAlign.Center)
              } else {
                ListFooter({ text: '上滑加载更多', showProgress: false })
              }
            }
          }

          ListItem() {
            Row()
              .width('100%')
              .height(BOTTOM_PAD_PHONE)
          }
        }
        .width('100%')
        .height('100%')
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onReachEnd(() => {
          this.loadComments(false);
        })
      }
      .width('100%')
      .height('100%')
      .onRefreshing(() => {
        this.refreshComments();
      })

      // 发评论：打开输入浮层（顶层评论）
      Row() {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(20)
          .fontColor([$r('app.color.brand_primary')])
      }
      .width(44)
      .height(44)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius(22)
      .shadow({ radius: 10, color: $r('app.color.shadow_soft'), offsetY: 2 })
      .margin({ left: 16, right: 16, bottom: 96 })
      .onClick(() => {
        this.openComposer('', '', '');
      })
    }
    .width('100%')
    .height('100%')
  }

  /** 输入卡工具条上的圆形图标入口（表情 / 图片 / @ / 插入） */
  @Builder
  composerToolIcon(symbol: Resource, active: boolean, action: () => void) {
    Row() {
      SymbolGlyph(symbol)
        .fontSize(19)
        .fontColor([active ? $r('app.color.brand_primary') : $r('app.color.text_secondary')])
    }
    .width(34)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .borderRadius(17)
    .backgroundColor(active ? $r('app.color.brand_tint') : Color.Transparent)
    .onClick(action)
  }

  /**
   * 输入卡里的待发配图条（V2.1.8）。
   *
   * 缩略图用本地 uri 先显示（不等上传），上传中转圈、失败标红并可点掉重选；
   * 右端固定一个「+」补图位，满 9 张后消失（b 站一条评论最多 9 图）。
   */
  @Builder
  composerPictureStrip() {
    if (this.composerPics.length > 0) {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.composerPics, (pic: ComposerPicture, index: number) => {
            Stack({ alignContent: Alignment.TopEnd }) {
              Image(pic.url.length > 0 ? pic.url : pic.uri)
                .width(56)
                .height(56)
                .objectFit(ImageFit.Cover)
                .borderRadius(8)
                .alt($r('app.color.bg_field'))
                .draggable(false)

              if (pic.uploading) {
                Column() {
                  LoadingProgress()
                    .width(20)
                    .height(20)
                    .color(Color.White)
                }
                .width(56)
                .height(56)
                .justifyContent(FlexAlign.Center)
                .backgroundColor('#66000000')
                .borderRadius(8)
              } else if (pic.failed) {
                Column() {
                  SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                    .fontSize(18)
                    .fontColor([Color.White])
                }
                .width(56)
                .height(56)
                .justifyContent(FlexAlign.Center)
                .backgroundColor('#99000000')
                .borderRadius(8)
              }

              // 右上角删除角标：上传中也允许点，只是结果不再采用
              Row() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(10)
                  .fontColor([Color.White])
              }
              .width(18)
              .height(18)
              .justifyContent(FlexAlign.Center)
              .backgroundColor('#99000000')
              .borderRadius(9)
              .offset({ x: 5, y: -5 })
              .onClick(() => {
                this.removeComposerPicture(index);
              })
            }
            .width(56)
            .height(56)
          }, (pic: ComposerPicture, index: number) => `cpick_${index}_${pic.url.length}_${pic.uploading}_${pic.failed}`)

          if (this.composerPics.length < COMMENT_PICTURE_MAX) {
            Row() {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(18)
                .fontColor([$r('app.color.text_tertiary')])
            }
            .width(56)
            .height(56)
            .justifyContent(FlexAlign.Center)
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(8)
            .onClick(() => {
              this.pickComposerPictures();
            })
          }
        }
        .alignItems(VerticalAlign.Center)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(60)
      .align(Alignment.Start)
    }
  }

  /** 输入卡下方的面板：按表情包分 Tab 展示，点选后按光标插入文本 */
  @Builder
  composerPanelArea() {
    Column() {
      if (this.composerPackages.length > 0) {
        // 表情包 Tab 行：每个包一个图标（无图标用名字首字兜底），右侧刷新
        Row() {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.composerPackages, (pack: CommentEmotePackage, index: number) => {
                Column() {
                  if (pack.iconUrl.length > 0) {
                    Image(pack.iconUrl)
                      .width(26)
                      .height(26)
                      .objectFit(ImageFit.Contain)
                      .draggable(false)
                  } else {
                    Text(pack.name.length > 0 ? pack.name.substring(0, 1) : '表')
                      .fontSize(15)
                      .fontColor($r('app.color.text_secondary'))
                  }
                }
                .width(38)
                .height(38)
                .justifyContent(FlexAlign.Center)
                .backgroundColor(this.composerPkgIndex === index
                  ? $r('app.color.brand_tint') : Color.Transparent)
                .borderRadius(8)
                .onClick(() => {
                  this.composerPkgIndex = index;
                })
              }, (pack: CommentEmotePackage, index: number) =>
                `pkg_${index}_${pack.name}_${pack.emotes.length}_${pack.iconUrl}`)
            }
            .alignItems(VerticalAlign.Center)
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .layoutWeight(1)
          .align(Alignment.Start)

          if (this.composerEmotesLoading) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.text_tertiary'))
              .margin({ left: 6, right: 6 })
          } else {
            Text('刷新')
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              .onClick(() => {
                this.loadComposerEmotes(true);
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 当前包内的表情网格：文字表情显示文字，图片表情显示图片
        Scroll() {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach((this.currentEmotePackage() as CommentEmotePackage).emotes, (em: CommentEmote) => {
              if (em.isText) {
                Text(em.text)
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor($r('app.color.bg_field'))
                  .borderRadius(8)
                  .margin({ right: 6, bottom: 6 })
                  .maxLines(1)
                  .onClick(() => {
                    this.insertChunk(em.text);
                  })
              } else {
                Image(em.url)
                  .width(36)
                  .height(36)
                  .objectFit(ImageFit.Contain)
                  .draggable(false)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.insertChunk(em.text);
                  })
              }
            }, (em: CommentEmote) => `emote_${em.text}_${em.url}_${em.isText}`)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .margin({ top: 4 })
      } else if (this.composerEmotesLoading) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color($r('app.color.text_tertiary'))
          Text('表情加载中…')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 6 }) {
            if (this.composerEmotesError) {
              Text('表情加载失败，点击重试')
                .fontSize(12)
                .fontColor($r('app.color.text_tertiary'))
                .onClick(() => {
                  this.loadComposerEmotes(true);
                })
            }
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(COMPOSER_EMOJIS, (item: string) => {
                Text(`[${item}]`)
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor($r('app.color.bg_field'))
                  .borderRadius(8)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.insertChunk(`[${item}]`);
                  })
              }, (item: string) => `emoji_${item}`)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
    }
    .width('100%')
    .height(190)
    .padding({ left: 12, right: 12, top: 6, bottom: 4 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 评论输入浮层：遮罩 + 底部输入卡（顶层评论与楼中楼回复共用） */
  @Builder
  commentComposer() {
    if (this.composerVisible) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
          .onClick(() => {
            this.closeComposer();
          })

        Column({ space: 8 }) {
          Row() {
            Text(this.composerTarget.length > 0 ? `回复 @${this.composerTarget}` : '发一条评论')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // V2.1.9 @ 搜索：搜索框浮在输入框上方，用户头像在搜索框与输入框之间
          if (this.mentionSearchVisible) {
            Column({ space: 6 }) {
              TextInput({ text: this.mentionKeyword, placeholder: '搜索要 @ 的用户', controller: this.mentionSearchController })
                .fontSize(14)
                .backgroundColor($r('app.color.bg_field'))
                .borderRadius(8)
                .height(38)
                .onChange((value: string) => {
                  this.mentionKeyword = value;
                  this.searchMentionUsers(value);
                })
              if (this.mentionLoading && this.mentionUsers.length === 0) {
                Text('搜索中…')
                  .fontSize(12)
                  .fontColor($r('app.color.text_tertiary'))
                  .padding({ top: 4, bottom: 4 })
              } else if (this.mentionUsers.length > 0) {
                Scroll() {
                  Row({ space: 12 }) {
                    ForEach(this.mentionUsers, (user: SearchUser) => {
                      Column({ space: 4 }) {
                        if (user.face.length > 0) {
                          Image(user.face)
                            .width(40)
                            .height(40)
                            .borderRadius(20)
                            .objectFit(ImageFit.Cover)
                        } else {
                          Text(user.uname.substring(0, 1))
                            .fontSize(18)
                            .fontColor($r('app.color.text_on_brand'))
                            .width(40)
                            .height(40)
                            .borderRadius(20)
                            .textAlign(TextAlign.Center)
                            .backgroundColor($r('app.color.brand_primary'))
                        }
                        Text(user.uname)
                          .fontSize(11)
                          .fontColor($r('app.color.text_secondary'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width(48)
                          .textAlign(TextAlign.Center)
                      }
                      .onClick(() => this.pickMentionUser(user))
                    }, (user: SearchUser) => `mention_${user.mid}`)
                  }
                  .alignItems(VerticalAlign.Top)
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .height(72)
              } else {
                Text('无匹配用户')
                  .fontSize(12)
                  .fontColor($r('app.color.text_tertiary'))
                  .padding({ top: 4, bottom: 4 })
              }
            }
            .width('100%')
            .padding(8)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(10)
          }

          RichEditor({ controller: this.composerController })
            .id(COMPOSER_INPUT_ID)
            .placeholder('善语结善缘，恶言伤人心', {
              font: { size: 14 },
              fontColor: $r('app.color.text_tertiary')
            })
            .caretColor($r('app.color.brand_primary'))
            .backgroundColor($r('app.color.bg_field'))
            .borderRadius(10)
            .height(84)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .onFocus(() => {
              // 键盘起来时面板必须让位，否则两者叠在一起
              this.composerPanel = '';
            })
            .onSelectionChange((range: RichEditorRange) => {
              this.selStart = range.start ?? -1;
              this.selEnd = range.end ?? -1;
              // V2.1.9 @搜索：用户 IME 输入不触发 onContentChanged（仅 backend 改文本触发），
              // 但 caret 移动会触发 onSelectionChange，因此在这里同步纯文本并检测 @ 触发。
              this.syncComposerText();
              this.detectMentionTrigger();
            })
            .onAppear(() => {
              try {
                this.composerController.setStyledString(new StyledString(''));
              } catch (err) {
                // 编辑器已挂载时可忽略
              }
            })

          if (this.composerPanel.length > 0) {
            this.composerPanelArea()
          }

          // 待发配图：横排缩略图（上传中转圈 / 失败标红 / 右上角删除）
          this.composerPictureStrip()

          // 工具条：左侧三个入口（表情 / 图片 / 插入内容），右侧发送
          // V2.1.9：参考 pilinara，取消 @ 的底部候选提示词面板，@ 作为普通文本直接输入
          Row({ space: 2 }) {
            this.composerToolIcon($r('sys.symbol.face_smiling'), this.composerPanel === 'emoji', () => {
              this.toggleComposerPanel('emoji');
            })
            this.composerToolIcon($r('sys.symbol.picture'), this.composerPics.length > 0, () => {
              this.pickComposerPictures();
            })
            this.composerToolIcon($r('sys.symbol.plus'), false, () => {
              this.toast('插入内容待接入');
            })
            Blank()
            Text(this.composerSending ? '发送中…' : '发送')
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
              .padding({ left: 20, right: 20, top: 8, bottom: 8 })
              .backgroundColor(this.composerText.trim().length === 0 || this.composerSending
                ? $r('app.color.text_tertiary') : $r('app.color.brand_primary'))
              .borderRadius(17)
              .onClick(() => {
                this.sendComment();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({
          left: 14,
          right: 14,
          top: 10,
          bottom: this.keyboardH > 0 ? 8 : 10 + this.bottomInset
        })
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius({ topLeft: 18, topRight: 18 })
        .shadow({ radius: 16, color: $r('app.color.shadow_strong'), offsetY: -2 })
        .margin({ bottom: this.kbOffset })
      }
      .width('100%')
      .height('100%')
    }
  }

  /** 弹幕输入浮层：复用评论输入卡的键盘避让（系统已让出的高度 + 卡片自身补偿） */
  @Builder
  danmakuComposer() {
    if (this.danmakuComposerVisible) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
          .onClick(() => {
            this.closeDanmakuComposer();
          })

        Column({ space: 10 }) {
          Row() {
            Text(`弹幕 · ${this.formatMs(this.danmakuNow())}`)
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
            Blank()
            Text(`${this.danmakuDraft.length}/100`)
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row({ space: 10 }) {
            TextInput({ text: this.danmakuDraft, placeholder: '发个弹幕见证当下' })
              .id(DANMAKU_INPUT_ID)
              .layoutWeight(1)
              .height(42)
              .maxLength(100)
              .fontSize(14)
              .placeholderColor($r('app.color.text_tertiary'))
              .placeholderFont({ size: 14 })
              .backgroundColor($r('app.color.bg_field'))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onChange((value: string) => {
                this.danmakuDraft = value;
              })
              .onSubmit(() => {
                this.sendDanmaku();
              })

            Text(this.danmakuSending ? '发送中…' : '发送')
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
              .padding({ left: 18, right: 18, top: 10, bottom: 10 })
              .backgroundColor(this.danmakuDraft.trim().length === 0 || this.danmakuSending
                ? $r('app.color.text_tertiary') : $r('app.color.brand_primary'))
              .borderRadius(18)
              .onClick(() => {
                this.sendDanmaku();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({
          left: 14,
          right: 14,
          top: 12,
          bottom: this.keyboardH > 0 ? 8 : 10 + this.bottomInset
        })
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius({ topLeft: 18, topRight: 18 })
        .shadow({ radius: 16, color: $r('app.color.shadow_strong'), offsetY: -2 })
        .margin({ bottom: this.kbOffset })
      }
      .width('100%')
      .height('100%')
    }
  }

  /**
   * 播放结束（「停止推荐」模式）：视频区黑屏，居中一块推荐卡（上下两部分，横竖屏通用）。
   */
  @Builder
  endedOverlay() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Column() {
        // 上部分：左侧推荐封面 + 右侧两行（视频名称 / UP 主 · 播放量 · 弹幕数）
        Row({ space: 10 }) {
          Stack() {
            if (this.recommendCard.cover.length > 0) {
              Image(this.recommendCard.cover)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
                .alt($r('app.color.bg_field'))
                .draggable(false)
            } else {
              SymbolGlyph($r('sys.symbol.play_square'))
                .fontSize(22)
                .fontColor([$r('app.color.text_on_media')])
                .opacity(0.45)
            }
          }
          .width(104)
          .height(59)
          .borderRadius(7)
          .backgroundColor($r('app.color.overlay'))
          .clip(true)

          Column({ space: 6 }) {
            Text(this.recommendCard.title.length > 0 ? this.recommendCard.title : '正在为你挑选推荐视频')
              .width('100%')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_media'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 8 }) {
              if (this.recommendCard.author.length > 0) {
                Text(this.recommendCard.author)
                  .fontSize(11)
                  .fontColor($r('app.color.text_on_media'))
                  .opacity(0.7)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: '46%' })
              }
              VideoStats({
                play: this.recommendCard.viewText,
                danmu: this.recommendCard.danmuText,
                coin: this.recommendCard.coinText ?? '',
                iconSize: 11,
                textSize: 11,
                tint: $r('app.color.text_on_media'),
                gap: 8
              })
                .opacity(0.7)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.openCard(this.recommendCard);
        })

        // 下部分：两个按钮平分整块宽度（合起来正好占满上部分）
        Row({ space: 10 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(14)
              .fontColor([$r('app.color.text_on_media')])
            Text('视频重播')
              .fontSize(13)
              .fontColor($r('app.color.text_on_media'))
          }
          .layoutWeight(1)
          .height(38)
          .justifyContent(FlexAlign.Center)
          .border({ width: 1, color: $r('app.color.media_line') })
          .borderRadius(19)
          .onClick(() => {
            this.replayVideo();
          })

          Row() {
            Text('立即播放')
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
          }
          .layoutWeight(1)
          .height(38)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(19)
          .opacity(this.recommendCard.bvid.length > 0 ? 1 : 0.45)
          .onClick(() => {
            this.openCard(this.recommendCard);
          })
        }
        .width('100%')
        .margin({ top: 14 })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.media_card'))
      .borderRadius(14)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 18, right: 18, top: PLAYER_BAR_HEIGHT + this.topSafe() })
      .justifyContent(FlexAlign.Center)

      // V2.2.6（需求 3.3）：结束态的推荐层盖住了 playerLayer 里的 topBar，
      // 全屏「停止推荐」时返回 / 首页按钮会一起消失。这里在最上层补一份同款顶栏，
      // 推荐卡整体下移（paddingTop = 顶栏高度 + 状态栏安全区），按钮不再被遮。
      this.topBar()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }

  /** 简介版块：作者 → 标题 → 元信息 → （展开的简介）→ 六项互动 → 推荐 */
  @Builder
  briefTab() {
    Scroll(this.scroller) {
      Column({ space: 0 }) {
        this.authorBlock()
        this.titleRow()
        this.metaRow()
        // V2.1.6：标签挂在简介区里，随简介一起（不展开时也看得到，省得标签被折叠藏起来）
        this.tagRow()
        // 简介紧跟在「播放量 · 弹幕数」这一行下面展开，不再压到互动行之后
        if (this.briefExpanded) {
          this.briefBlock()
          Divider().color($r('app.color.divider'))
        }
        this.actionRow()
        // V2.1.6：合集排在互动行下面、相关推荐上面
        this.seasonBlock()
        this.recommendBlock()
        Row()
          .width('100%')
          .height(BOTTOM_PAD_PHONE)
      }
      .width('100%')
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
  }

  /** 设置版块：播放器偏好内联列表 */
  @Builder
  settingsTab() {
    Scroll(this.settingsScroller) {
      Column() {
        this.settingsBlock()
        Row()
          .width('100%')
          .height(BOTTOM_PAD_PHONE)
      }
      .width('100%')
      .padding({ left: PAGE_PADDING, right: PAGE_PADDING })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
  }

  @Builder
  infoArea() {
    Column() {
      this.actionBar()
      if (this.loading) {
        Column() {
          StateView({ kind: 'loading', message: '正在获取视频信息' })
        }
        .layoutWeight(1)
        .width('100%')
      } else if (this.errorText.length > 0) {
        Column() {
          StateView({
            kind: 'error',
            message: this.errorText,
            hint: '检查网络后重试',
            onRetry: () => {
              this.loadDetail();
            }
          })
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // 三个版块装在 Tabs 里，barHeight 0 隐藏自带页签条（页签由工具行自绘）：
        // 这样既能点文字切换，也能在内容区左右滑动随时切换，且各版块各自保留滚动位置。
        Tabs({ barPosition: BarPosition.Start, controller: this.tabsController }) {
          TabContent() {
            this.briefTab()
          }
          .tabBar('简介')

          TabContent() {
            this.commentsBlock()
          }
          .tabBar('评论')

          TabContent() {
            this.settingsTab()
          }
          .tabBar('设置')
        }
        .barHeight(0)
        .scrollable(true)
        .animationDuration(220)
        .layoutWeight(1)
        .width('100%')
        .onChange((index: number) => {
          this.onTabChanged(index);
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
    // 本页根容器铺了黑底（状态栏那一条要留黑），信息区必须自己铺回页面底色，
    // 否则列表是透明的，浅色模式下会看见黑底
    .backgroundColor($r('app.color.bg_page'))
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Top }) {
        // 单一结构：画布始终是 Column 的第一个子节点，全屏/竖屏摆放只改高度、不切分支。
        // 若用 if/else 两套分支，XComponent 会被销毁重建 → 重新 prepare → 播放回到 0 秒。
        Column() {
          Stack({ alignContent: Alignment.Center }) {
            this.playerLayer()
            // 播放结束态：黑屏 + 重播 + 推荐（只盖住视频区）
            if (this.playEnded) {
              this.endedOverlay()
            }
          }
          .width('100%')
          // 竖屏连播：画布铺满整屏（底部四块改由独立浮层盖在视频之上，不再挤压画布）；
          // 常规 / 全屏：16:9 或铺满；竖屏化视频在开启展示后可按用户拖动的高度撑开。
          .height(this.fullscreen || this.portraitMode ? '100%' : this.normalCanvasHeight())
          .backgroundColor(Color.Black)
          .clip(true)
          .onAreaChange((oldValue: Area, newValue: Area) => {
            const width: number = Number(newValue.width);
            const height: number = Number(newValue.height);
            if (width > 0) {
              this.surfaceWidth = width;
              this.surfaceHeight = height;
              // 按真实宽度重算 16:9：display 宽度在折叠屏 / 分屏下可能与内容区不一致，
              // 差几 vp 就会让画面上下被裁掉一小条，看起来像被底部白条压住。
              if (!this.fullscreen && !this.portraitMode) {
                const target: number = Math.round(width * 9 / 16);
                if (target > 0 && Math.abs(target - this.canvasHeight) > 1) {
                  this.canvasHeight = target;
                }
              }
            }
          })

          if (!this.fullscreen && !this.portraitMode) {
            this.infoArea()
          }
        }
        .width('100%')
        .height('100%')
        // 关闭顶部沉浸时，用 padding 把内容整体压到增量条下面：
        // 这条 strip 本身由根 Stack 的底色画出（黑色 / 白色），高度正好一个状态栏。
        // 竖屏连播例外：画面盒高度从屏幕最上沿起算（自身再让开状态栏 + 顶栏），
        // 顶栏按钮的避让由浮层自己的 padding 负责（见 portraitOverlay）。
        .padding({ top: (this.fullscreen || this.portraitMode) ? 0 : (this.topImmersive ? 0 : this.topInset) })

        // 竖屏连播浮层：顶栏固定 + 底部四块（up 信息/名称可隐藏，进度条/操作行固定），
        // 盖在视频之上、与视频分属不同图层。中间空白用 Transparent 让点击穿透到视频手势。
        if (this.portraitMode && !this.fullscreen) {
          this.portraitOverlay()
        }

        // 全屏锁定按钮（V2.2.3 补充）
        this.fullscreenLockButton()

        // 评论输入浮层：盖住整页，含标题栏区域（本页 hideTitleBar）
        this.commentComposer()

        // 评论配图全屏预览（V2.1.8）：黑底 + 左右滑 + 页码 / 分享 / 下载
        if (this.viewerVisible) {
          CommentImageViewer({
            images: this.viewerImages,
            startIndex: this.viewerIndex,
            topInset: this.topInset,
            onClose: () => {
              this.closePictureViewer();
            }
          })
        }

        // 弹幕输入浮层（独立于评论区，竖屏连播里也能直接发）
        this.danmakuComposer()
      }
      .width('100%')
      .height('100%')
      .id(PAGE_ROOT_ID)
      // 底部弹层统一交给系统半模态（评论长按 / 收藏夹 / 播放设置）：
      // 系统自带下滑关闭、点蒙层关闭、返回键关闭与圆角阴影，不需要自己铺遮罩。
      .bindSheet($$this.sheetVisible, this.sheetContent(), {
        // 收藏夹是两列封面墙、合集是一长串选集，都给固定高度内部滚动；
        // 播放设置与评论操作按内容自适应——设置面板里的滚动区自己限了 470vp，撑不到整屏
        height: this.sheetKind === SHEET_FAV ? '72%'
          : (this.sheetKind === SHEET_SEASON ? '76%' : SheetSize.FIT_CONTENT),
        dragBar: true,
        showClose: false,
        preferType: SheetType.BOTTOM,
        // 与「我的 - 更换背景」同一套系统级材质：能力不支持时是 undefined，退回普通半模态底色
        systemMaterial: this.sheetMaterialOn ? this.sheetMaterial : undefined,
        onDisappear: () => {
          this.onSheetDismiss();
        }
      })
      // 状态栏那一条铺黑：NavDestination 只放开了底部安全区（列表能铺到屏幕下沿），
      // 顶部仍是窗口底色（#F5F6F7），不铺黑就会留一条白边。用 expandSafeArea 把绘制区域顶到屏幕最上沿，
      // 布局仍从状态栏下方开始，所以底色只出现在状态栏这一条上。
      // 关闭沉浸后这条改用「增量颜色」（黑 / 白），内容靠上层 padding 让开这一条。
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
      .backgroundColor(this.topImmersive ? Color.Black : this.insetColor())
      // 键盘避让用 RESIZE：页面被压矮时能在这里量到，输入卡据此判断还要不要自己上移
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.onPageResize(Number(newValue.height));
      })
    }
    .hideTitleBar(true)
    .hideBackButton(true)
    // V2.2.3：系统返回键 / 手势返回与顶栏返回按钮同一套层次：
    // 「设置面板 → 竖屏 →（回普通播放页）→ 横屏（普通播放页）→ 起小窗并退到推荐页」。
    // 竖屏里返回先回到这条视频的普通播放页（不再直接起小窗）；普通播放页返回才 backFromNormalPage()。
    .onBackPressed(() => {
      if (this.fullscreen) {
        // V2.2.3：全屏返回只退一级（回普通播放页 / 竖屏连播），不直接起小窗退页
        this.restorePortrait();
        return true;
      }
      if (this.portraitMode) {
        if (this.sheetVisible && this.sheetKind === SHEET_SETTINGS) {
          this.closeSheet();
          return true;
        }
        this.exitPortraitToNormal();
        return true;
      }
      // 普通播放页：小窗可用时由本页自己起窗并出栈；不可用时停声后自行出栈
      this.backFromNormalPage();
      return true;
    })
    // 推荐视频 / 随机连播是「压栈」打开的：本页被盖住时先暂停，返回时再接着播
    .onHidden(() => {
      console.info(`MuLiVideo onHidden pip=${this.pipActive} pushed=${this.pushedChild} playing=${this.player.isPlaying} page=${this.pipPageId}`);
      // 记下隐藏时刻：退桌面的 onHidden 可能早于/晚于 onBackground，两者都算「当前页」（V2.1.7）
      this.hiddenAtMs = Date.now();
      // 进画中画时页面同样会 hidden：小窗里画面还得继续，不能在这儿暂停
      if (this.pipActive) {
        this.pageVisible = false;
        return;
      }
      if (this.pushedChild) {
        // 被本页压栈的下一页盖住（推荐视频 / 随机连播 / UP 主页）
        this.pushedChild = false;
        this.pageVisible = false;
        if (this.pushWantsPiP && this.player.isPlaying && this.autoPiPWanted() && !this.pipSuppressed) {
          // 进 UP 主页：视频继续播，转成小窗浮在主页上方（V2.1.7）
          this.pushWantsPiP = false;
          this.pipPlayingBefore = true;
          this.enterPiP();
          return;
        }
        this.pushWantsPiP = false;
        // 暂停，并把「自动进小窗」撤掉 —— 否则旧页面虽然已经不可见，
        // 系统仍会在退到桌面时把它拉进小窗，用户看到的就是「明明在播 B，小窗里却是 A」。
        this.disarmPiPAutoStart();
        // 一律按播放器真实状态停：@State 里的 playing 有可能没跟上，
        // 一旦漏停，被盖住的这一路就会在下面继续出声（两段视频同时播的另一个来源）
        if (this.player.isPlaying) {
          this.pausedForPush = true;
        }
        this.player.pause();
        return;
      }
      /**
       * 走到这里说明不是本页压的栈：要么应用退到桌面，要么本页被退掉（返回 / 手势返回）。
       * NavDestination 的 onHidden 对这两种情况一视同仁，所以先按「可能是退后台」处理
       * （不能暂停、不能撤自动小窗，否则退桌面时画中画起不来），
       * 再用一次延迟复核：应用还在前台就说明是「退页」，立刻停声。
       */
      if (this.leavingPage) {
        this.pageVisible = false;
        return;
      }
      // 真正的「退到后台」由 EntryAbility 的 onBackground 广播（onAppBackground）负责，
      // 这里不再自行置位：onHidden 已经分不清退页和退后台，先挂看门狗，再延迟复核。
      this.armHiddenWatchdog();
      setTimeout(() => {
        if (this.leavingPage || this.appInBackground || this.pipActive || this.pipStarting) {
          return;
        }
        // 应用仍在前台、小窗也没起：这是被手势返回退掉的页面，别让声音留在推荐页上
        console.info(`MuLiVideo page left (no pip): stop playback page=${this.pipPageId}`);
        this.pauseForLeave();
      }, 800);
    })
    .onShown(() => {
      console.info(`MuLiVideo onShown pip=${this.pipActive} page=${this.pipPageId}`);
      if (this.pipActive) {
        // 小窗状态下点回应用 / 从 UP 主页返回：同一个播放器回到全屏，停小窗但不停播（V2.1.7）
        console.info(`MuLiVideo onShown restore fullscreen page=${this.pipPageId}`);
        this.pipActive = false;
        this.pipStarting = false;
        this.pipSuppressed = false;
        this.pipPlayingBefore = false;
        this.stopPiP();
        this.pausedForPush = false;
        this.player.ensureAudio();
      }
      this.pushedChild = false;
      this.leavingPage = false;
      this.appInBackground = false;
      this.pageVisible = true;
      this.hiddenAtMs = 0;
      this.hiddenWatchdogStrikes = 0;
      this.clearHiddenWatchdog();
      // V2.2.6（需求 2）：从推荐视频 / UP 主页返回时，子页 aboutToDisappear 会把状态栏内容
      // 改成深色；本页是黑底，必须重新下发浅色并延迟兜底，否则状态栏只剩区域、内容看不见。
      this.reassertStatusBar();
      // 回到栈顶就接管播放权：万一下面那一路还留着，这里一并按住
      this.claimPlayback();
      if (this.pausedForPush) {
        this.pausedForPush = false;
        this.player.play();
      }
      // 回到栈顶：按当前设置重新登记自动进小窗（设置里关掉时 armPiPAutoStart 自己会跳过）
      this.armPiPAutoStart();
      // 从 UP 主页返回时关注态可能已经变了，重新核对一次作者栏
      this.refreshAuthorFollow();
    })
    // 整页铺到屏幕上下沿：NavDestination 默认把状态栏和手势条两条让出来，
    // 露出的是窗口底色（#F5F6F7），上下各一条「白边」。这里让布局忽略安全区，
    // 画布压到状态栏下面（顶部留黑），评论列表铺到屏幕最下沿。
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .backgroundColor($r('app.color.bg_page'))
  }
}
