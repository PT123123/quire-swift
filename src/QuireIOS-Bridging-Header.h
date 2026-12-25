#ifndef QUIRE_IOS_BRIDGING_HEADER_H
#define QUIRE_IOS_BRIDGING_HEADER_H

// The five C symbols `libquire_bridge.a` exports (see rust/src/lib.rs).
// A handle is an opaque pointer to one boxed, mutex-guarded session; the two
// functions that answer with a string hand back heap memory the caller releases
// with quire_free_string.

typedef struct QuireHandle QuireHandle;

QuireHandle *quire_create(void);
char *quire_open(QuireHandle *handle, const char *data_dir);
char *quire_dispatch(QuireHandle *handle, const char *request);
void quire_close(QuireHandle *handle);
void quire_free_string(char *s);

#endif
