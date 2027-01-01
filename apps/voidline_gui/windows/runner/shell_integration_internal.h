#pragma once

#include <cstddef>

#include "shell_integration.h"

namespace voidline::shell::detail {

// Run limits the entire command line, including quotes and arguments.
inline constexpr std::size_t kMaxRunCommandLength = 260;
std::optional<std::wstring> LoginCommand(const std::wstring& executable);

// Internal command-line dispatch seam. Tests supply a fake platform and COM
// state without touching current-user shell settings or initializing COM.
CommandResult ExecuteCommandWithComState(const Command& command, Platform& platform,
                                        bool com_available);

}  // namespace voidline::shell::detail
