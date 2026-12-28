#ifndef VOIDLINE_MACOS_RUNTIME_H
#define VOIDLINE_MACOS_RUNTIME_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct VoidlineMacosRuntime VoidlineMacosRuntime;
typedef struct VoidlineMacosPolicy VoidlineMacosPolicy;
typedef struct { uint8_t *data; size_t len; } VoidlineMacosBuffer;
/* May run concurrently on Rust workers. Zero only after OS completion. */
typedef int32_t (*VoidlineMacosPlatformCallback)(void *, const uint8_t *, size_t);
typedef int32_t (*VoidlineMacosCredentialCallback)(void *, const uint8_t *, size_t, uint8_t *, size_t, size_t *);
uint32_t voidline_macos_protocol_version(void);
VoidlineMacosRuntime *voidline_macos_runtime_create(VoidlineMacosPlatformCallback, void *);
VoidlineMacosRuntime *voidline_macos_runtime_create_with_broker(VoidlineMacosPlatformCallback, VoidlineMacosCredentialCallback, void *);
int32_t voidline_macos_runtime_command(VoidlineMacosRuntime *, const uint8_t *, size_t, VoidlineMacosBuffer *);
int32_t voidline_macos_runtime_snapshot(VoidlineMacosRuntime *, VoidlineMacosBuffer *);
/* 0 queued, -2 backpressure, -3 not connected. */
int32_t voidline_macos_runtime_send_packet(VoidlineMacosRuntime *, const uint8_t *, size_t);
/* 1 packet, 0 empty, negative error. */
int32_t voidline_macos_runtime_receive_packet(VoidlineMacosRuntime *, VoidlineMacosBuffer *);
void voidline_macos_buffer_free(VoidlineMacosBuffer);
/* Explicit Stop must complete first for intentional network restoration. */
void voidline_macos_runtime_destroy(VoidlineMacosRuntime *);
VoidlineMacosPolicy *voidline_macos_policy_new_json(const uint8_t *, size_t);
/* 0 PROXY, 1 DIRECT, 2 REJECT, -1 invalid (reject). */
int32_t voidline_macos_policy_route_host(const VoidlineMacosPolicy *, const uint8_t *, size_t);
int32_t voidline_macos_policy_route_ip(const VoidlineMacosPolicy *, const uint8_t *, size_t);
int32_t voidline_macos_policy_route_flow(const VoidlineMacosPolicy *, const uint8_t *, size_t, const uint8_t *, size_t);
void voidline_macos_policy_free(VoidlineMacosPolicy *);
#ifdef __cplusplus
}
#endif
#endif
