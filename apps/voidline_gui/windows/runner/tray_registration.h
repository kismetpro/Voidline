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

  template <class Notify, class Schedule>
  void Refresh(Notify notify, Schedule schedule) {
    // TaskbarCreated can also arrive when the existing icon is still present.
    available_ = notify(NIM_ADD) || notify(NIM_MODIFY);
    pending_ = !available_ && retries_ < kMaxRetries && schedule(kIntervalMs);
    retries_ = pending_ ? retries_ + 1 : 0;
  }

 private:
  unsigned retries_ = 0;
  bool pending_ = false;
  bool available_ = false;
};

}  // namespace voidline

#endif  // RUNNER_TRAY_REGISTRATION_H_
