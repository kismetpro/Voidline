#pragma once

#include <string>

namespace voidline {

// An empty result means the current launch has no usable login target.
std::string LoginLauncher(const char* executable, const char* appdir, const char* appimage);
bool LoginEnabled(const std::string& path, const std::string& launcher, const char* desktop);
bool SetLoginEnabled(const std::string& path, const std::string& launcher, bool enabled);

}  // namespace voidline
