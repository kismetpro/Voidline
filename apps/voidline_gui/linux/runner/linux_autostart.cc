#include "linux_autostart.h"

#include <glib.h>
#include <glib/gstdio.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

namespace voidline {
namespace {
constexpr auto kEntry = G_KEY_FILE_DESKTOP_GROUP;

bool Launchable(const char* path) {
  return path && g_path_is_absolute(path) && g_utf8_validate(path, -1, nullptr) &&
         !std::strpbrk(path, "\r\n") && g_file_test(path, G_FILE_TEST_IS_REGULAR) &&
         g_access(path, X_OK) == 0;
}

std::string ExecPath(const std::string& launcher) {
  std::string path;
  for (const char c : launcher) {
    if (c == '%') path += '%';
    path += c;
  }
  return path;
}

std::string ExecCommand(const std::string& launcher) {
  std::string command = "\"";
  for (const char c : ExecPath(launcher)) {
    if (c == '\\' || c == '"' || c == '$' || c == '`') command += '\\';
    command += c;
  }
  return command + "\" --background";
}

bool DesktopMatches(GKeyFile* file, const char* desktop) {
  const bool only = g_key_file_has_key(file, kEntry, "OnlyShowIn", nullptr);
  const bool exclude = g_key_file_has_key(file, kEntry, "NotShowIn", nullptr);
  if (!only && !exclude) return true;
  if (only && exclude) return false;
  g_auto(GStrv) names = g_key_file_get_string_list(
      file, kEntry, only ? "OnlyShowIn" : "NotShowIn", nullptr, nullptr);
  if (!names) return false;
  g_auto(GStrv) current = g_strsplit(desktop ? desktop : "", ":", -1);
  for (size_t i = 0; current[i]; ++i) {
    if (*current[i] && g_strv_contains(names, current[i])) return only;
  }
  return exclude;
}
}  // namespace

std::string LoginLauncher(const char* executable, const char* appdir, const char* appimage) {
  if (!executable) return {};
  // Other applications can pass their own AppImage variables to a child.
  // Only use them for a process running from this bundle's payload.
  if (appdir && g_path_is_absolute(appdir)) {
    g_autofree gchar* payload = g_build_filename(appdir, "usr/lib/voidline/voidline", nullptr);
    if (g_str_equal(executable, payload)) {
      // The mounted payload is transient. An extracted bundle also needs
      // AppRun to set up the libraries, GTK data and schemas at next login.
      if (appimage && *appimage) return Launchable(appimage) ? appimage : "";
      g_autofree gchar* apprun = g_build_filename(appdir, "AppRun", nullptr);
      return Launchable(apprun) ? apprun : "";
    }
  }
  return Launchable(executable) ? executable : "";
}

bool LoginEnabled(const std::string& path, const std::string& launcher, const char* desktop) {
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!Launchable(launcher.c_str()) ||
      !g_key_file_load_from_file(file, path.c_str(), G_KEY_FILE_NONE, nullptr)) return false;
  g_autofree gchar* type = g_key_file_get_string(file, kEntry, "Type", nullptr);
  g_autofree gchar* exec = g_key_file_get_string(file, kEntry, "Exec", nullptr);
  if (g_strcmp0(type, "Application") != 0 || !exec ||
      g_key_file_get_boolean(file, kEntry, "Hidden", nullptr) ||
      (g_key_file_has_key(file, kEntry, "X-GNOME-Autostart-enabled", nullptr) &&
       !g_key_file_get_boolean(file, kEntry, "X-GNOME-Autostart-enabled", nullptr)) ||
      !DesktopMatches(file, desktop)) return false;
  g_autofree gchar* probe = g_key_file_get_string(file, kEntry, "TryExec", nullptr);
  if (probe && *probe) {
    g_autofree gchar* program = g_find_program_in_path(probe);
    if (!program) return false;
  }

  // Accept an older foreground entry so the user can still disable it.
  // Parse arguments without executing the command or expanding field codes.
  g_auto(GStrv) args = nullptr;
  gint count = 0;
  if (!g_shell_parse_argv(exec, &count, &args, nullptr) ||
      !(count == 1 || (count == 2 && g_str_equal(args[1], "--background")))) return false;
  return ExecPath(launcher) == args[0];
}

bool SetLoginEnabled(const std::string& path, const std::string& launcher, bool enabled) {
  if (!enabled) return g_unlink(path.c_str()) == 0 || errno == ENOENT;
  if (!Launchable(launcher.c_str())) return false;
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_string(file, kEntry, "Type", "Application");
  g_key_file_set_string(file, kEntry, "Name", "Voidline");
  g_key_file_set_string(file, kEntry, "Exec", ExecCommand(launcher).c_str());
  g_key_file_set_boolean(file, kEntry, "Terminal", FALSE);
  g_autofree gchar* parent = g_path_get_dirname(path.c_str());
  gsize length = 0;
  g_autofree gchar* content = g_key_file_to_data(file, &length, nullptr);
  return content && g_mkdir_with_parents(parent, 0700) == 0 &&
         g_file_set_contents_full(path.c_str(), content, length,
                                  G_FILE_SET_CONTENTS_CONSISTENT, 0600, nullptr);
}

}  // namespace voidline
