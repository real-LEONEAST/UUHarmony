// OHOS system pasteboard bridge for host mode. Text only; content is never logged.
#include <database/pasteboard/oh_pasteboard.h>
#include <database/udmf/udmf.h>
#include <database/udmf/udmf_meta.h>
#include <database/udmf/uds.h>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace {
std::mutex guard;
OH_Pasteboard* board = nullptr;
uint32_t last_change_count = 0;
constexpr size_t max_text = 30 * 1024;

bool valid_text(const uint8_t* text, size_t length) {
  return text != nullptr && length > 0 && length <= max_text && std::memchr(text, 0, length) == nullptr;
}
}

extern "C" int uu_ohos_clipboard_open() {
  std::lock_guard<std::mutex> lock(guard);
  if (board) return 0;
  OH_Pasteboard* created = OH_Pasteboard_Create();
  if (!created) return -1;
  board = created;
  last_change_count = OH_Pasteboard_GetChangeCount(board);
  return 0;
}

extern "C" int uu_ohos_clipboard_set(const uint8_t* text, size_t length) {
  if (!valid_text(text, length)) return -1;
  std::lock_guard<std::mutex> lock(guard);
  if (!board) return -1;
  std::vector<char> buffer(text, text + length);
  buffer.push_back('\0');
  OH_UdmfData* data = OH_UdmfData_Create();
  OH_UdmfRecord* record = OH_UdmfRecord_Create();
  OH_UdsPlainText* plain = OH_UdsPlainText_Create();
  int result = -1;
  if (data && record && plain &&
      OH_UdsPlainText_SetContent(plain, buffer.data()) == 0 &&
      OH_UdmfRecord_AddPlainText(record, plain) == 0 &&
      OH_UdmfData_AddRecord(data, record) == 0 &&
      OH_Pasteboard_SetData(board, data) == 0) {
    result = 0;
  }
  if (plain) OH_UdsPlainText_Destroy(plain);
  if (record) OH_UdmfRecord_Destroy(record);
  if (data) OH_UdmfData_Destroy(data);
  if (result == 0) last_change_count = OH_Pasteboard_GetChangeCount(board);
  return result;
}

extern "C" int uu_ohos_clipboard_poll(uint8_t* out, size_t capacity) {
  if (!out || capacity == 0) return -1;
  std::lock_guard<std::mutex> lock(guard);
  if (!board) return -1;
  const uint32_t count = OH_Pasteboard_GetChangeCount(board);
  if (count == last_change_count) return -1;
  last_change_count = count;
  if (!OH_Pasteboard_HasType(board, "text/plain") && !OH_Pasteboard_HasType(board, UDMF_META_PLAIN_TEXT)) return -1;
  int status = 0;
  OH_UdmfData* data = OH_Pasteboard_GetData(board, &status);
  if (!data) return -1;
  int result = -1;
  unsigned int records = 0;
  OH_UdmfRecord** list = OH_UdmfData_GetRecords(data, &records);
  for (unsigned int index = 0; list && index < records; ++index) {
    OH_UdsPlainText* plain = OH_UdsPlainText_Create();
    if (!plain) continue;
    if (OH_UdmfRecord_GetPlainText(list[index], plain) == 0) {
      const char* content = OH_UdsPlainText_GetContent(plain);
      if (content) {
        const size_t length = std::strlen(content);
        if (valid_text(reinterpret_cast<const uint8_t*>(content), length) && length <= capacity) {
          std::memcpy(out, content, length);
          result = static_cast<int>(length);
          OH_UdsPlainText_Destroy(plain);
          break;
        }
      }
    }
    OH_UdsPlainText_Destroy(plain);
  }
  OH_UdmfData_Destroy(data);
  return result;
}

extern "C" void uu_ohos_clipboard_close() {
  std::lock_guard<std::mutex> lock(guard);
  if (board) {
    OH_Pasteboard_Destroy(board);
    board = nullptr;
  }
  last_change_count = 0;
}
