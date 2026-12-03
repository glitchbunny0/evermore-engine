// snes_spc 0.9.0 user configuration file. Don't replace when updating library.
// M090 (soe-port embed): HAVE_STDINT_H set — modern hosts have <stdint.h>;
// upstream bsnes builds define it via its own build config.

// snes_spc 0.9.0
#ifndef BLARGG_CONFIG_H
#define BLARGG_CONFIG_H

#define HAVE_STDINT_H 1

// Uncomment to disable debugging checks
#ifndef NDEBUG
  #define NDEBUG 1
#endif

// Uncomment to enable platform-specific (and possibly non-portable) optimizations
//#define BLARGG_NONPORTABLE 1

// Uncomment if automatic byte-order determination doesn't work
//#define BLARGG_BIG_ENDIAN 1

// Uncomment if you get errors in the bool section of blargg_common.h
//#define BLARGG_COMPILER_HAS_BOOL 1

// Use standard config.h if present
#ifdef HAVE_CONFIG_H
	#include "config.h"
#endif

#endif
