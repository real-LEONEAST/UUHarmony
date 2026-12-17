// HarmonyOS screen -> encoder surface; event injection uses local system consent.
#include <multimedia/player_framework/native_avscreen_capture.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <native_window/external_window.h>
#include <multimodalinput/oh_input_manager.h>
#include <multimodalinput/oh_key_code.h>
#include <hilog/log.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <deque>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

extern "C" int uu_host_audio_prepare(bool);
extern "C" void uu_host_audio_pcm(const unsigned char*, size_t);
// OHOS pasteboard bridge (entry/src/main/cpp/pc_host/host_clipboard.cc, same libuuhost link).
extern "C" int uu_ohos_clipboard_open();
extern "C" int uu_ohos_clipboard_set(const uint8_t* text, size_t length);
namespace steamsir::ohos {
// Standard X11 keysyms emitted by the shared Windows VK mapping.
constexpr unsigned long kBackspace = 0xff08;
constexpr unsigned long kTab = 0xff09;
constexpr unsigned long kEnter = 0xff0d;
constexpr unsigned long kKeypadEnter = 0xff8d;
constexpr unsigned long kEscape = 0xff1b;
constexpr unsigned long kDelete = 0xffff;
constexpr unsigned long kHome = 0xff50;
constexpr unsigned long kLeft = 0xff51;
constexpr unsigned long kUp = 0xff52;
constexpr unsigned long kRight = 0xff53;
constexpr unsigned long kDown = 0xff54;
constexpr unsigned long kPageUp = 0xff55;
constexpr unsigned long kPageDown = 0xff56;
constexpr unsigned long kEnd = 0xff57;
constexpr unsigned long kInsert = 0xff63;
constexpr unsigned long kShiftLeft = 0xffe1;
constexpr unsigned long kShiftRight = 0xffe2;
constexpr unsigned long kControlLeft = 0xffe3;
constexpr unsigned long kControlRight = 0xffe4;
constexpr unsigned long kCapsLock = 0xffe5;
constexpr unsigned long kAltLeft = 0xffe9;
constexpr unsigned long kAltRight = 0xffea;
constexpr unsigned long kMetaLeft = 0xffeb;
constexpr unsigned long kMetaRight = 0xffec;
constexpr unsigned long kNumLock = 0xff7f;
constexpr unsigned long kScrollLock = 0xff14;
constexpr unsigned long kPause = 0xff13;
constexpr unsigned long kFunctionFirst = 0xffbe;
constexpr unsigned long kFunctionLast = 0xffc9;
constexpr unsigned long kKeypadDigitFirst = 0xffb0;
constexpr unsigned long kKeypadDigitLast = 0xffb9;
constexpr size_t kMaxFrames = 8;
constexpr size_t kMaxFrameBytes = 8 * 1024 * 1024;
constexpr int kWheelUpButton = 4;
constexpr int kWheelDownButton = 5;
constexpr int kWheelLeftButton = 6;
constexpr int kWheelRightButton = 7;
// MMI uses wheel angle multiplied by the configured row count; its default
// mouse mapping is three rows for a 15-degree detent (MouseTransformProcessor).
constexpr float kWheelDegreesPerDetent = 15.0f;
constexpr float kDefaultWheelRows = 3.0f;
constexpr float kWheelStep = kWheelDegreesPerDetent * kDefaultWheelRows;
std::mutex api_mutex;
std::mutex frame_mutex;
std::mutex ui_mutex;
std::mutex input_mutex;
OH_AVCodec* encoder = nullptr;
OH_AVScreenCapture* capture = nullptr;
bool capture_show_cursor = false; // Protected by api_mutex, like capture.
// Owned by this capture only. Never carry a window ID into a new session.
std::atomic<uint32_t> capture_generation{1};
std::atomic<int32_t> privacy_window{0};  // Also read by the remote keyboard injector.
OHNativeWindow* surface = nullptr;
struct VideoProfile {
  int width;
  int height;
  int fps_limit;
};
VideoProfile encoder_profile{};
VideoProfile capture_profile{};
int viewer_fps = 30;
std::deque<std::vector<uint8_t>> frames;
std::vector<uint8_t> codec_data;
uint64_t codec_data_size = 0;
bool needs_idr = true;
std::atomic<bool> accept_input{false};
std::atomic<bool> media_stopping{false};
std::atomic<bool> idr_requested_by_overflow{false};
std::atomic<int64_t> last_overflow_idr_ms{0};
std::atomic<int> capture_state{-1};
std::atomic<int> media_error{0};
std::atomic<uint32_t> capture_fps_limit{0};
std::atomic<uint64_t> frame_count{0};
std::atomic<uint64_t> output_size{0};
std::atomic<uint64_t> encoded_size{0};
std::string message;
std::vector<uint8_t> qr;
int qr_edge = 0;
uint32_t qr_version = 0;
bool refresh = false;
std::atomic<int> target_display{0};
std::atomic<int> requested_fps{30};
std::atomic<int> pointer_x{0};
std::atomic<int> pointer_y{0};
std::atomic<int> display_width{1};
std::atomic<int> display_height{1};
std::set<int> held_keys;
std::set<int> held_buttons;

void OnError(OH_AVCodec*, int32_t code, void*) { media_error.store(code ? code : -1); }
int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now().time_since_epoch()).count();
}
void ObserveFormat(OH_AVFormat* format) {
  int32_t width = 0;
  int32_t height = 0;
  if (!format) return;
  if (!OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_WIDTH, &width) ||
      !OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_HEIGHT, &height) ||
      width <= 0 || height <= 0) {
    if (!OH_AVFormat_GetIntValue(format, OH_MD_KEY_WIDTH, &width) ||
        !OH_AVFormat_GetIntValue(format, OH_MD_KEY_HEIGHT, &height)) return;
  }
  if (width <= 0 || height <= 0 || width > 8192 || height > 8192) return;
  const uint64_t size = (static_cast<uint64_t>(width) << 32) | static_cast<uint32_t>(height);
  std::lock_guard<std::mutex> lock(frame_mutex);
  const uint64_t previous = output_size.exchange(size);
  if (previous != size) {
    if (previous == 0 && codec_data_size == 0) codec_data_size = size;
    if (previous != 0) { frames.clear(); needs_idr = true; }
    OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, "UUHarmony", "AVC output size=%{public}dx%{public}d", width, height);
  }
}
void OnFormat(OH_AVCodec*, OH_AVFormat* format, void*) {
  if (media_stopping.load(std::memory_order_acquire)) return;
  ObserveFormat(format);
}
void OnInput(OH_AVCodec*, uint32_t, OH_AVBuffer*, void*) {}
void OnOutput(OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void*) {
  if (media_stopping.load(std::memory_order_acquire)) {
    OH_VideoEncoder_FreeOutputBuffer(codec, index);
    return;
  }
  if (output_size.load() == 0 && frame_count.load() < 3) {
    OH_AVFormat* format = OH_VideoEncoder_GetOutputDescription(codec);
    if (format) {
      ObserveFormat(format);
      OH_AVFormat_Destroy(format);
    }
  }
  OH_AVCodecBufferAttr attr{};
  uint8_t* data = OH_AVBuffer_GetAddr(buffer);
  if (OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK && data &&
      attr.offset >= 0 && attr.size > 0 && static_cast<size_t>(attr.size) <= kMaxFrameBytes &&
      static_cast<int64_t>(attr.offset) + attr.size <= OH_AVBuffer_GetCapacity(buffer)) {
    std::lock_guard<std::mutex> lock(frame_mutex);
    if (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) {
      codec_data.assign(data + attr.offset, data + attr.offset + attr.size);
      codec_data_size = output_size.load();
    } else {
      const bool idr = attr.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME;
      if (frames.size() >= kMaxFrames) {
        frames.clear();
        needs_idr = true;
        // Dropped P frames leave the viewer undecodable until a new keyframe.
        idr_requested_by_overflow.store(true, std::memory_order_release);
      }
      if (!needs_idr || idr) {
        std::vector<uint8_t> bytes;
        if (idr) {
          if (codec_data_size == output_size.load()) bytes = codec_data;
          needs_idr = false;
        }
        bytes.insert(bytes.end(), data + attr.offset, data + attr.offset + attr.size);
        frames.push_back(std::move(bytes));
        if (idr) encoded_size.store(output_size.load());
        const uint64_t count = frame_count.fetch_add(1) + 1;
        if (count <= 3) {
          OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, "UUHarmony", "Encoded frame=%{public}llu bytes=%{public}d keyframe=%{public}d",
                       static_cast<unsigned long long>(count), attr.size, static_cast<int>(idr));
        }
      }
    }
  }
  OH_VideoEncoder_FreeOutputBuffer(codec, index);
}
void OnState(OH_AVScreenCapture* session, OH_AVScreenCaptureStateCode state, void*) {
  if (media_stopping.load(std::memory_order_acquire)) return;
  if (state == OH_SCREEN_CAPTURE_STATE_STARTED) {
    const int code = OH_AVScreenCapture_SetMaxVideoFrameRate(session, requested_fps.load());
    if (code != 0) media_error.store(code);
  }
  capture_state.store(static_cast<int>(state));
  accept_input.store(state == OH_SCREEN_CAPTURE_STATE_STARTED);
  OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, "UUHarmony", "Capture state=%{public}d", static_cast<int>(state));
}
void OnCaptureError(OH_AVScreenCapture*, int32_t code, void*) {
  if (media_stopping.load(std::memory_order_acquire)) return;
  media_error.store(code ? code : -1);
}
void OnCaptureData(OH_AVScreenCapture*, OH_AVBuffer* buffer, OH_AVScreenCaptureBufferType type, int64_t, void*) {
 if(media_stopping.load(std::memory_order_acquire))return;
 if(type!=OH_SCREEN_CAPTURE_BUFFERTYPE_AUDIO_INNER||!buffer)return;
 OH_AVCodecBufferAttr attr{};
 if(OH_AVBuffer_GetBufferAttr(buffer,&attr)!=AV_ERR_OK||attr.offset<0||attr.size<=0||static_cast<int64_t>(attr.offset)+attr.size>OH_AVBuffer_GetCapacity(buffer))return;
 const auto* data=OH_AVBuffer_GetAddr(buffer);if(data)uu_host_audio_pcm(data+attr.offset,static_cast<size_t>(attr.size));
}
void StopEncoder() {
  media_stopping.store(true, std::memory_order_release);
  accept_input.store(false);
  if (encoder) { OH_VideoEncoder_Stop(encoder); OH_VideoEncoder_Destroy(encoder); encoder = nullptr; }
  if (surface) { OH_NativeWindow_DestroyNativeWindow(surface); surface = nullptr; }
  encoder_profile = {};
}
void StopMedia() {
  media_stopping.store(true, std::memory_order_release);
  capture_generation.fetch_add(1);
  privacy_window = 0;
  accept_input.store(false);
  if (capture) { OH_AVScreenCapture_StopScreenCapture(capture); OH_AVScreenCapture_Release(capture); capture = nullptr; }
  uu_host_audio_prepare(false);
  StopEncoder();
  capture_profile = {};
  std::lock_guard<std::mutex> lock(frame_mutex);
  frames.clear(); codec_data.clear(); codec_data_size = 0; needs_idr = true;
  frame_count.store(0);
  output_size.store(0);
  encoded_size.store(0);
  capture_fps_limit.store(0);
  idr_requested_by_overflow.store(false, std::memory_order_release);
  capture_state.store(-1);
}
int StartEncoder(const VideoProfile& profile) {
  encoder = OH_VideoEncoder_CreateByMime("video/avc");
  if (!encoder) return -1;
  OH_AVCodecCallback callbacks{OnError, OnFormat, OnInput, OnOutput};
  int code = OH_VideoEncoder_RegisterCallback(encoder, callbacks, nullptr);
  OH_AVFormat* format = OH_AVFormat_Create();
  if (!format) return -1;
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, profile.width);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, profile.height);
  OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE, profile.fps_limit);
  OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, 8000000);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, BITRATE_MODE_CBR);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, 1000);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_PROFILE, AVC_PROFILE_BASELINE);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODER_ENABLE_B_FRAME, 0);
  if (code == AV_ERR_OK) code = OH_VideoEncoder_Configure(encoder, format);
  OH_AVFormat_Destroy(format);
  if (code == AV_ERR_OK) code = OH_VideoEncoder_GetSurface(encoder, &surface);
  if (code == AV_ERR_OK) code = OH_VideoEncoder_Prepare(encoder);
  if (code == AV_ERR_OK) code = OH_VideoEncoder_Start(encoder);
  if (code == AV_ERR_OK) encoder_profile = profile;
  return code;
}
void RequestEncoderIdr() {
  if (!encoder) return;
  OH_AVFormat* format = OH_AVFormat_Create();
  if (!format) return;
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_REQUEST_I_FRAME, 1);
  OH_VideoEncoder_SetParameter(encoder, format);
  OH_AVFormat_Destroy(format);
}
int KeyCode(unsigned long symbol) {
  if (symbol >= 'a' && symbol <= 'z') return KEYCODE_A + symbol - 'a';
  if (symbol >= 'A' && symbol <= 'Z') return KEYCODE_A + symbol - 'A';
  if (symbol >= '0' && symbol <= '9') return KEYCODE_0 + symbol - '0';
  if (symbol >= kFunctionFirst && symbol <= kFunctionLast) return KEYCODE_F1 + symbol - kFunctionFirst;
  if (symbol >= kKeypadDigitFirst && symbol <= kKeypadDigitLast) return KEYCODE_NUMPAD_0 + symbol - kKeypadDigitFirst;
  switch (symbol) {
    case kBackspace: return KEYCODE_DEL;
    case kTab: return KEYCODE_TAB;
    case kEnter: case kKeypadEnter: return KEYCODE_ENTER;
    case kEscape: return KEYCODE_ESCAPE;
    case kDelete: return KEYCODE_FORWARD_DEL;
    case kHome: return KEYCODE_MOVE_HOME;
    case kLeft: return KEYCODE_DPAD_LEFT;
    case kUp: return KEYCODE_DPAD_UP;
    case kRight: return KEYCODE_DPAD_RIGHT;
    case kDown: return KEYCODE_DPAD_DOWN;
    case kPageUp: return KEYCODE_PAGE_UP;
    case kPageDown: return KEYCODE_PAGE_DOWN;
    case kEnd: return KEYCODE_MOVE_END;
    case kInsert: return KEYCODE_INSERT;
    case kShiftLeft: return KEYCODE_SHIFT_LEFT;
    case kShiftRight: return KEYCODE_SHIFT_RIGHT;
    case kControlLeft: return KEYCODE_CTRL_LEFT;
    case kControlRight: return KEYCODE_CTRL_RIGHT;
    case kCapsLock: return KEYCODE_CAPS_LOCK;
    case kAltLeft: return KEYCODE_ALT_LEFT;
    case kAltRight: return KEYCODE_ALT_RIGHT;
    case kMetaLeft: return KEYCODE_META_LEFT;
    case kMetaRight: return KEYCODE_META_RIGHT;
    case kNumLock: return KEYCODE_NUM_LOCK;
    case kScrollLock: return KEYCODE_SCROLL_LOCK;
    case kPause: return KEYCODE_BREAK;
    case ' ': return KEYCODE_SPACE;
    case '-': return KEYCODE_MINUS;
    case '=': return KEYCODE_EQUALS;
    case '[': return KEYCODE_LEFT_BRACKET;
    case ']': return KEYCODE_RIGHT_BRACKET;
    case '\\': return KEYCODE_BACKSLASH;
    case ';': return KEYCODE_SEMICOLON;
    case '\'': return KEYCODE_APOSTROPHE;
    case ',': return KEYCODE_COMMA;
    case '.': return KEYCODE_PERIOD;
    case '/': return KEYCODE_SLASH;
    case '`': return KEYCODE_GRAVE;
    default: return -1;
  }
}
int SendKey(int key, bool down) {
  Input_KeyEvent* event = OH_Input_CreateKeyEvent();
  if (!event) return -1;
  OH_Input_SetKeyEventKeyCode(event, key);
  OH_Input_SetKeyEventDisplayId(event, target_display.load());
  OH_Input_SetKeyEventAction(event, down ? KEY_ACTION_DOWN : KEY_ACTION_UP);
  int code = OH_Input_InjectKeyEvent(event);
  OH_Input_DestroyKeyEvent(&event);
  return code;
}
int SendMouse(int action, int button, int axis = -1, float value = 0,
              int x = -1, int y = -1) {
  Input_MouseEvent* event = OH_Input_CreateMouseEvent();
  if (!event) return -1;
  OH_Input_SetMouseEventAction(event, action);
  OH_Input_SetMouseEventDisplayId(event, target_display.load());
  OH_Input_SetMouseEventDisplayX(event, x < 0 ? pointer_x.load() : x);
  OH_Input_SetMouseEventDisplayY(event, y < 0 ? pointer_y.load() : y);
  OH_Input_SetMouseEventButton(event, button);
  if (axis >= 0) { OH_Input_SetMouseEventAxisType(event, axis); OH_Input_SetMouseEventAxisValue(event, value); }
  int code = OH_Input_InjectMouseEvent(event);
  OH_Input_DestroyMouseEvent(&event);
  return code;
}

