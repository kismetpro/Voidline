#ifndef RUNNER_TRAY_REGISTRATION_H_
#define RUNNER_TRAY_REGISTRATION_H_

namespace voidline {

// Explorer can still be starting when the login command or TaskbarCreated
// arrives. Only wait for a tray icon if another attempt is actually scheduled.
class TrayRegistration {
 public:
  static constexpr int kRetries = 5;
  static constexpr unsigned kIntervalMs = 500;

  template <typename Add, typename Schedule>
  void Attempt(bool restart, Add add, Schedule schedule) {
    if (restart) {
      remaining_ = kRetries;
    } else if (!pending_) {
      return;  // A timer message may already be queued after KillTimer.
    }
    available_ = add();
    pending_ = !available_ && remaining_ > 0 && schedule();
    if (pending_) --remaining_;
  }

  bool available() const { return available_; }
  bool needs_window() const { return !available_ && !pending_; }

 private:
  bool available_ = false;
  bool pending_ = false;
  int remaining_ = 0;
};

}  // namespace voidline

#endif
