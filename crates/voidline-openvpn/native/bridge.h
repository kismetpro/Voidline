#ifndef VOIDLINE_OPENVPN_BRIDGE_H
#define VOIDLINE_OPENVPN_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct voidline_ovpn_session voidline_ovpn_session;
typedef void (*voidline_ovpn_notify)(void *context);
typedef struct {
    uint32_t kind;
    uint32_t code;
    uint64_t generation;
    uint32_t length;
    uint32_t mtu;
    char ipv4[48];
    char ipv6[48];
    char dns[8][48];
} voidline_ovpn_event;

/* Pointers remain owned by the caller; input buffers are copied before return.
 * run has one caller. push/pop/stop may run concurrently with it. destroy must
 * follow run's return and the termination of all other calls. No exception
 * crosses this ABI. No API opens a socket or creates a system TUN. */
voidline_ovpn_session *voidline_ovpn_create(const uint8_t *config, size_t length,
                                    const char *remote, uint16_t port,
                                    const char *username, const char *password, const char *key_password, uint32_t disable_client_cert,
                                    voidline_ovpn_notify notify, void *context);
int voidline_ovpn_run(voidline_ovpn_session *session);
void voidline_ovpn_stop(voidline_ovpn_session *session);
void voidline_ovpn_destroy(voidline_ovpn_session *session);
int voidline_ovpn_push(voidline_ovpn_session *session, uint32_t kind, uint64_t generation,
                    const uint8_t *data, size_t length);
int voidline_ovpn_pop(voidline_ovpn_session *session, voidline_ovpn_event *event,
                   uint8_t *data, size_t capacity);
int voidline_ovpn_pop_filtered(voidline_ovpn_session *session, voidline_ovpn_event *event,
                            uint8_t *data, size_t capacity, uint32_t mask);
size_t voidline_ovpn_event_size(void);
#ifdef __cplusplus
}
#endif
#endif
