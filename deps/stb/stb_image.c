// stb_image for the Linux build, which decodes character portraits (JPEG) and alliance logos (PNG) with it.
#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_JPEG
#define STBI_ONLY_PNG
#define STBI_NO_STDIO
#define STBI_NO_FAILURE_STRINGS
// platform/linux/image.zig refuses larger images too; this stops stb_image allocating for them first.
#define STBI_MAX_DIMENSIONS 1024
#include "stb_image.h"
