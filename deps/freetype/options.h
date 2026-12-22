/*
 * FreeType's own options, less zlib: only compressed WOFF and PCF fonts
 * need it, and the app loads neither.
 */
#include <freetype/config/ftoption.h>

#undef FT_CONFIG_OPTION_USE_ZLIB
