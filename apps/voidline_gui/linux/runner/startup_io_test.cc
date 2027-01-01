#include "../../native/desktop_quit.h"
#include "async_engine_connection.h"
#include "linux_autostart.h"
#include "linux_preferences_store.h"
#include "tray_activation.h"
#include "tray_host.h"
#include "tray_menu.h"
#include "window_visibility.h"
#include <gio/gio.h>
#include <glib/gstdio.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <string>

namespace {
void Check(bool ok, const char* message) {
  if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
template<typename Predicate> void Until(Predicate done) {
  auto deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
  while (!done()) {
    Check(g_get_monotonic_time() < deadline, "fixture deadline");
    while (g_main_context_iteration(nullptr, FALSE)) {}
    g_usleep(1000);
  }
}
void QuitAfterCleanup() {
  using Quit = voidline::DesktopQuit;
  Quit quit;
  const auto now = Quit::Clock::now();
  const auto limit = std::chrono::minutes(7);
  const auto first = quit.Begin(limit, now);
  Check(first && !quit.Begin(limit, now), "quit coalesces repeated clicks");
  Check(quit.CheckTimeout(now) == Quit::Result::Ignore, "allow cleanup to run");
  Check(quit.CheckTimeout(now + limit) == Quit::Result::Reopen, "missing reply restores window");
  Check(!quit.blocked(), "timeout permits retry");
  const auto second = quit.Begin(limit, now + limit);
  Check(quit.Finish(first, true, now + limit) == Quit::Result::Ignore, "ignore old success");
  Check(quit.Finish(second, false, now + limit) == Quit::Result::Reopen, "reject incomplete cleanup");
  const auto third = quit.Begin(limit, now + limit);
  Check(quit.Finish(third, true, now + limit) == Quit::Result::Exit, "confirmed exit");
  Check(quit.blocked() && !quit.Begin(limit, now + limit), "stay closed during preference flush");
}
void WindowVisibility() {
  VoidlineWindowVisibility visibility;
  const auto normal = static_cast<GdkWindowState>(0);
  Check(!visibility.Visible(false, normal), "unmapped login window is hidden");
  Check(!visibility.Visible(true, GDK_WINDOW_STATE_WITHDRAWN), "withdrawn window is hidden");
  Check(visibility.Changed(visibility.Visible(true, normal)), "first map");
  Check(!visibility.Changed(visibility.Visible(true, GDK_WINDOW_STATE_MAXIMIZED)),
        "maximize does not resume twice");
  Check(visibility.Changed(visibility.Visible(true, GDK_WINDOW_STATE_ICONIFIED)),
        "minimize suspends a still-mapped window");
  Check(!visibility.Changed(visibility.Visible(false, normal)), "unmap does not suspend twice");
  Check(visibility.Changed(visibility.Visible(true, GDK_WINDOW_STATE_MAXIMIZED)),
        "restored maximized window resumes");
}
void TrayMenuSelections() {
  const VoidlineTrayMenu idle{false, false, false};
  const VoidlineTrayMenu active{true, true, true};
  for (int item = 0; item <= 7; ++item) {
    Check(idle.Resolve(idle.WireId(item)) == item, "idle layout round trip");
    Check(active.Resolve(active.WireId(item)) == item, "active layout round trip");
    if (item >= 2 && item <= 4) {
      Check(active.Resolve(idle.WireId(item)) < 0, "reject cached enable");
      Check(idle.Resolve(active.WireId(item)) < 0, "reject cached disable");
    } else {
      Check(idle.WireId(item) == active.WireId(item), "stable non-toggle item");
    }
  }
  const VoidlineTrayMenu tunnel{false, true, false};
  Check(tunnel.Resolve(idle.WireId(2)) == 2 && tunnel.Resolve(idle.WireId(4)) == 4,
        "TUN changes preserve other actions");
  Check(tunnel.Resolve(-1) < 0 && tunnel.Resolve(11) < 0, "reject unknown menu items");
}
void TrayActivation() {
  VoidlineTrayActivation pending;
  const auto now = VoidlineTrayActivation::Clock::now();
  pending.Offer(":1.2", "one", now);
  Check(pending.Take(":1.3", now).empty(), "activation sender isolation");
  Check(pending.Take(":1.2", now) == "one", "activation offered to sender");
  Check(pending.Take(":1.2", now).empty(), "activation consumed once");
  pending.Offer(":1.2", "old", now);
  Check(pending.Take(":1.2", now + std::chrono::seconds(5)).empty(), "activation expires");
  constexpr auto menu = VoidlineTrayActivation::Action::Menu;
  const auto later = now + std::chrono::minutes(1);
  pending.Offer(":1.2", "reading", now);
  pending.MenuOpened(":1.2", now);
  pending.MenuClosed(":1.2", later);
  Check(pending.Take(":1.2", later).empty(), "menu activation cannot be used by icon");
  Check(pending.Take(":1.2", later, menu) == "reading", "click follows menu close");
  pending.Offer(":1.2", "dismissed", now);
  pending.MenuOpened(":1.2", now);
  pending.MenuClosed(":1.2", later);
  Check(pending.Take(":1.2", later + std::chrono::seconds(1), menu).empty(),
        "cancelled menu activation discarded");
  pending.Offer(":1.2", "foreign", now);
  pending.MenuOpened(":1.3", now);
  Check(pending.Take(":1.2", later, menu).empty(), "another sender cannot extend activation");
  pending.Offer(":1.2", "stale", now);
  pending.Offer(":1.2", std::string(2049, 'a'), now);
  Check(pending.Take(":1.2", now).empty(), "oversized offer clears pending activation");
  pending.Offer(":1.2", "item", now);
  pending.Clear();
  Check(pending.Take(":1.2", now).empty(), "lost tray host clears activation");
}
void TrayWatcherRetries() {
  int attempts = 0;
  VoidlineTrayRetry retry([&] { ++attempts; }, 0);
  retry.Schedule();
  retry.Reset();
  while (g_main_context_iteration(nullptr, FALSE)) {}
  Check(attempts == 0, "watcher loss cancels queued registration");
  for (int i = 0; i < 8; ++i) {
    retry.Schedule();
    retry.Schedule();
    while (g_main_context_iteration(nullptr, FALSE)) {}
  }
  Check(attempts == 5, "watcher retries are coalesced and bounded");
  retry.Reset();
  retry.Schedule();
  Until([&] { return attempts == 6; });
  retry.Schedule();
  retry.Reset();
  while (g_main_context_iteration(nullptr, FALSE)) {}
  Check(attempts == 6, "successful host query cancels further retries");
}
void TrayPreferencesAtLogin() {
  int reports = 0;
  bool available = false;
  bool enabled = false;
  const auto publish = [&](bool present, bool close) {
    ++reports;
    available = present;
    enabled = close;
  };
  VoidlineTrayHost host([] {}, publish);
  host.SetAvailable(true);
  Check(host.CanStayHidden() && reports == 0, "no placeholder before desktop.ini");
  host.SetCloseToTray(true);
  Check(reports == 1 && available && enabled, "late preference reaches the UI");
  host.SetAvailable(false);
  Check(!available && !enabled && host.close_to_tray(), "host loss suspends preference");
  host.SetAvailable(true);
  Check(available && enabled, "saved preference survives a restart");

  VoidlineTrayHost late([] {}, publish);
  late.SetCloseToTray(false);
  Check(!available && !enabled, "preferences can arrive before the watcher");
  late.SetAvailable(true);
  Check(available && !enabled, "late watcher respects explicit opt-out");
}
void TrayHostRecovery() {
  int reveals = 0;
  VoidlineTrayHost host([&] { ++reveals; }, [](bool, bool) {}, 0);
  host.SetAvailable(false);
  Check(!host.CanStayHidden(), "absent host does not hide a foreground launch");
  host.WaitForHost();
  Check(!host.available() && host.CanStayHidden(), "wait for login host");
  host.SetAvailable(true);
  host.SetAvailable(false);
  Check(!host.available() && host.CanStayHidden(), "keep a hidden window during restart");
  host.SetAvailable(true);
  while (g_main_context_iteration(nullptr, FALSE)) {}
  Check(host.available() && reveals == 0, "recovery cancels both fallback timers");
  host.SetAvailable(false);
  host.SetAvailable(false);
  Until([&] { return reveals == 1; });
  Check(!host.CanStayHidden(), "permanent host loss reveals the window");
  host.SetAvailable(false);
  Check(!host.CanStayHidden(), "repeated absence cannot renew grace period");
  host.SetAvailable(true);
  Check(host.CanStayHidden(), "later host restores close-to-tray");
}
void LoginStartup() {
  g_autofree gchar* directory = g_dir_make_tmp("voidline-login-XXXXXX", nullptr);
  Check(directory != nullptr, "temporary login directory");
  const std::string root(directory);
  const auto installed = root + "/voidline";
  const auto image = root + "/Voidline 100% $\"\\测试.AppImage";
  const auto apprun = root + "/AppRun";
  const auto payload = root + "/usr/lib/voidline/voidline";
  const auto entry = root + "/autostart/fixture.desktop";
  for (const auto& target : {installed, image, apprun}) {
    Check(g_file_set_contents(target.c_str(), "", 0, nullptr) &&
          g_chmod(target.c_str(), 0700) == 0, "executable fixture");
  }
  Check(voidline::LoginLauncher(installed.c_str(), directory, image.c_str()) == installed,
        "installed binary ignores inherited AppImage variables");
  Check(voidline::LoginLauncher(payload.c_str(), directory, image.c_str()) == image,
        "mounted bundle uses persistent image");
  Check(voidline::LoginLauncher(payload.c_str(), directory, nullptr) == apprun,
        "extracted bundle restores AppRun environment");
  Check(voidline::LoginLauncher(payload.c_str(), directory, "relative").empty(),
        "invalid image cannot fall back to transient payload");
  Check(voidline::SetLoginEnabled(entry, image, true), "enable image login");
  Check(voidline::LoginEnabled(entry, image, nullptr), "special characters round trip");
  Check(!voidline::LoginEnabled(entry, installed, nullptr), "stale launch target");
  g_autofree gchar* contents = nullptr;
  Check(g_file_get_contents(entry.c_str(), &contents, nullptr, nullptr) &&
        g_strstr_len(contents, -1, "100%%") && g_strstr_len(contents, -1, "\" --background\n"),
        "escaped image and background argument");
  Check(g_chmod(image.c_str(), 0600) == 0 &&
        !voidline::LoginEnabled(entry, image, nullptr) &&
        !voidline::SetLoginEnabled(entry, image, true), "non-executable image");
  Check(g_unlink(image.c_str()) == 0 &&
        voidline::LoginLauncher(payload.c_str(), directory, image.c_str()).empty(),
        "missing image has no persistent target");

  const auto check_entry = [&](const std::string& extra, bool expected) {
    const auto value = "[Desktop Entry]\nType=Application\nName=Voidline\nExec=\"" +
                       installed + "\"" + extra + "\n";
    Check(g_file_set_contents(entry.c_str(), value.c_str(), -1, nullptr), "write login fixture");
    Check(voidline::LoginEnabled(entry, installed, "ubuntu:GNOME") == expected, extra.c_str());
  };
  check_entry("", true);
  check_entry(" --background\nOnlyShowIn=GNOME;KDE;", true);
  check_entry(" --background\nOnlyShowIn=KDE;", false);
  check_entry(" --background\nNotShowIn=GNOME;", false);
  check_entry(" --background\nHidden=true", false);
  check_entry(" --background\nX-GNOME-Autostart-enabled=false", false);
  check_entry(" --background\nTryExec=" + root + "/missing", false);
  check_entry(" --background extra", false);
  Check(voidline::SetLoginEnabled(entry, apprun, true) &&
        voidline::LoginEnabled(entry, apprun, "KDE"), "repair old entry");
  Check(voidline::SetLoginEnabled(entry, "", false) &&
        voidline::SetLoginEnabled(entry, "", false) &&
        !g_file_test(entry.c_str(), G_FILE_TEST_EXISTS), "idempotent disable");
  g_unlink(installed.c_str());
  g_unlink(apprun.c_str());
  g_rmdir((root + "/autostart").c_str());
  g_rmdir(directory);
}
void Preferences() {
  g_autofree gchar* directory = g_dir_make_tmp("voidline-startup-io-XXXXXX", nullptr);
  Check(directory != nullptr, "private test directory");
  std::string legacy = std::string(directory) + "/voidline";
  Check(g_mkdir(legacy.c_str(), 0700) == 0, "legacy directory");
  const auto path = legacy + "/shared_preferences.json";
  Check(g_file_set_contents(path.c_str(), "{\"flutter.theme\":\"dark\"}", -1, nullptr), "legacy preferences");
  GThread* main = g_thread_self();
  bool loaded = false;
  int ticks = 0;
  const guint timer = g_timeout_add(10, [](gpointer p) -> gboolean {
    ++*static_cast<int*>(p); return G_SOURCE_CONTINUE;
  }, &ticks);
  VoidlineLinuxPreferencesStore store(directory, "application.id", "voidline", [main] {
    Check(g_thread_self() != main, "preference read executes off main thread");
    g_usleep(2 * G_TIME_SPAN_SECOND);
  });
  store.Read([&](bool ok, const std::string& value) {
    Check(ok && value == "{\"flutter.theme\":\"dark\"}", "legacy contents retained");
    Check(g_thread_self() == main, "read completion on main context"); loaded = true;
  });
  Until([&] { return loaded; });
  g_source_remove(timer);
  Check(ticks >= 10, "main context continues during two-second storage read");
  bool saved = false, flushed = false;
  store.Write("{\"flutter.theme\":\"light\"}", [&](bool ok) { Check(ok, "save ack"); saved = true; });
  store.Flush([&](bool ok) { Check(ok, "flush ack"); flushed = true; });
  Until([&] { return flushed; });
  Check(saved, "flush follows write acknowledgement");
  struct stat statbuf{};
  Check(stat(path.c_str(), &statbuf) == 0 && (statbuf.st_mode & 0777) == 0600, "private file mode");
  g_autofree gchar* contents = nullptr;
  Check(g_file_get_contents(path.c_str(), &contents, nullptr, nullptr) &&
      std::string(contents) == "{\"flutter.theme\":\"light\"}", "atomic update of original legacy file");
  Check(!g_file_test((std::string(directory) + "/application.id").c_str(), G_FILE_TEST_EXISTS), "no migration to a new empty directory");
  g_unlink(path.c_str()); g_rmdir(legacy.c_str()); g_rmdir(directory);
}
void Connections() {
  GThread* main = g_thread_self();
  std::atomic<int> issued{-1};
  bool completed = false;
  int ticks = 0;
  const guint timer = g_timeout_add(10, [](gpointer p) -> gboolean {
    ++*static_cast<int*>(p); return G_SOURCE_CONTINUE;
  }, &ticks);
  auto connector = std::make_unique<VoidlineAsyncEngineConnection>([&](const std::string&, pid_t) {
    Check(g_thread_self() != main, "socket connect executes off main thread");
    g_usleep(2 * G_TIME_SPAN_SECOND);
    int fd = open("/dev/null", O_RDONLY | O_CLOEXEC); issued.store(fd); return fd;
  });
  connector->Start("synthetic", getpid(), [&](int fd) { close(fd); completed = true; });
  connector->Cancel();
  Until([&] { return issued.load() >= 0 && fcntl(issued.load(), F_GETFD) < 0; });
  g_source_remove(timer);
  Check(!completed && ticks >= 10, "cancelled connection closes FD without blocking main context");
  issued.store(-1);
  connector->Start("synthetic", getpid(), [&](int fd) { close(fd); completed = true; });
  connector.reset();
  Until([&] { return issued.load() >= 0 && fcntl(issued.load(), F_GETFD) < 0; });
  Check(!completed, "destroyed owner cannot publish a late connection");
  std::atomic<int> old_fd{-1};
  VoidlineAsyncEngineConnection overlap([&](const std::string& path, pid_t) {
    if (path == "old") g_usleep(50000);
    int fd = open("/dev/null", O_RDONLY | O_CLOEXEC);
    if (path == "old") old_fd.store(fd);
    return fd;
  });
  bool old = false, newest = false;
  overlap.Start("old", getpid(), [&](int fd) { close(fd); old = true; });
  overlap.Start("new", getpid(), [&](int fd) { close(fd); newest = true; });
  Until([&] { return newest; });
  Until([&] { return old_fd.load() >= 0 && fcntl(old_fd.load(), F_GETFD) < 0; });
  Check(!old, "latest connection wins");
}
}
int main() {
  QuitAfterCleanup();
  WindowVisibility();
  TrayMenuSelections();
  TrayActivation();
  TrayWatcherRetries();
  TrayPreferencesAtLogin();
  TrayHostRecovery();
  LoginStartup();
  Preferences();
  Connections();
  puts("startup I/O fixtures passed");
}