int SendWheelLocked(int button) {
  const int axis = button <= kWheelDownButton ? MOUSE_AXIS_SCROLL_VERTICAL
                                            : MOUSE_AXIS_SCROLL_HORIZONTAL;
  const float value = (button == kWheelUpButton || button == kWheelLeftButton)
                          ? -kWheelStep : kWheelStep;
  // ArkUI removes zero-valued BEGIN axes from hit testing. Keep the direction
  // on BEGIN, then send UPDATE explicitly for injected events with no tool ID.
  int code = SendMouse(MOUSE_ACTION_AXIS_BEGIN, MOUSE_BUTTON_NONE, axis, value);
  if (code != INPUT_SUCCESS) return code;
  // BEGIN/END delimit the gesture; UPDATE carries the actual scroll distance.
  code = SendMouse(MOUSE_ACTION_AXIS_UPDATE, MOUSE_BUTTON_NONE, axis, value);
  const int end = SendMouse(MOUSE_ACTION_AXIS_END, MOUSE_BUTTON_NONE, axis, 0);
  return code == INPUT_SUCCESS ? end : code;
}

// input_mutex also protects the pressed-button state used by move events.
int MoveMouseLocked(int x, int y) {
  if (!accept_input.load()) return -1;
  x = std::clamp(x, 0, display_width.load() - 1);
  y = std::clamp(y, 0, display_height.load() - 1);
  // WindowManager's MoveDragController rejects mouse moves without LEFT.
  // OH_Input_InjectMouseEvent replaces ButtonId on every event, including MOVE.
  const int button = held_buttons.count(MOUSE_BUTTON_LEFT)
                         ? MOUSE_BUTTON_LEFT
                         : held_buttons.empty() ? MOUSE_BUTTON_NONE
                                                : *held_buttons.begin();
  int code = SendMouse(MOUSE_ACTION_MOVE, button, -1, 0, x, y);
  if (code == 0) { pointer_x.store(x); pointer_y.store(y); }
  return code;
}
}  // namespace steamsir::ohos
using namespace steamsir::ohos;

