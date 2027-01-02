#ifndef VOIDLINE_LINUX_TRAY_MENU_H_
#define VOIDLINE_LINUX_TRAY_MENU_H_

// D-Bus menu events carry only the ID, not the layout revision. Keep opposite
// actions distinct so a click from a cached layout cannot reverse a change.
struct VoidlineTrayMenu {
  bool connected;
  bool tunnel;
  bool proxy;

  int WireId(int item) const {
    if (item == 2 && connected) return 8;
    if (item == 3 && tunnel) return 9;
    if (item == 4 && proxy) return 10;
    return item;
  }

  int Resolve(int wire_id) const {
    for (int item = 0; item <= 7; ++item) {
      if (WireId(item) == wire_id) return item;
    }
    return -1;
  }
};

#endif
