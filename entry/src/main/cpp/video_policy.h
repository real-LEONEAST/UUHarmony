#pragma once
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <string>

namespace s5video {
constexpr int kInitialWidth = 1280;
constexpr int kInitialHeight = 720;
constexpr int kDrainMs = 1000;
constexpr int kQueueAgeMs = 300;
// Match the Rust RTP reassembler's AU budget, including Annex B parameter sets.
constexpr int32_t kMaxAccessUnitBytes = 8 * 1024 * 1024;
constexpr size_t kQueueFrames = (144 * kQueueAgeMs + 999) / 1000;
constexpr bool QueueFull(size_t frames, size_t bytes, size_t nextBytes)
{
    return frames >= kQueueFrames || bytes + nextBytes > kMaxAccessUnitBytes;
}
// The viewer inventory bounds slot IDs. Renderers are allocated on demand.
constexpr uint32_t kScreenInventoryLimit = 32;
constexpr int kMaxViewerDimension = 8192;
constexpr int64_t kMultiPixelsPerDecoder = 4096LL * 4096;
struct DecodeSize {
    int width = 0, height = 0;
    constexpr int64_t Pixels() const { return static_cast<int64_t>(width) * height; }
};
constexpr bool FitsDecodeAllocation(DecodeSize allocation, DecodeSize picture)
{
    return picture.Pixels() <= allocation.Pixels();
}

template <typename HeightForWidth, typename WidthForHeight, typename Supported>
constexpr DecodeSize ChooseDecodeSize(DecodeSize maximum, DecodeSize desired, int64_t pixelBudget,
                            HeightForWidth heightForWidth, WidthForHeight widthForHeight, Supported supported)
{
    const auto fits = [&](DecodeSize size) {
        return size.width >= 2 && size.height >= 2 && size.width <= maximum.width &&
            size.height <= maximum.height && size.Pixels() <= pixelBudget && supported(size);
    };
    if (fits(desired)) return desired;
    DecodeSize best, forOrientation;
    const auto consider = [&](DecodeSize size) {
        if (!fits(size)) return;
        if (size.Pixels() > best.Pixels()) best = size;
        if ((size.height > size.width) == (desired.height > desired.width) &&
            size.Pixels() > forOrientation.Pixels()) forOrientation = size;
    };
    for (const auto size : {DecodeSize{kInitialWidth, kInitialHeight}, DecodeSize{1920,1080},
                            DecodeSize{2560,1440}, DecodeSize{3840,2160}, DecodeSize{5120,1440},
                            DecodeSize{7680,4320}, DecodeSize{1080,1920}, DecodeSize{1440,2560},
                            DecodeSize{2160,3840}, DecodeSize{1440,5120}}) {
        consider(size);
    }
    for (const int width : {maximum.width, desired.width, 7680, 5120, 4096, 3840, 2560, 2160, 1920, 1440, 1280, 1080, 720}) {
        if (width >= 2 && width <= maximum.width) consider({width, heightForWidth(width, pixelBudget / width)});
    }
    for (const int height : {maximum.height, desired.height, 7680, 5120, 4096, 3840, 2560, 2160, 1920, 1440, 1280, 1080, 720}) {
        if (height >= 2 && height <= maximum.height) consider({widthForHeight(height, pixelBudget / height), height});
    }
    return desired.Pixels() > 0 && forOrientation.Pixels() > 0 ? forOrientation : best;
}

struct FirstFailure {
    std::string stage, kind;
    int error = 0, systemCode = 0;
    bool hasSystemCode = false;
    void Observe(int code, const char *operation, bool system) {
        if (code == 0 || !stage.empty()) return;
        stage = operation; error = code; hasSystemCode = system; systemCode = code;
        kind = system ? "system" : "local";
    }
};

// Decimal uint64 Surface IDs only; no sign, whitespace, suffix or overflow.
inline bool ParseSurfaceId(const char *text, size_t size, uint64_t &result)
{
    if (!text || size == 0 || size > 20) return false;
    uint64_t value = 0;
    for (size_t i = 0; i < size; ++i) {
        if (text[i] < '0' || text[i] > '9') return false;
        const unsigned digit = static_cast<unsigned>(text[i] - '0');
        if (value > (std::numeric_limits<uint64_t>::max() - digit) / 10) return false;
        value = value * 10 + digit;
    }
    if (value == 0) return false;
    result = value;
    return true;
}

struct NalObservation {
    bool vps = false, sps = false, pps = false, idr = false;
    int profileIdc = -1, levelIdc = -1;
};
// Inspect bounded Annex B bytes, never retain or log the media payload.
inline NalObservation ObserveAnnexB(const uint8_t *bytes, size_t size, int codec = 1)
{
    NalObservation result;
    if (!bytes) return result;
    for (size_t i = 0; i + 3 < size; ++i) {
        if (bytes[i] != 0 || bytes[i + 1] != 0) continue;
        size_t header = 0;
        if (bytes[i + 2] == 1) header = i + 3;
        else if (i + 4 < size && bytes[i + 2] == 0 && bytes[i + 3] == 1) header = i + 4;
        if (!header || header >= size) continue;
        const unsigned type = codec == 2 ? (bytes[header] >> 1) & 63 : bytes[header] & 31;
        result.vps |= codec == 2 && type == 32;
        result.sps |= codec == 2 ? type == 33 : type == 7;
        result.pps |= codec == 2 ? type == 34 : type == 8;
        result.idr |= codec == 2 ? (type >= 16 && type <= 21) : type == 5;
        if (codec == 1 && type == 7 && header + 3 < size) {
            result.profileIdc = bytes[header + 1];
            result.levelIdc = bytes[header + 3];
        }
        i = header;
    }
    return result;
}

inline bool UseSoftwareRgba(bool hardware, bool pixelQueryOk, bool hasRgba)
{
    return !hardware && pixelQueryOk && hasRgba;
}
inline bool CanFallback(bool hardware, unsigned attempts, bool softwareEligible,
                        bool createUnavailable, bool configureUnsupported, bool stopping)
{
    return hardware && attempts == 1 && softwareEligible && !stopping &&
        (createUnavailable || configureUnsupported);
}
inline bool DrainExpired(int64_t nowMs, int64_t requestedMs)
{
    return requestedMs > 0 && nowMs - requestedMs >= kDrainMs;
}
} // namespace s5video