extern "C" int uu_media_start_options_for_pc(int width, int height, bool sound, int fps_limit,
                                             bool show_cursor, bool primary, int max_width, int max_height) {
  std::lock_guard<std::mutex> lock(api_mutex);
  StopMedia();
  media_stopping.store(false, std::memory_order_release);
  media_error.store(0);
  frame_count.store(0);
  output_size.store(0);
  encoded_size.store(0);
  idr_requested_by_overflow.store(false, std::memory_order_release);
  last_overflow_idr_ms.store(0);
  viewer_fps = 30;
  requested_fps.store(30);
  const VideoProfile initial{width, height, fps_limit};
  int code = -1;
  // Surface input can change size up to the dimensions configured on the encoder.
  // Keep the exact-profile startup for encoders that cannot accept the full display.
  if (max_width >= width && max_height >= height && max_width <= 8192 && max_height <= 8192 &&
      (max_width > width || max_height > height || fps_limit < 60)) {
    auto* capability = OH_AVCodec_GetCapability("video/avc", true);
    if (capability && OH_AVCapability_AreVideoSizeAndFrameRateSupported(capability, max_width, max_height, 60)) {
      code = StartEncoder({max_width, max_height, 60});
      if (code != AV_ERR_OK) { StopMedia(); media_error.store(0); media_stopping.store(false, std::memory_order_release); }
    }
  }
  if (code != AV_ERR_OK) code = StartEncoder(initial);
  if (code != AV_ERR_OK) { StopMedia(); return code; }
  if (uu_host_audio_prepare(sound) != 0) { StopMedia(); return -1; }
  capture = OH_AVScreenCapture_Create();
  if (!capture) { StopMedia(); return -1; }
  OH_AVScreenCaptureConfig config{};
  config.captureMode = primary ? OH_CAPTURE_HOME_SCREEN : OH_CAPTURE_SPECIFIED_SCREEN;
  config.videoInfo.videoCapInfo.displayId = static_cast<uint64_t>(target_display.load());
  config.dataType = OH_ORIGINAL_STREAM;
  if(sound){config.audioInfo.innerCapInfo={48000,2,OH_ALL_PLAYBACK};}
  config.videoInfo.videoCapInfo.videoFrameWidth = width;
  config.videoInfo.videoCapInfo.videoFrameHeight = height;
  config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
  code = OH_AVScreenCapture_SetStateCallback(capture, OnState, nullptr);
  if (code == 0) code = OH_AVScreenCapture_SetErrorCallback(capture, OnCaptureError, nullptr);
  if (code == 0 && sound) code = OH_AVScreenCapture_SetDataCallback(capture, OnCaptureData, nullptr);
  if (code == 0) code = OH_AVScreenCapture_SetMicrophoneEnabled(capture, false);
  if (code == 0) code = OH_AVScreenCapture_Init(capture, config);
  // Keep the system screen picker in public builds.
  capture_show_cursor = show_cursor;
  if (code == 0) code = OH_AVScreenCapture_ShowCursor(capture, capture_show_cursor);
  capture_profile = initial;
  capture_fps_limit.store(initial.fps_limit);
  if (code == 0) code = OH_AVScreenCapture_StartScreenCaptureWithSurface(capture, surface);
  if (code != 0) StopMedia();
  return code;
}
extern "C" int uu_media_start_options(int width, int height, bool sound) {
  return uu_media_start_options_for_pc(width, height, sound, 60, true, false, width, height);
}
extern "C" int uu_media_start(int width,int height){return uu_media_start_options(width,height,false);}
extern "C" void uu_media_stop() { std::lock_guard<std::mutex> lock(api_mutex); StopMedia(); }
extern "C" int uu_media_state() { return media_error.load() ? -2 : capture_state.load(); }
extern "C" uint64_t uu_media_frame_count() { return frame_count.load(); }
extern "C" uint32_t uu_media_capture_generation() {
  const auto session = capture_generation.load();
  return !media_stopping.load() && uu_media_state() == OH_SCREEN_CAPTURE_STATE_STARTED ? session : 0;
}

