/**
 * 黑名单管理（P1-8，参考 PiliNara）。
 *
 * 列表：GET /x/relation/blacks?pn={page}&ps=50&re_version=0&jsonp=jsonp&csrf={csrf}
 *       返回 data.list[]（mid / uname / face / mtime）+ data.total
 * 取消：POST /x/relation/modify  form: fid / act=6（取消拉黑）/ re_src=11 / extend_content / csrf
 */

import { BiliCookie, BiliHttp, J } from './BiliHttp';

const TAG: string = 'BlacklistService';

export class BlacklistUser {
  mid: number = 0;
  uname: string = '';
  face: string = '';
  /** 拉黑时间戳（秒） */
  mtime: number = 0;
}

export class BlacklistPage {
  items: Array<BlacklistUser> = [];
  total: number = 0;
}

export class BlacklistService {
  static readonly PAGE_SIZE: number = 50;

  private static checkLogin(): string {
    const csrf: string = BiliCookie.csrf();
    if (!BiliCookie.isLogin() || csrf.length === 0) {
      throw new Error('请先登录后再查看黑名单');
    }
    return csrf;
  }

  /** 分页拉取黑名单 */
  static async list(page: number): Promise<BlacklistPage> {
    const csrf: string = BlacklistService.checkLogin();
    const pn: number = page > 0 ? page : 1;
    const query: Record<string, string> = {
      'pn': `${pn}`,
      'ps': `${BlacklistService.PAGE_SIZE}`,
      're_version': '0',
      'jsonp': 'jsonp',
      'csrf': csrf
    };
    const body: Record<string, Object> = await BiliHttp.getJson(
      BiliHttp.API_HOST, '/x/relation/blacks', query, 'https://www.bilibili.com/');
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `黑名单加载失败（${code}）`);
    }
    const result: BlacklistPage = new BlacklistPage();
    const data: Record<string, Object> = J.obj(body, 'data');
    result.total = J.num(data, 'total');
    const list: Array<Object> = J.arr(data, 'list');
    for (let i = 0; i < list.length; i++) {
      const raw: Record<string, Object> = list[i] as Record<string, Object>;
      const user: BlacklistUser = new BlacklistUser();
      user.mid = J.num(raw, 'mid');
      user.uname = J.str(raw, 'uname');
      user.face = J.str(raw, 'face');
      user.mtime = J.num(raw, 'mtime');
      result.items.push(user);
    }
    return result;
  }

  /** 取消拉黑（act=6） */
  static async unblock(mid: number): Promise<void> {
    if (mid <= 0) {
      throw new Error('用户信息缺失');
    }
    const csrf: string = BlacklistService.checkLogin();
    const form: Record<string, string> = {};
    form['fid'] = `${mid}`;
    form['act'] = '6';
    form['re_src'] = '11';
    form['gaia_source'] = 'web_main';
    form['spmid'] = '333.1387';
    form['extend_content'] = JSON.stringify({
      entity: 'user',
      entity_id: mid,
      entity_type: 'user',
      source: 'space',
      action: 'unblock'
    });
    form['csrf'] = csrf;
    const body: Record<string, Object> = await BiliHttp.postForm(
      BiliHttp.API_HOST, '/x/relation/modify', form, `https://space.bilibili.com/${mid}`);
    const code: number = J.num(body, 'code');
    if (code !== 0) {
      const message: string = J.str(body, 'message');
      throw new Error(message.length > 0 ? message : `取消拉黑失败（${code}）`);
    }
    console.info(`${TAG} unblock mid=${mid}`);
  }
}
