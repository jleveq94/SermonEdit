/* Minimal hand-written configuration for building the LAME MP3 encoder
   (encoder only, no decoder) on macOS / Apple Silicon via Swift Package Manager. */
#ifndef SERMONEDIT_LAME_CONFIG_H
#define SERMONEDIT_LAME_CONFIG_H

#define STDC_HEADERS 1
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_LIMITS_H 1
#define HAVE_ERRNO_H 1
#define HAVE_FCNTL_H 1
#define HAVE_UNISTD_H 1
#define HAVE_MEMORY_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_STAT_H 1

/* Use native float math; no x86 assembly, no SSE intrinsics. */
#define TAKEHIRO_IEEE754_HACK 1
#define USE_FAST_LOG 1

#define PACKAGE "lame"
#define VERSION "3.100"

#endif