extern "C" int uu_media_privacy_window(int32_t id, uint32_t session) {
  std::lock_guard<std::mutex> lock(api_mutex);
  // Creation and destruction are asynchronous. Ignore stale cleanup, reject stale opens.
  if (!session || session != capture_generation.load()) return id ? -1 : 0;
  if (!id && !privacy_window) return 0;
  if (!capture || id < 0 || (id && (privacy_window.load() || !uu_media_capture_generation()))) return -1;
  auto* filter = OH_AVScreenCapture_CreateContentFilter();
  if (!filter) return -2;
  // The exit hint is part of the mask. An empty filter clears the exclusion.
  int code = id ? OH_AVScreenCapture_ContentFilter_AddWindowContent(filter, &id, 1) : 0;
  if (!code) code = OH_AVScreenCapture_ExcludeContent(capture, filter);
  OH_AVScreenCapture_ReleaseContentFilter(filter);
  if (!code) {
    privacy_window = id;
    // Keep the same cursor policy when replacing or clearing the window filter.
    // A runtime cursor update may be unsupported. The exclusion is still live.
    const int cursor_code = OH_AVScreenCapture_ShowCursor(capture, capture_show_cursor);
    OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, "UUHarmony",
                 "Privacy cursor embedded=%{public}d result=%{public}d", int(capture_show_cursor), cursor_code);
  }
  OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, "UUHarmony", "Privacy filter id=%{public}d result=%{public}d", id, code);
  return code;
}

