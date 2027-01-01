// What locale offers to other units.
#ifndef SB_INTERNAL_LOCALE_H
#define SB_INTERNAL_LOCALE_H

#include "common.h"

#pragma GCC visibility push(hidden)



void *sb_locale_part(void *locale, int part);

void sb_put_host_locale(void (*put)(const char *name, const char *value));

#pragma GCC visibility pop

#endif
