#include "../pc_host/share_size.h"

constexpr bool HasSize(int width, int height, int width_alignment, int height_alignment, int w, int h,
                       const uu::pc::ShareProfile& profile = uu::pc::kShareProfiles[1]) {
  const auto result = uu::pc::ScaledShareSize(width, height, width_alignment, height_alignment, profile);
  return result.width == w && result.height == h;
}

static_assert(HasSize(3120, 2080, 2, 2, 1620, 1080));
static_assert(HasSize(3120, 2080, 16, 16, 1584, 1056));
static_assert(HasSize(3120, 2080, 64, 64, 1536, 1024));
static_assert(HasSize(2080, 3120, 2, 2, 1080, 1620));
static_assert(HasSize(3840, 2160, 2, 2, 1920, 1080));
static_assert(HasSize(1280, 720, 2, 2, 1280, 720));
static_assert(HasSize(2560, 1080, 2, 2, 1920, 810));
static_assert(HasSize(3119, 2079, 2, 2, 1620, 1080));

constexpr const auto& balanced = uu::pc::kShareProfiles[2];
constexpr const auto& high = uu::pc::kShareProfiles[3];
static_assert(balanced.fps_limit == 45 && high.fps_limit == 60);
static_assert(HasSize(3120, 2080, 2, 2, 1944, 1296, balanced));
static_assert(HasSize(2080, 3120, 2, 2, 1296, 1944, balanced));
static_assert(HasSize(3120, 2080, 2, 2, 3120, 2080, high));
static_assert(HasSize(3840, 2160, 2, 2, 3120, 1755, high));
static_assert(HasSize(1920, 1080, 2, 2, 1920, 1080, high));

int main() {}
