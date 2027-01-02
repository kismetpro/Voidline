#ifndef RUNNER_TRAY_REGISTRATION_H_
#define RUNNER_TRAY_REGISTRATION_H_

#include <windows.h>
#include <shellapi.h>

namespace voidline {

// TrackPopupMenu pumps messages. An engine update can change the action
// behind an item while the user is still looking at its original label.
struct TrayToggle {
  bool checked = false;
  bool enabled = false;

  bool CanApply(const TrayToggle& shown) const {
    return shown.enabled && enabled && checked == shown.checked;
  }

  static TrayToggle Output(bool active, bool unlocked, bool supported) {
    // An existing output can still be switched off if support disappears.
    return {active, unlocked && (active || supported)};
  }
};

inline bool TrayOpensWindow(UINT event) {
  // Enter after mouse selection sends NIN_SELECT. Keyboard-only activation
  // sends NIN_KEYSELECT. Legacy shells can still send the mouse events.
  return event == NIN_SELECT || event == NIN_KEYSELECT ||
         event == WM_LBUTTONUP || event == WM_LBUTTONDBLCLK ||
         event == NIN_BALLOONUSERCLICK;
}

// Give Explorer a short startup window before showing a background launch.
// A timer failure must leave the user with a visible way back into the app.
class TrayRegistration {
 public:
  static constexpr UINT kIntervalMs = 500;
  static constexpr unsigned kMaxRetries = 5;

  bool available() const { return available_; }
  bool pending() const { return pending_; }
  bool CanStayHidden() const { return available_ || pending_; }

  // Explorer can broadcast while Shell_NotifyIcon is still on the stack.
  // Coalesce those broadcasts and refresh once the window pumps messages.
  bool QueueTaskbarRefresh() {
    if (!started_ || queued_) return false;
    queued_ = true;
    return true;
  }

  bool TakeTaskbarRefresh() {
    if (!queued_) return false;
    queued_ = false;
    return true;
  }

  template <class Notify, class Schedule>
  void Refresh(Notify notify, Schedule schedule) {
    started_ = true;
    // TaskbarCreated can also arrive when the existing icon is still present.
    available_ = notify(NIM_ADD) || notify(NIM_MODIFY);
    pending_ = !available_ && retries_ < kMaxRetries && schedule(kIntervalMs);
    retries_ = pending_ ? retries_ + 1 : 0;
  }

 private:
  unsigned retries_ = 0;
  bool started_ = false;
  bool queued_ = false;
  bool pending_ = false;
  bool available_ = false;
};

}  // namespace voidline

#endif  // RUNNER_TRAY_REGISTRATION_H_
