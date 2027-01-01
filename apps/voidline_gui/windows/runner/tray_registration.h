#ifndef RUNNER_TRAY_REGISTRATION_H_
#define RUNNER_TRAY_REGISTRATION_H_

#include <windows.h>
#include <shellapi.h>

namespace voidline {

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
