#ifndef VOIDLINE_NATIVE_DESKTOP_QUIT_H_
#define VOIDLINE_NATIVE_DESKTOP_QUIT_H_

#include <chrono>
#include <cstdint>

namespace voidline {

// The UI thread owns the timer and the Flutter replies. A timeout only
// reopens the window. It never authorizes exit or replays Disconnect.
class DesktopQuit {
 public:
  using Clock = std::chrono::steady_clock;
  using Attempt = std::uint64_t;
  enum class Result { Ignore, Reopen, Exit };

  bool blocked() const { return active_ != 0 || confirmed_; }

  Attempt Begin(std::chrono::seconds budget, Clock::time_point now = Clock::now()) {
    if (blocked()) return 0;
    deadline_ = now + budget;
    active_ = ++sequence_;
    return active_;
  }

  Result Finish(Attempt attempt, bool cleanup_complete,
                Clock::time_point now = Clock::now()) {
    if (!attempt || attempt != active_) return Result::Ignore;
    active_ = 0;
    confirmed_ = cleanup_complete && now < deadline_;
    return confirmed_ ? Result::Exit : Result::Reopen;
  }

  Result CheckTimeout(Clock::time_point now = Clock::now()) {
    // A queued Windows timer message may belong to an earlier attempt.
    if (!active_ || now < deadline_) return Result::Ignore;
    return Finish(active_, false, now);
  }

 private:
  Clock::time_point deadline_{};
  Attempt sequence_ = 0;
  Attempt active_ = 0;
  bool confirmed_ = false;
};

}  // namespace voidline

#endif
