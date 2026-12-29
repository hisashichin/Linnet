#!/bin/zsh
# Xcode makes every app it builds known to macOS, so Spotlight and 打开方式 list each one beside the installed app, and an old
# Release build opened from there would open the formal library. Run after building: the copies stay, macOS forgets them.
#   unregister_builds.sh FOLDER…
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -x "$LS" ] || exit 0
for folder in "$@"; do
  [ -d "$folder" ] || continue
  find "$folder" -type d -name "*.app" -prune -print0 | while IFS= read -r -d '' app; do "$LS" -u "$app" >/dev/null 2>&1 || true; done
done
exit 0
