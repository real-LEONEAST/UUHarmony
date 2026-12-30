export interface DesktopPlatform {
  macTarget: boolean;
  harmonyHost: boolean;
}

export interface MobileDesktopReturn extends DesktopPlatform {
  deviceKey: string;
  accountKey: string;
  watch: boolean;
  expiresAt: number;
  claimed: boolean;
  authReady?: Promise<void>;
}

export function recoverableDesktopFailure(reason: string): boolean {
  switch (reason) {
    case 'surface_destroyed':
    case 'control_channel_closed':
    case 'peer_failed':
    case 'peer_poll_failure':
    case 'websocket_transport_error':
    case 'ws_message_error':
    case 'remote_socket_lost':
    case 'signal_timeout':
    case 'handshake_deadline':
    case 'join_transport_failure':
    case 'stale_join_response':
      return true;
    default:
      return false;
  }
}

export function offerAvcRetry(codec: number, reason: string): boolean {
  if (codec !== 2) {
    return false;
  }
  // Any H.265 first-frame/decode failure is a codec problem, so offer an H.264 retry.
  return reason === 'remote_hevc_unsupported' || reason === 'media/unsupported_codec' ||
    reason === 'no_sdp_answer' || reason.startsWith('video/');
}

export function remoteFailureMessage(reason: string): string {
  if (reason === 'signal_ack_900005') {
    return '当前账号已有其他远控会话，请先断开其他会话后重试（900005）。';
  }
  if (/^signal_ack_[0-9]{1,6}$/.test(reason)) {
    return '信令服务拒绝了控制请求（' + reason.slice('signal_ack_'.length) + '）。';
  }
  switch (reason.split(' ')[0]) {
    case 'video/no_rtp': return '远控通道已连接，但未收到桌面视频。';
    case 'video/no_access_unit':
    case 'video/waiting_parameter_sets_idr': return '已收到桌面视频，等待可解码的关键帧超时。';
    case 'video/no_decoder_input':
    case 'video/no_decode_output': return '手机未能解码桌面首帧。';
    case 'video/no_surface_render': return '已解码，但手机未能显示桌面首帧。';
    case 'handshake_deadline':
    case 'signal_timeout': return '建立远控通道超时。';
    case 'peer_failed':
    case 'control_channel_closed':
    case 'remote_socket_lost':
    case 'websocket_transport_error': return '远控连接已中断。';
    case 'join_room_device_offline': return '目标设备当前离线（2001），请确认设备已开机或唤醒、网络正常且 UU 远程显示在线后重试';
    case 'join_invalid_assistance_credentials': return '设备 ID 或验证码不正确（1131），请核对后重试';
    case 'join_room_rejected_2007': return 'UU 服务判定控制端版本过低（2007），请更新 UUHarmony。';
    default: return '连接失败：' + reason;
  }
}
