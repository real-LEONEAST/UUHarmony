// SPDX-License-Identifier: GPL-3.0-only
export function virtualIssueText(value:string):string {
 switch(value){
  case 'unknown_key':return '按键暂不识别，按下不会发送输入';case 'unknown_combination':return '组合键含未知按键，整键不会执行';case 'invalid_combination':return '组合键格式无效，整键不会执行';
  case 'unverified_local_function':return '此本地功能待适配';case 'unknown_control':return '此控件类型待适配';case 'macro_unsupported':return '旧版宏暂不支持';
  case 'press_lock_unsupported':return '该类型不支持按住锁定';case 'auto_hide_unverified':return '自动隐藏待适配';case 'drag_semantics_unverified':return '拖动行为待适配';case 'deadzone_unverified':return '方向死区待适配';
  case 'game_view_control_unverified':return '游戏视角控制待适配';case 'scene_auto_hide_unverified':return '场景自动隐藏待适配';case 'game_touch_forbidden_unverified':return '游戏触摸限制待适配';
  case 'unknown_direction':return '方向键无法识别，按下不会发送输入';case 'macro_invalid':return '宏步骤格式无效，整键不会执行';case 'macro_unknown_key':return '宏含未知按键，整键不会执行';case 'macro_too_long':return '宏总时长超过10分钟，已禁用';
  case 'invalid_deadzone':return '死区超出0到100，已禁用';case 'invalid_sensitivity':return '灵敏度超出范围，已禁用';case 'invalid_zoom':return '缩放倍率超出范围，已禁用';case 'move_to_click_ignored':return '该类型不支持移动点击，已忽略此项';
  default:return '此功能待适配';
 }
}
