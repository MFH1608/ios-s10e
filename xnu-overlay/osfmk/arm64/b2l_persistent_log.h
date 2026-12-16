/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef B2L_PERSISTENT_LOG_H
#define B2L_PERSISTENT_LOG_H
#include "b2l_log_core.h"
/* Append is safe before VM/scheduler initialization. It does not access disk. */
void b2l_log_append(char c);
void b2l_log_append_bytes(const void*,size_t);
/* Call once after native UFS is ready, outside its mutex. No formatting occurs. */
int b2l_log_start(const struct b2l_log_sink *sink);
/* B1L-0224: drain the ring from a panic context. The dedicated worker no longer
 * runs once panic takes over the machine, so the panicking CPU writes the
 * captured text itself. It runs while the other CPUs are still alive (panic
 * halts them only later), so it uses the storage locks normally and only skips
 * a concurrent worker batch instead of corrupting the shared writer object. */
void b2l_log_panic_flush(void);
#endif
