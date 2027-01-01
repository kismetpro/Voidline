#ifndef VOIDLINE_LINUX_WINDOW_VISIBILITY_H_
#define VOIDLINE_LINUX_WINDOW_VISIBILITY_H_

#include <gdk/gdk.h>
#include <optional>

class VoidlineWindowVisibility {
 public:
  // GTK can keep the toplevel mapped while the window manager minimizes it.
  static bool Visible(bool mapped, GdkWindowState state) {
    return mapped && !(state & (GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_WITHDRAWN));
  }

  bool Changed(bool visible) {
    if (last_ == visible) return false;
    last_ = visible;
    return true;
  }

 private:
  std::optional<bool> last_;
};

#endif
