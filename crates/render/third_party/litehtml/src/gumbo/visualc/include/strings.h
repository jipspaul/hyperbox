// Hyperbox: upstream gumbo's MSVC shim (src/gumbo/visualc/include/strings.h): the POSIX
// case-insensitive compares under their MSVC names, for the Windows build.
#ifndef GUMBO_STRINGS_H_
#define GUMBO_STRINGS_H_

#include <string.h>

#define strcasecmp _stricmp
#define strncasecmp _strnicmp

#endif
