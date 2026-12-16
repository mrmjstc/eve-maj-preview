# FreeType

The Windows build compiles [FreeType](https://freetype.org) 2.15.0 from source to draw text into overlays; Linux links the system's. The source is fetched by `build.zig.zon` from the `VER-2-15-0` tag of FreeType's GitHub mirror, whose `src/` and `include/` match the signed release tarball.

This folder holds only the build's configuration, which `build.zig` points FreeType at:

- `modules.h`: the modules compiled in (TrueType, CFF, hinting, the greyscale renderer), replacing FreeType's `ftmodule.h`.
- `options.h`: FreeType's own `ftoption.h`, less zlib.

FreeType is used under the FreeType License (`licenses/FreeType-LICENSE.txt`), which ships in release packages and the installer.
