#ifndef RUNNER_INSTANCE_STARTUP_H_
#define RUNNER_INSTANCE_STARTUP_H_

#include <windows.h>

namespace voidline {

// The first process owns the mutex through window creation, then keeps its
// handle open for the lifetime of the window. A second launch must release
// ownership before talking to the UI, including after an abandoned wait.
inline bool WaitForRunnerStartup(HANDLE mutex, DWORD timeout_ms) {
  const DWORD result = ::WaitForSingleObject(mutex, timeout_ms);
  if (result != WAIT_OBJECT_0 && result != WAIT_ABANDONED) return false;
  return ::ReleaseMutex(mutex) != FALSE && result == WAIT_OBJECT_0;
}

}  // namespace voidline

#endif  // RUNNER_INSTANCE_STARTUP_H_
