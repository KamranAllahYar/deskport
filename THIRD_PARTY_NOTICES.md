# Third-party software bundled with Deskport

Deskport includes binaries from the official scrcpy v5.0.1 macOS release
(`scrcpy-macos-aarch64-v5.0.1.tar.gz`, SHA-256
`33611e51977a8289e2e124b220f727895181ef2eb9060e0987a4dc2db9cf0d6b`), downloaded from
https://github.com/Genymobile/scrcpy/releases/tag/v5.0.1.

| File in Deskport.app | Project | License |
|---|---|---|
| `Contents/Helpers/scrcpy`, `Contents/Resources/scrcpy/*` | scrcpy, © Genymobile and Romain Vimont | Apache License 2.0. See `licenses/scrcpy-LICENSE.txt` |
| `Contents/Helpers/adb` | Android Debug Bridge, from the Android Open Source Project, as shipped in the scrcpy release | Apache License 2.0 |

The scrcpy binary statically includes libraries such as SDL and FFmpeg under their own licenses
(zlib and LGPL/GPL). The scrcpy release's own notices cover these.

The build script re-signs these binaries with Deskport's signing identity. They are not otherwise modified,
with one exception:

- `Contents/Resources/scrcpy/scrcpy-server` is built from the scrcpy v5.0.1 source
  (https://github.com/Genymobile/scrcpy/archive/refs/tags/v5.0.1.tar.gz, SHA-256
  `a24b996ac23d0f674d3237c00b39a97829d8acbe9e1657a6c216fd51ea488ee5`) with
  the patches in `patches/` applied. `scrcpy-server-inject-into-display.patch` makes the server send input
  events to the mirrored display itself instead of to its own private mirror display.
  `scrcpy-server-icon-exporter.patch` adds a `DeskportIcons` class that writes app icons as PNG files.
  It remains under the Apache License 2.0.
