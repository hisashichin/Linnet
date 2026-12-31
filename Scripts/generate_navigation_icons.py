#!/usr/bin/env python3
"""Turn the vendored Lucide SVGs into template image assets.

Every icon is written as its own upstream SVG with the stroke in black (template rendering colours it), which Xcode keeps
as a vector. No conversion and no extra tools: the asset is the Lucide original. Every icon in the app comes from here,
never SF Symbols.
"""
from pathlib import Path
import json
import shutil

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ThirdParty/Lucide"
RESOURCES = ROOT / "Sources/LinnetApp/Resources"
ASSETS = RESOURCES / "NavigationIcons.xcassets"
ICONS = {
    "house": "NavHouse", "bird": "NavBird", "calendar-days": "NavCalendarDays",
    "images": "NavImages", "map": "NavMap", "chart-column": "NavChartColumn",
    "inbox": "NavInbox", "layers-plus": "NavLayersPlus", "file-input": "NavFileInput", "settings": "NavSettings",
    "hard-drive": "IconHardDrive", "download": "IconDownload", "user-round": "IconUser",
    "panel-right": "IconInspector", "funnel": "IconFunnel", "layout-grid": "IconGrid",
    "list": "IconList", "search": "IconSearch", "x": "IconClose", "ellipsis": "IconMore",
    "zoom-in": "IconZoomIn", "zoom-out": "IconZoomOut", "maximize": "IconMaximize",
    "minimize": "IconMinimize", "info": "IconInfo", "heart": "IconHeart", "star": "IconStar",
    "chevron-left": "IconBack", "chevron-right": "IconForward", "plus": "IconPlus",
    "binoculars": "IconBinoculars", "camera": "IconCamera", "image": "IconImage",
    "link": "IconLink", "scan": "IconFit", "crop": "IconCrop", "globe": "IconGlobe",
    "focus": "IconFocus", "map-pin": "IconPin", "pencil": "IconPencil", "calendar": "IconCalendar",
    "hash": "IconHash", "circle-check": "IconCheck", "circle-question-mark": "IconHelp",
    "triangle-alert": "IconWarning",
    "table": "IconTable", "users-round": "IconUsers", "shield-check": "IconShieldCheck",
    "shield-alert": "IconShieldAlert", "file-text": "IconDocument", "refresh-cw": "IconRefresh",
    "bug": "GroupInsects", "rabbit": "GroupMammals", "turtle": "GroupReptiles",
    "droplets": "GroupAmphibians", "fish": "GroupFish", "network": "GroupArachnids",
    "sprout": "GroupPlants", "microscope": "GroupFungi", "shrimp": "GroupCrustaceans",
    "shell": "GroupMolluscs", "circle-dashed": "GroupUnknown",
    "check": "IconCheckmark", "chevron-down": "IconChevronDown", "minus": "IconMinus",
    "arrow-right": "IconArrowRight", "arrow-up-right": "IconArrowUpRight", "rotate-cw": "IconRotateCw",
    "rotate-ccw": "IconRotateCcw", "undo-2": "IconUndo", "folder": "IconFolder", "folder-plus": "IconFolderPlus",
    "folder-search": "IconFolderSearch", "key-round": "IconKey", "image-plus": "IconImagePlus", "layers": "IconLayers",
    "wand-sparkles": "IconWand", "library": "IconLibrary", "footprints": "IconFootprints", "circle-x": "IconCircleX",
    "square": "IconSquare", "grid-2x2": "IconGrid2", "grid-3x3": "IconGrid3", "mouse-pointer-2": "IconPointer",
    "arrow-up": "IconArrowUp", "arrow-down": "IconArrowDown", "chevron-up": "IconChevronUp",
    "arrow-up-down": "IconSort", "image-off": "IconImageOff", "image-minus": "IconImageMinus",
    "file-exclamation-point": "IconFileWarning", "file-diff": "IconFileDiff",
}
# The same upstream geometry filled as well as stroked, for an "on" state (a given star) or another sense (stop).
FILLED = {"star": "IconStarFill", "square": "IconStop"}


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n")


def main():
    ASSETS.mkdir(parents=True, exist_ok=True)
    write_json(ASSETS / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    for name, asset, filled in [(n, a, False) for n, a in ICONS.items()] + [(n, a, True) for n, a in FILLED.items()]:
        # Template assets use the unchanged upstream geometry with a monochrome stroke.
        svg = (SOURCE / "icons" / (name + ".svg")).read_bytes().replace(b"currentColor", b"#000000")
        if filled:
            svg = svg.replace(b'fill="none"', b'fill="#000000"')
        target = ASSETS / (asset + ".imageset")
        if target.exists():
            shutil.rmtree(target)
        target.mkdir()
        (target / (asset + ".svg")).write_bytes(svg)
        write_json(target / "Contents.json", {
            "images": [{"filename": asset + ".svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
        })
    shutil.copyfile(SOURCE / "LICENSE", RESOURCES / "Lucide-LICENSE.txt")
    print(f"Generated {len(ICONS) + len(FILLED)} SVG template assets; AppIcon.icon was not modified.")


if __name__ == "__main__":
    main()
