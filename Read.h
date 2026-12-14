#include <stddef.h>
// Returns zero only after a complete stream, or a live plain log with a partial final line.
int usage_read(const char *path, int compressed, void *ctx,
               void (*receive)(void *, const unsigned char *, size_t));
#include "Pairing.h"
