# Order Picking launcher icon

Generated with the built-in imagegen tool on 2026-12-10.

The selected opaque blue/teal artwork combines an open carton, barcode, scan
corners and a confirmation check. It replaces the Flutter launcher image in all
five existing Android mipmap densities and every iOS AppIcon catalog slot.
The experimental transparent variants were not selected or installed.

- `app_icon_source.png`: original selected generated artwork.
- `app_icon.png`: 1024 px master.
- `app_icon_preview.png`: 192 px preview.
- Regenerate platform sizes on Windows with `tool/generate_app_icons.ps1` from
  the mobile project. The script only converts the approved raster into platform
  dimensions; it does not build an APK or change application behavior.

AndroidManifest.xml already references `@mipmap/ic_launcher`; iOS uses its
existing AppIcon catalog. No runtime Flutter asset registration is needed.
Changes appear after rebuilding/reinstalling the debug app or a later explicitly
authorized APK. Hot reload alone does not replace an installed launcher icon.
The user subsequently explicitly approved Release APK 1.0.4+5 on 2026-12-10.
All five Android icon images in that finished APK were compared pixel-for-pixel
against these source resources. No Git push or app-store publication was performed.

## Generation prompt

Create ONE finished premium Android and iOS launcher app icon for a pharmacy warehouse order preparation and barcode verification app. Square 1024x1024 full-bleed raster artwork. Very clean, instantly legible at 48 pixels. Background fills the entire square edge-to-edge, a rich cobalt blue (#0967DC) with a restrained teal-blue gradient toward the upper left, no external margins and no rounded-square container or device mockup; the OS will mask the corners. Center a single bold white geometric emblem: a simplified open shipping carton, with four thick white scan-focus corner brackets enclosing it. On the front face of the carton a short group of simple navy barcode bars and a small teal confirmation check integrated at lower right. Icon should express pick, scan, verify in one coherent symbol, not a collage. Strong optical balance, subtly dimensional polished material with very restrained depth and soft internal shading, crisp clean contours, no fine details, no glow haze, no decorative particles. All important white emblem geometry contained inside the central 62% of the canvas so circular and squircle crops retain it. Ample blue breathing room. Absolutely no words, letters, numbers, watermarks, Flutter logo, or pharmacy red cross. Deliver only the single flat square asset ready to use as a launcher icon.
