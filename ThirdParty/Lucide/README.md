# Lucide interface icons

Ninety-two unmodified SVG files are vendored from the official [Lucide repository](https://github.com/lucide-icons/lucide) at commit `7faf87628a1ad6175975bc595344337ce14a7db4`. Exact source hashes are in `SOURCE.json`. The full upstream ISC / applicable Feather MIT notices are retained in `LICENSE` and copied into the app as `Lucide-LICENSE.txt`.

`Scripts/generate_navigation_icons.py` converts these sources to 24 × 24 pt vector template PDFs in `NavigationIcons.xcassets`. It preserves path geometry, round caps / joins and stroke proportions; only `currentColor` is resolved to black for semantic template tinting. PDF output contains no raster images. The catalog explicitly preserves vector representation and contains no AppIcon entry.

Generation uses `svglib==2.3.2` and `reportlab==5.1.0` as development tools. The checked-in PDFs require no Python tools, SVG parser or third-party SDK at app build or runtime. Regenerate using a Python environment containing those packages:

```sh
python3 Scripts/generate_navigation_icons.py
python3 Scripts/generate_project.py
```

The existing Icon Composer `AppIcon.icon` is separate and unchanged.
