#pragma once

#include <cstddef>

#include "shell_integration.h"

namespace voidline::shell::detail {

// The login instance owns the mutex before its top-level window exists.
// Only a second foreground launch needs to wait for that window.
inline constexpr int kWindowLookupRetries = 40;

template <typename Find, typename Wait>
auto FindPrimaryWindow(bool background, Find find, Wait wait) -> decltype(find()) {
  if (background) return nullptr;
  for (int attempt = 0; attempt < kWindowLookupRetries; ++attempt) {
    if (auto window = find()) return window;
    wait();
  }
  return find();
}

// Run limits the entire command line, including quotes and arguments.
inline constexpr std::size_t kMaxRunCommandLength = 260;
std::optional<std::wstring> LoginCommand(const std::wstring& executable);

// Internal command-line dispatch seam. Tests supply a fake platform and COM
// state without touching current-user shell settings or initializing COM.
CommandResult ExecuteCommandWithComState(const Command& command, Platform& platform,
                                        bool com_available);

}  // namespace voidline::shell::detail
