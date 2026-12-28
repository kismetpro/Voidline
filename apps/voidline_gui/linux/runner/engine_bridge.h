#ifndef VOIDLINE_LINUX_ENGINE_BRIDGE_H_
#define VOIDLINE_LINUX_ENGINE_BRIDGE_H_

#include <flutter_linux/flutter_linux.h>

// Returns true when the bridge owns the asynchronous method response.
bool voidline_engine_method(FlMethodCall* call);
void voidline_register_engine_events(FlBinaryMessenger* messenger);

#endif
