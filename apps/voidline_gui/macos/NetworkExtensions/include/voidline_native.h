#ifndef VOIDLINE_NATIVE_H
#define VOIDLINE_NATIVE_H
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#ifdef __OBJC__
@class NWEndpoint;
typedef NWEndpoint *VoidlineLegacyEndpoint;
#endif
typedef struct { uint8_t *data; size_t len; } VoidlineBuffer;
typedef int32_t (*VoidlinePlatformAction)(void *, const uint8_t *, size_t);
typedef int32_t (*VoidlineCredentialCallback)(void *, const uint8_t *, size_t, uint8_t *, size_t, size_t *);
void *voidline_macos_runtime_create(VoidlinePlatformAction, void *);
void *voidline_macos_runtime_create_with_broker(VoidlinePlatformAction, VoidlineCredentialCallback, void *);
int32_t voidline_macos_runtime_command(void *, const uint8_t *, size_t, VoidlineBuffer *);
int32_t voidline_macos_runtime_snapshot(void *, VoidlineBuffer *);
int32_t voidline_macos_runtime_send_packet(void *, const uint8_t *, size_t);
int32_t voidline_macos_runtime_send_session_packet(void *, const uint8_t *, size_t, const uint8_t *, size_t);
int32_t voidline_macos_runtime_receive_packet(void *, VoidlineBuffer *);
void voidline_macos_buffer_free(VoidlineBuffer);
void voidline_macos_runtime_destroy(void *);
uint32_t voidline_macos_protocol_version(void);
void *voidline_macos_policy_new_json(const uint8_t *, size_t);
int32_t voidline_macos_policy_route_host(void *, const uint8_t *, size_t);
int32_t voidline_macos_policy_route_ip(void *, const uint8_t *, size_t);
int32_t voidline_macos_policy_route_flow(void *, const uint8_t *, size_t, const uint8_t *, size_t);
void voidline_macos_policy_free(void *);
/* The server verifies the audit token on every XPC message, never a PID. */
typedef char *(*VoidlineControlHandler)(void *, const char *, const char *, const uint8_t *, size_t);
void *voidline_native_xpc_listen(const char *, const char *, VoidlineControlHandler, void *);
char *voidline_native_xpc_call(const char *, const char *, const uint8_t *, size_t, uint32_t);
void *voidline_native_xpc_open(const char *, const char *);
char *voidline_native_xpc_request(void *, const uint8_t *, size_t, uint32_t);
void voidline_native_xpc_close(void *);
void voidline_native_xpc_set_callback(VoidlineControlHandler, void *);
char *voidline_native_xpc_callback(const uint8_t *, size_t, uint32_t);
char *voidline_native_self_identity(void);
char *voidline_native_audit_identity(const uint8_t *, size_t, const char *);
void voidline_native_free(void *);
int32_t voidline_native_bind_probe_socket(int32_t, uint32_t, char **);
#endif
