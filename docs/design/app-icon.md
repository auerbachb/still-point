# Still Point app icon

The mark is a still point inside an open jade ring: a quiet center and a single
breath/time gesture. The dark ground and green mark keep the existing app palette.
The solid silhouette and generous spacing remain legible at home-screen sizes.
The artwork fills the square; iOS supplies the platform's corner mask.

- Asset: `ios/StillPointApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png`
- Format: 1024×1024, opaque RGB PNG.
- Small-size proof: [60px preview](still-point-icon-60.png).
- Original artwork generated for Still Point, then exported with ImageMagick.

Verify a replacement with:

```sh
magick identify -format '%wx%h %[channels]\n' ios/StillPointApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
```

Issue #62 also requires a successful TestFlight upload; asset validation and a
local preview do not establish that the upload completed.
