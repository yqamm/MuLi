/** 主路由（HdsNavigation）的组件 id：画中画要把这个 id 交给系统，才能从 PiP 窗口还原回原页面 */
export const NAV_ID: string = 'muli_main_navigation';

/**
 * 打开一个「按路由参数渲染」的二级页（播放页 / 用户主页 / 收藏夹）。
 *
 * 不要再用 `pushPathByName`：它默认走 `LaunchMode.STANDARD`，会复用同名路由已有的
 * NavDestination 实例。复用之后 `aboutToAppear` 不再执行、构造参数也不会重新传，
 * 表现就是「退出视频 A，再点视频 B，进去还是 A」「推荐列表 / 搜索结果点视频没反应」。
 * 这类页面必须显式 `NEW_INSTANCE`，每次入栈都拿一个新实例。
 */
export function pushParamPage(pathStack: NavPathStack | undefined, name: string, param: Object): void {
  if (pathStack === undefined) {
    return;
  }
  pathStack.pushPath(new NavPathInfo(name, param), { launchMode: LaunchMode.NEW_INSTANCE });
}
