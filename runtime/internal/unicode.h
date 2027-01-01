// What the core uses of strings/unicode.c.
#ifndef SB_INTERNAL_UNICODE_H
#define SB_INTERNAL_UNICODE_H

#include "common.h"

extern spacebound_class_t spacebound_Character_class;

#pragma GCC visibility push(hidden)

// The Unicode of the JDK of the program.
void sb_select_unicode(int feature);

int sb_case_language_mapping(
    int lithuanian, int upper, const uint16_t *u, int n, int index, int cp, int *out);

#pragma GCC visibility pop

#endif
