/**
 * 评论过滤（P1-7，参考 PiliNara 的「评论屏蔽」）。
 *
 * 四档：
 *  0 小杯     仅品牌词（账号名 / 评论正文）
 *  1 标准     小杯 + @ 到品牌词（默认）
 *  2 杀戮     标准 + 单字「鱼」「鲸」+ 全角标点高误杀
 *  3 只屏蔽 @ 仅过滤 @ 到人的评论
 * 自定义屏蔽词、自定义屏蔽用户名（各最多 100 条）在所有档位生效（只屏蔽 @ 档只按 @ 判）。
 * 先剥离「回复 @xxx :」前缀再判正文；简繁通吃（魚→鱼、鯨→鲸）。
 */

export class CommentFilterService {
  /** 品牌词（简繁通吃在 normalize 里处理） */
  static readonly BRAND_WORDS: Array<string> = [
    '大肥鱼', '肥鱼', '鲸鱼', '大肥鲸', '鲸鱼娘', '本鲸', '本鱼', '本肥鱼', '主人'
  ];
  /** 杀戮档追加的单字（误杀率高） */
  static readonly KILL_WORDS: Array<string> = ['鱼', '鲸'];
  /** 杀戮档追加的全角标点（AI 味评论特征） */
  static readonly KILL_PUNCT: Array<string> = ['：', '；', '“', '”', '——', '～'];

  static readonly TIER_LABELS: Array<string> = ['小杯', '标准（推荐）', '杀戮', '只屏蔽 @'];
  static readonly TIER_HINTS: Array<string> = [
    '仅过滤含品牌词或品牌账号名的评论',
    '小杯 + 过滤 @ 到品牌词的评论',
    '标准 + 单字「鱼」「鲸」与全角标点，误杀率较高',
    '仅过滤 @ 到品牌词的评论，其余评论全部保留'
  ];
  static readonly SUB_LABELS: Array<string> = ['只滤楼中楼', '整楼隐藏', '不管楼中楼'];
  static readonly SUB_HINTS: Array<string> = [
    '预览回复里屏蔽命中项，回复数同步减少',
    '任一子回复命中即隐藏整个楼层',
    '只过滤主楼评论本身，楼中楼不做处理'
  ];

  /** 简繁归一化 + 小写化 */
  static normalize(text: string): string {
    return text.replace(/魚/g, '鱼').replace(/鯨/g, '鲸').replace(/魚/g, '鱼').toLowerCase();
  }

  /** 拆分自定义词（中英文逗号 / 顿号 / 分号 / 换行） */
  static splitWords(text: string): Array<string> {
    const out: Array<string> = [];
    const parts: Array<string> = text.split(/[,，、;；\n]/);
    for (let i = 0; i < parts.length; i++) {
      const word: string = parts[i].trim();
      if (word.length > 0 && out.indexOf(word) < 0 && out.length < 100) {
        out.push(word);
      }
    }
    return out;
  }

  /** 去掉「回复 @xxx :」前缀，只看正文（PiliNara 同款正则） */
  static stripReplyPrefix(line: string): string {
    return line.replace(/^回复\s*@[^\s:：]+\s*[:：]\s*/, '');
  }

  static containsAny(text: string, words: Array<string>): boolean {
    for (let i = 0; i < words.length; i++) {
      const word: string = words[i];
      if (word.length > 0 && text.indexOf(CommentFilterService.normalize(word)) >= 0) {
        return true;
      }
    }
    return false;
  }

  /** 是否含 @ 品牌词（如「@大肥鱼」「@ 大肥鱼」） */
  static hasMentionBrand(text: string): boolean {
    const norm: string = CommentFilterService.normalize(text);
    for (let i = 0; i < CommentFilterService.BRAND_WORDS.length; i++) {
      if (new RegExp('@\\s*' + CommentFilterService.BRAND_WORDS[i]).test(norm)) {
        return true;
      }
    }
    return false;
  }

  /** 账号名是否命中（tier=3 不按账号名屏蔽） */
  static nameHit(name: string, tier: number, customNames: Array<string>): boolean {
    if (tier === 3 || name.length === 0) {
      return false;
    }
    const norm: string = CommentFilterService.normalize(name);
    if (CommentFilterService.containsAny(norm, CommentFilterService.BRAND_WORDS)) {
      return true;
    }
    if (CommentFilterService.containsAny(norm, customNames)) {
      return true;
    }
    if (tier >= 2) {
      for (let i = 0; i < CommentFilterService.KILL_WORDS.length; i++) {
        if (norm.indexOf(CommentFilterService.KILL_WORDS[i]) >= 0) {
          return true;
        }
      }
    }
    return false;
  }

  /** 正文是否命中 */
  static textHit(message: string, tier: number, customWords: Array<string>): boolean {
    if (message.length === 0) {
      return false;
    }
    const lines: Array<string> = message.split('\n');
    const normLines: Array<string> = [];
    for (let i = 0; i < lines.length; i++) {
      normLines.push(CommentFilterService.normalize(CommentFilterService.stripReplyPrefix(lines[i])));
    }
    const normAll: string = normLines.join('\n');
    if (tier === 3) {
      return CommentFilterService.hasMentionBrand(normAll);
    }
    // 0/1/2 档：品牌词 + 自定义词
    if (CommentFilterService.containsAny(normAll, CommentFilterService.BRAND_WORDS)) {
      return true;
    }
    if (CommentFilterService.containsAny(normAll, customWords)) {
      return true;
    }
    // 1/2 档：@ 品牌词
    if (tier >= 1 && CommentFilterService.hasMentionBrand(normAll)) {
      return true;
    }
    // 2 档：单字 + 全角标点
    if (tier >= 2) {
      if (CommentFilterService.containsAny(normAll, CommentFilterService.KILL_WORDS)) {
        return true;
      }
      if (CommentFilterService.containsAny(normAll, CommentFilterService.KILL_PUNCT)) {
        return true;
      }
    }
    return false;
  }

  /** 首次开启时的默认品牌词说明（设置页提示用） */
  static brandHint(): string {
    return '大肥鱼、肥鱼、鲸鱼、大肥鲸、鲸鱼娘、本鲸、本鱼、本肥鱼、主人';
  }
}
