#ifndef VOIDLINE_LINUX_WINDOW_VISIBILITY_H_
#define VOIDLINE_LINUX_WINDOW_VISIBILITY_H_

#include <gdk/gdk.h>

namespace voidline {
// A mapped GtkWindow can still be minimized by the window manager.
inline constexpr int kHiddenWindowStates =
    GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_WITHDRAWN;

inline bool WindowVisibleToUser(bool mapped, GdkWindowState state) {
  return mapped && (state & kHiddenWindowStates) == 0;
}
}  // namespace voidline

#endif