extern "C" uint64_t uu_media_output_size() { return encoded_size.load(); }
extern "C" uint32_t uu_media_capture_fps_limit() {
  return uu_media_state() == OH_SCREEN_CAPTURE_STATE_STARTED ? capture_fps_limit.load() : 0;
}
extern "C" int uu_media_update_profile(int width, int height, int fps_limit) {
  std::lock_guard<std::mutex> lock(api_mutex);
  if (!capture || capture_state.load() != OH_SCREEN_CAPTURE_STATE_STARTED) return 1;
  if (!encoder || media_error.load() || width < 1 || height < 1 || fps_limit < 30 ||
      width > encoder_profile.width || height > encoder_profile.height || fps_limit > encoder_profile.fps_limit) return -2;

  const int previous_fps = requested_fps.load();
  const int fps = std::min(viewer_fps, fps_limit);
  if (fps != previous_fps && OH_AVScreenCapture_SetMaxVideoFrameRate(capture, fps) != 0) return -2;

  const uint64_t expected_size = (static_cast<uint64_t>(width) << 32) | static_cast<uint32_t>(height);
  const uint64_t actual_size = output_size.load();
  const bool resize = width != capture_profile.width || height != capture_profile.height ||
                      (actual_size != 0 && actual_size != expected_size);
  if (resize) {
    const int code = OH_AVScreenCapture_ResizeCanvas(capture, width, height);
    if (code != 0) {
      if (fps != previous_fps) OH_AVScreenCapture_SetMaxVideoFrameRate(capture, previous_fps);
      OH_LOG_Print(LOG_APP, LOG_WARN, 0xFF00, "UUHarmony", "Capture resize rejected: %{public}dx%{public}d result=%{public}d",
                   width, height, code);
      return -2;
    }
  }

  capture_profile = {width, height, fps_limit};
  capture_fps_limit.store(fps_limit);
  requested_fps.store(fps);
  if (resize) {
    { std::lock_guard<std::mutex> guard(frame_mutex); frames.clear(); needs_idr = true; }
    RequestEncoderIdr();
  }
  return 0;
}
extern "C" int uu_video_config(uint32_t fps, uint32_t kbps) {
  std::lock_guard<std::mutex> lock(api_mutex);
  if (!encoder || capture_state.load() != OH_SCREEN_CAPTURE_STATE_STARTED || fps < 1 || fps > 60) return -1;
  const int effective_fps = std::min(static_cast<int>(fps), capture_profile.fps_limit);
  const int capture_code = OH_AVScreenCapture_SetMaxVideoFrameRate(capture, effective_fps);
  if (capture_code != 0) return capture_code;
  viewer_fps = static_cast<int>(fps);
  requested_fps.store(effective_fps);
  OH_AVFormat* format = OH_AVFormat_Create();
  if (!format) return -1;
  OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, static_cast<int64_t>(std::clamp(kbps, 500u, 30000u)) * 1000);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_REQUEST_I_FRAME, 1);
  int code = OH_VideoEncoder_SetParameter(encoder, format);
  OH_AVFormat_Destroy(format);
  { std::lock_guard<std::mutex> guard(frame_mutex); frames.clear(); needs_idr = true; }
  return code;
}
extern "C" void uu_video_request_idr() {
  std::lock_guard<std::mutex> lock(api_mutex);
  if (!encoder) return;
  RequestEncoderIdr();
}
extern "C" int uu_video_poll(uint8_t* data, size_t capacity) {
  if (media_error.load()) return -2;
  // A dropped overflow queue needs a fresh keyframe to become decodable again.
  // This path never runs on the encoder callback thread.
  if (idr_requested_by_overflow.load(std::memory_order_acquire) &&
      NowMs() - last_overflow_idr_ms.load(std::memory_order_relaxed) >= 300) {
    std::lock_guard<std::mutex> lock(api_mutex);
    if (encoder && !media_stopping.load(std::memory_order_acquire)) {
      idr_requested_by_overflow.store(false, std::memory_order_release);
      last_overflow_idr_ms.store(NowMs(), std::memory_order_relaxed);
      RequestEncoderIdr();
    }
  }
  if (capture_state.load() != OH_SCREEN_CAPTURE_STATE_STARTED) return -1;
  std::lock_guard<std::mutex> lock(frame_mutex);
  if (frames.empty()) return 0;
  if (frames.front().size() > capacity) return -3;
  int size = frames.front().size();
  std::memcpy(data, frames.front().data(), size); frames.pop_front(); return size;
}
extern "C" void uu_platform_status(const char* text) { std::lock_guard<std::mutex> lock(ui_mutex); message = text ? text : ""; }
extern "C" int uu_login_ui_start(const char*, const char*, const char*, const char*) { return 0; }
extern "C" void uu_login_ui_set_qr(const uint8_t* rgba, int edge) {
  if (!rgba || edge < 1 || edge > 2048) return;
  std::lock_guard<std::mutex> lock(ui_mutex); qr.assign(rgba, rgba + edge * edge * 4); qr_edge = edge; ++qr_version;
}
extern "C" void uu_login_ui_set_status(const char* text, int) { uu_platform_status(text); }
extern "C" void uu_login_ui_set_done(const char* text) { uu_platform_status(text); }
extern "C" int uu_login_ui_closed() { return 0; }
extern "C" void uu_login_ui_close() {}
extern "C" void uu_login_ui_offer_refresh(int) {}
extern "C" int uu_login_ui_take_refresh() { std::lock_guard<std::mutex> lock(ui_mutex); bool value = refresh; refresh = false; return value; }
extern "C" int x11_terminal_shortcut_state() { return 0; }
namespace {
constexpr size_t kMaxTypedBytes = 30 * 1024;
struct AsciiKey { int key; bool shift; };
AsciiKey AsciiKeyFor(char c) {
  if (c >= 'a' && c <= 'z') return {KEYCODE_A + (c - 'a'), false};
  if (c >= 'A' && c <= 'Z') return {KEYCODE_A + (c - 'A'), true};
  if (c >= '0' && c <= '9') return {KEYCODE_0 + (c - '0'), false};
  switch (c) {
    case ' ': return {KEYCODE_SPACE, false};
    case '-': return {KEYCODE_MINUS, false};
    case '=': return {KEYCODE_EQUALS, false};
    case '[': return {KEYCODE_LEFT_BRACKET, false};
    case ']': return {KEYCODE_RIGHT_BRACKET, false};
    case '\\': return {KEYCODE_BACKSLASH, false};
    case ';': return {KEYCODE_SEMICOLON, false};
    case '\'': return {KEYCODE_APOSTROPHE, false};
    case ',': return {KEYCODE_COMMA, false};
    case '.': return {KEYCODE_PERIOD, false};
    case '/': return {KEYCODE_SLASH, false};
    case '`': return {KEYCODE_GRAVE, false};
    case '!': return {KEYCODE_1, true};
    case '@': return {KEYCODE_2, true};
    case '#': return {KEYCODE_3, true};
    case '$': return {KEYCODE_4, true};
    case '%': return {KEYCODE_5, true};
    case '^': return {KEYCODE_6, true};
    case '&': return {KEYCODE_7, true};
    case '*': return {KEYCODE_8, true};
    case '(': return {KEYCODE_9, true};
    case ')': return {KEYCODE_0, true};
    case '_': return {KEYCODE_MINUS, true};
    case '+': return {KEYCODE_EQUALS, true};
    case '{': return {KEYCODE_LEFT_BRACKET, true};
    case '}': return {KEYCODE_RIGHT_BRACKET, true};
    case '|': return {KEYCODE_BACKSLASH, true};
    case ':': return {KEYCODE_SEMICOLON, true};
    case '"': return {KEYCODE_APOSTROPHE, true};
    case '<': return {KEYCODE_COMMA, true};
    case '>': return {KEYCODE_PERIOD, true};
    case '?': return {KEYCODE_SLASH, true};
    case '~': return {KEYCODE_GRAVE, true};
    default: return {-1, false};
  }
}
bool IsPrintableAsciiInput(const char* text, size_t length) {
  for (size_t i = 0; i < length; ++i) {
    const unsigned char c = static_cast<unsigned char>(text[i]);
    if (c == '\n' || c == '\r' || c == '\t') continue;
    if (c < 0x20 || c > 0x7e) return false;
  }
  return true;
}
}  // namespace
// Mobile text input: ASCII is injected key-by-key (no clipboard side effects); any other
// UTF-8 text goes through the OHOS pasteboard plus Ctrl+V. Returns bytes accepted.
extern "C" int x11_type_utf8(const char* text) {
  if (!text || !*text || !accept_input.load()) return -1;
  const size_t length = std::strlen(text);
  if (length == 0 || length > kMaxTypedBytes) return -1;
  if (IsPrintableAsciiInput(text, length)) {
    std::lock_guard<std::mutex> lock(input_mutex);
    if (!accept_input.load()) return -1;
    for (size_t i = 0; i < length; ++i) {
      const char c = text[i];
      int code = 0;
      if (c == '\r' || c == '\n') {
        if (c == '\r' && i + 1 < length && text[i + 1] == '\n') continue;
        code = SendKey(KEYCODE_ENTER, true);
        if (code == 0) SendKey(KEYCODE_ENTER, false);
      } else if (c == '\t') {
        code = SendKey(KEYCODE_TAB, true);
        if (code == 0) SendKey(KEYCODE_TAB, false);
      } else {
        const AsciiKey stroke = AsciiKeyFor(c);
        if (stroke.key < 0) continue;
        if (stroke.shift) SendKey(KEYCODE_SHIFT_LEFT, true);
        code = SendKey(stroke.key, true);
        if (code == 0) SendKey(stroke.key, false);
        if (stroke.shift) SendKey(KEYCODE_SHIFT_LEFT, false);
      }
      if (code != 0) return -1;
    }
    return static_cast<int>(length);
  }
  // The pasteboard bridge syncs its change counter, so this write never loops back as a
  // remote clipboard update. Open is idempotent and must not run under input_mutex.
  if (uu_ohos_clipboard_open() != 0) return -1;
  if (uu_ohos_clipboard_set(reinterpret_cast<const uint8_t*>(text), length) != 0) return -1;
  std::this_thread::sleep_for(std::chrono::milliseconds(20));
  std::lock_guard<std::mutex> lock(input_mutex);
  if (!accept_input.load()) return -1;
  SendKey(KEYCODE_CTRL_LEFT, true);
  SendKey(KEYCODE_V, true);
  SendKey(KEYCODE_V, false);
  SendKey(KEYCODE_CTRL_LEFT, false);
  return static_cast<int>(length);
}
extern "C" int x11_pointer_state(int*, int*, unsigned*) { return -1; }
extern "C" int x11_key_event(int, int) { return -1; }
extern "C" int x11_key_symbol(unsigned long symbol, int down) {
  if (down && !accept_input.load()) return -1;
  const int key = KeyCode(symbol); if (key < 0) return -1;
  std::lock_guard<std::mutex> lock(input_mutex);
  if (!down && !held_keys.count(key)) return 0;
  // Reserve Ctrl+Alt+Shift+Esc for local recovery. Ordinary remote Esc is unchanged.
  if (down && key == KEYCODE_ESCAPE && privacy_window.load() &&
      (held_keys.count(KEYCODE_CTRL_LEFT) || held_keys.count(KEYCODE_CTRL_RIGHT)) &&
      (held_keys.count(KEYCODE_ALT_LEFT) || held_keys.count(KEYCODE_ALT_RIGHT)) &&
      (held_keys.count(KEYCODE_SHIFT_LEFT) || held_keys.count(KEYCODE_SHIFT_RIGHT))) return 0;
  int code = SendKey(key, down != 0);
  if (code == 0) { if (down) held_keys.insert(key); else held_keys.erase(key); }
  return code;
}
extern "C" int x11_mouse_move(int x, int y) {
  std::lock_guard<std::mutex> lock(input_mutex);
  return MoveMouseLocked(x, y);
}
extern "C" int x11_mouse_relative(int dx, int dy) {
  std::lock_guard<std::mutex> lock(input_mutex);
  return MoveMouseLocked(pointer_x.load() + dx, pointer_y.load() + dy);
}
extern "C" int x11_mouse_button(int button, int down) {
  if (down && !accept_input.load()) return -1;
  std::lock_guard<std::mutex> lock(input_mutex);
  if (button >= kWheelUpButton && button <= kWheelRightButton) {
    if (!down) return 0;
    return SendWheelLocked(button);
  }
  const int mapped = button == 1 ? MOUSE_BUTTON_LEFT : button == 2 ? MOUSE_BUTTON_MIDDLE : button == 3 ? MOUSE_BUTTON_RIGHT : MOUSE_BUTTON_NONE;
  if (mapped == MOUSE_BUTTON_NONE) return -1;
  if (!down && !held_buttons.count(mapped)) return 0;
  int code = SendMouse(down ? MOUSE_ACTION_BUTTON_DOWN : MOUSE_ACTION_BUTTON_UP, mapped);
  if (code == 0) { if (down) held_buttons.insert(mapped); else held_buttons.erase(mapped); }
  return code;
}
extern "C" int x11_release_all() {
  std::lock_guard<std::mutex> lock(input_mutex);
  for (int key : held_keys) SendKey(key, false);
  for (int button : held_buttons) SendMouse(MOUSE_ACTION_BUTTON_UP, button);
  held_keys.clear(); held_buttons.clear(); return 0;
}

