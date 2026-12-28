#ifndef VOIDLINE_LINUX_STARTUP_OBSERVATION_H_
#define VOIDLINE_LINUX_STARTUP_OBSERVATION_H_
#include <flutter_linux/flutter_linux.h>
void voidline_startup_begin();
void voidline_startup_mark(int stage, bool failed = false);
FlValue* voidline_startup_snapshot();
#endif
