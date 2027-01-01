#pragma once

#include "shell_integration.h"

namespace voidline::shell::detail {

std::optional<std::wstring> StartupCommand(const std::wstring& executable);
EntryState ClassifyStartup(const std::wstring& command,
                           const std::wstring& executable);

// Internal command-line dispatch seam. Tests supply a fake platform and COM
// state without touching current-user shell settings or initializing COM.
CommandResult ExecuteCommandWithComState(const Command& command, Platform& platform,
                                        bool com_available);

}  // namespace voidline::shell::detail