extern "C" bool uu_input_authorized() {
  Input_InjectionStatus state = UNAUTHORIZED;
  return OH_Input_QueryAuthorizedStatus(&state) == INPUT_SUCCESS && state == AUTHORIZED;
}

extern "C" void uu_login_clear() {
  std::lock_guard<std::mutex> lock(ui_mutex);
  std::fill(qr.begin(), qr.end(), 0); qr.clear(); qr_edge = 0; ++qr_version;
}
extern "C" void uu_platform_log(int level, const char* text) {
  const LogLevel priority = level == 1 ? LOG_ERROR : level == 2 ? LOG_WARN : LOG_INFO;
  OH_LOG_Print(LOG_APP, priority, 0xFF00, "UUHarmony", "%{public}s", text ? text : "");
}

extern "C" void uu_input_set_display(int display, int width, int height) {
  target_display.store(display); display_width.store(width); display_height.store(height);
  pointer_x.store(width / 2); pointer_y.store(height / 2);
}

namespace steamsir::ohos {
// Matches the existing GTK UI command boundary consumed by assist::LocalUi.
enum class AssistanceCommand : int { kAllow = 1, kDeny = 2, kReset = 3 };
std::string assistance_id;
std::string assistance_code;
bool assistance_allowed = false;
std::deque<AssistanceCommand> assistance_commands;
constexpr size_t kMaxAssistanceCommands = 8;
}  // namespace steamsir::ohos

