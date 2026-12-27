#ifndef DOCKWATCH_CORE_H
#define DOCKWATCH_CORE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Scans live processes, open ports, Docker containers, and updates the local SQLite ledger.
/// Returns a newly allocated UTF-8 JSON string (`TrackedResource[]`). Free with `dw_rust_free_str`.
char *dw_rust_scan_json(bool include_system);

/// Collects live loaded models, incremental server.log metrics, and read-only Ollama local chats.
/// `resources_json` should be the JSON array returned by `dw_rust_scan_json` (or NULL).
/// Returns a newly allocated UTF-8 JSON string (`LocalAISnapshot`). Free with `dw_rust_free_str`.
char *dw_rust_local_ai_json(const char *resources_json);

/// Stops a JSON array of resource IDs (`["pid:123:456", ...]`).
/// Returns a newly allocated UTF-8 JSON string (`TerminationResult[]`). Free with `dw_rust_free_str`.
char *dw_rust_stop_batch_json(const char *ids_json, bool force);

/// Unloads a loaded Ollama model via `keep_alive: 0` on localhost:`port`.
bool dw_rust_unload_model(const char *model_name, uint16_t port);

/// Frees any string returned by `dw_rust_*` functions.
void dw_rust_free_str(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
