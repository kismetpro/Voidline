#ifndef VOIDLINE_LINUX_TRAY_HOST_H_
#define VOIDLINE_LINUX_TRAY_HOST_H_

#include <glib.h>

#include <functional>
#include <utility>

// A watcher can own its bus name before its methods are ready. Retries are
// independent of the window fallback so a broken watcher cannot hide the UI.
class VoidlineTrayRetry {
 public:
  explicit VoidlineTrayRetry(std::function<void()> retry, guint delay_ms = 400)
      : retry_(std::move(retry)), delay_ms_(delay_ms) {}
  VoidlineTrayRetry(const VoidlineTrayRetry&) = delete;
  VoidlineTrayRetry& operator=(const VoidlineTrayRetry&) = delete;
  ~VoidlineTrayRetry() { Reset(); }

  void Schedule() {
    if (timer_ || attempts_ >= 5) return;
    ++attempts_;
    timer_ = g_timeout_add(delay_ms_, [](gpointer data) -> gboolean {
      auto* self = static_cast<VoidlineTrayRetry*>(data);
      self->timer_ = 0;
      self->retry_();
      return G_SOURCE_REMOVE;
    }, this);
  }

  void Reset() {
    if (timer_) g_source_remove(std::exchange(timer_, 0));
    attempts_ = 0;
  }

 private:
  std::function<void()> retry_;
  guint delay_ms_;
  guint timer_ = 0;
  unsigned attempts_ = 0;
};

// Only the GTK main context updates the host or runs the fallback.
class VoidlineTrayHost {
 public:
  explicit VoidlineTrayHost(std::function<void()> fallback, guint delay_ms = 2500)
      : fallback_(std::move(fallback)), delay_ms_(delay_ms) {}
  VoidlineTrayHost(const VoidlineTrayHost&) = delete;
  VoidlineTrayHost& operator=(const VoidlineTrayHost&) = delete;
  ~VoidlineTrayHost() { Cancel(); }

  bool available() const { return available_; }
  bool CanStayHidden() const { return available_ || timer_ != 0; }

  void SetAvailable(bool available) {
    if (available_ == available) return;
    available_ = available;
    if (available_) Cancel();
    else WaitForHost();
  }

  void WaitForHost() {
    if (CanStayHidden()) return;
    timer_ = g_timeout_add(delay_ms_, [](gpointer data) -> gboolean {
      auto* self = static_cast<VoidlineTrayHost*>(data);
      self->timer_ = 0;
      self->fallback_();
      return G_SOURCE_REMOVE;
    }, this);
  }

 private:
  void Cancel() {
    if (timer_ != 0) g_source_remove(std::exchange(timer_, 0));
  }

  std::function<void()> fallback_;
  guint delay_ms_;
  guint timer_ = 0;
  bool available_ = false;
};

#endif
