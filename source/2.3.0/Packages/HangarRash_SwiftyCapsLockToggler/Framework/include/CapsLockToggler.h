#ifndef SENGEN_CAPS_LOCK_TOGGLER_H
#define SENGEN_CAPS_LOCK_TOGGLER_H
#include <stdbool.h>
/* -1 on failure, 0 for off, 1 for on. */
int sengen_capslock_read(void);
/* Set the requested state, never blindly toggle. */
bool sengen_capslock_set(bool desired);
#endif
