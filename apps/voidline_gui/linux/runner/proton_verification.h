#ifndef VOIDLINE_LINUX_PROTON_VERIFICATION_H_
#define VOIDLINE_LINUX_PROTON_VERIFICATION_H_
#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
bool voidline_proton_verification_method(GtkWindow* parent, FlMethodCall* call);
void voidline_proton_verification_cancel();
#endif
