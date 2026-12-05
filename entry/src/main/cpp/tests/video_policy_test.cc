#include "../video_policy.h"

namespace {
using s5video::DecodeSize;

constexpr int HeightForWidth(int width, int64_t bound)
{
    return static_cast<int>(std::min<int64_t>(width <= 2160 ? 3840 : 2160, bound));
}
constexpr int WidthForHeight(int height, int64_t bound)
{
    return HeightForWidth(height, bound);
}
constexpr bool Supports4K(DecodeSize size)
{
    return (size.width <= 3840 && size.height <= 2160) ||
           (size.width <= 2160 && size.height <= 3840);
}
constexpr auto landscape = s5video::ChooseDecodeSize({3840,3840}, {}, s5video::kMultiPixelsPerDecoder,
    HeightForWidth, WidthForHeight, Supports4K);
constexpr auto portrait = s5video::ChooseDecodeSize({3840,3840}, {1600,2560}, s5video::kMultiPixelsPerDecoder,
    HeightForWidth, WidthForHeight, Supports4K);
static_assert(landscape.width == 3840 && landscape.height == 2160);
static_assert(portrait.width == 1600 && portrait.height == 2560);
static_assert(!Supports4K({4096,4096}));

constexpr auto wide = s5video::ChooseDecodeSize({5120,1440}, {}, s5video::kMultiPixelsPerDecoder,
    [](int, int64_t bound) { return static_cast<int>(std::min<int64_t>(1440, bound)); },
    [](int, int64_t bound) { return static_cast<int>(std::min<int64_t>(5120, bound)); },
    [](DecodeSize size) { return size.width <= 5120 && size.height <= 1440; });
static_assert(wide.width == 5120 && wide.height == 1440);
static_assert(s5video::FitsDecodeAllocation(landscape, wide));
static_assert(!s5video::FitsDecodeAllocation(landscape, {5120,2880}));

static_assert(!s5video::QueueFull(8, 512 * 1024, 2 * 1024 * 1024));
static_assert(!s5video::QueueFull(0, 0, s5video::kMaxAccessUnitBytes));
static_assert(s5video::QueueFull(1, 1, s5video::kMaxAccessUnitBytes));
static_assert(s5video::QueueFull(s5video::kQueueFrames, 0, 1));
}
