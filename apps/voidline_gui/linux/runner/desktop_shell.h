#ifndef VOIDLINE_LINUX_DESKTOP_SHELL_H_
#define VOIDLINE_LINUX_DESKTOP_SHELL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// First-launch size; a window still at this size has not been resized.
inline constexpr int kVoidlineDefaultWindowWidth = 1280;
inline constexpr int kVoidlineDefaultWindowHeight = 800;

void voidline_register_desktop_shell(GtkApplication* application, GtkWindow* window,
                                   FlBinaryMessenger* messenger);
void voidline_desktop_background_start();
void voidline_desktop_open_uri(const char* uri);

#endif
