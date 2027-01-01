#pragma once

#include <glib.h>

#include <string>

namespace voidline::login {

// AppImage extraction paths are transient. Compare and save the original path.
inline std::string Executable() {
  const char* appimage = g_getenv("APPIMAGE");
  if (appimage && appimage[0] == '/') return appimage;
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  return executable ? executable : "";
}

inline std::string QuotedExecutable(const std::string& path) {
  if (path.empty() || path.front() != '/' || path.find_first_of("\r\n") != std::string::npos ||
      !g_utf8_validate(path.c_str(), -1, nullptr)) return {};
  std::string quoted = "\"";
  for (char c : path) {
    if (c == '\\' || c == '"' || c == '$' || c == '`') quoted += '\\';
    if (c == '%') quoted += '%';
    quoted += c;
  }
  return quoted + "\"";
}

inline bool Enabled(GKeyFile* file, const std::string& path) {
  constexpr auto group = G_KEY_FILE_DESKTOP_GROUP;
  g_autofree gchar* type = g_key_file_get_string(file, group, "Type", nullptr);
  g_autofree gchar* exec = g_key_file_get_string(file, group, "Exec", nullptr);
  if (g_strcmp0(type, "Application") != 0 || !exec ||
      g_key_file_get_boolean(file, group, "Hidden", nullptr) ||
      (g_key_file_has_key(file, group, "X-GNOME-Autostart-enabled", nullptr) &&
       !g_key_file_get_boolean(file, group, "X-GNOME-Autostart-enabled", nullptr))) {
    return false;
  }
  const auto quoted = QuotedExecutable(path);
  // Older entries launched in the foreground. Keep them switchable.
  return !quoted.empty() && (exec == quoted || exec == quoted + " --background");
}

}  // namespace voidline::login
