#if !defined(__cplusplus) && __STDC_VERSION__ < 202311L
#include <stdbool.h>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wc23-extensions"
#include <assert.h>
#define constexpr static const
#include "rmlines/rmlines.h"
#undef constexpr
#pragma clang diagnostic pop
#else
#include "rmlines/rmlines.h"
#endif