extern "C" int uu_assist_ui_start(int, int) {
  std::lock_guard<std::mutex> lock(ui_mutex);
  assistance_commands.clear();
  assistance_id.clear();
  std::fill(assistance_code.begin(), assistance_code.end(), 0);
  assistance_code.clear();
  assistance_allowed = false;
  return 0;
}
extern "C" void uu_assist_ui_present() {}
extern "C" void uu_ui_set_user(const char*) {}
extern "C" void uu_assist_ui_set(const char* id, const char* code, int allowed,
                                   int, int, int) {
  std::lock_guard<std::mutex> lock(ui_mutex);
  assistance_id = id ? id : "";
  std::fill(assistance_code.begin(), assistance_code.end(), 0);
  assistance_code = code ? code : "";
  assistance_allowed = allowed != 0;
}
extern "C" int uu_assist_ui_take_command(char* argument, size_t capacity) {
  if (argument && capacity) argument[0] = '\0';
  std::lock_guard<std::mutex> lock(ui_mutex);
  if (assistance_commands.empty()) return 0;
  const int command = static_cast<int>(assistance_commands.front());
  assistance_commands.pop_front();
  return command;
}
extern "C" void uu_assist_ui_close() {
  std::lock_guard<std::mutex> lock(ui_mutex);
  assistance_id.clear();
  std::fill(assistance_code.begin(), assistance_code.end(), 0);
  assistance_code.clear();
  assistance_allowed = false;
  assistance_commands.clear();
}
extern "C" int uu_ui_set_problem(const char*, const char*, int) { return -1; }
extern "C" int uu_assist_set_enabled(bool enabled) {
  std::lock_guard<std::mutex> lock(ui_mutex);
  if (assistance_id.empty() || assistance_commands.size() >= kMaxAssistanceCommands) return -1;
  assistance_commands.push_back(enabled ? AssistanceCommand::kAllow : AssistanceCommand::kDeny);
  return 0;
}
extern "C" int uu_assist_reset_code() {
  std::lock_guard<std::mutex> lock(ui_mutex);
  if (assistance_id.empty() || assistance_commands.size() >= kMaxAssistanceCommands) return -1;
  assistance_commands.push_back(AssistanceCommand::kReset);
  return 0;
}
