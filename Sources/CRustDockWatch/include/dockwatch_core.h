#ifndef DOCKWATCH_CORE_H
#define DOCKWATCH_CORE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

char *dw_rust_scan_json(bool include_system);
char *dw_rust_local_ai_json(const char *resources_json);
char *dw_rust_stop_batch_json(const char *ids_json, bool force);
bool dw_rust_unload_model(const char *model_name, uint16_t port);
void dw_rust_free_str(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
