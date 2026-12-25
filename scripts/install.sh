#!/bin/sh
# Builds the signed Release app and installs it as /Applications/Dipstick.app.
# Run it again every week: the free account's signing approval expires after 7 days.
set -eu
cd "$(dirname "$0")/.."

DEST=/Applications/Dipstick.app

if pgrep -x Dipstick >/dev/null; then
    echo "Quit Dipstick first (the Quit Dipstick button in Settings)." >&2
    exit 1
fi
if [ -e "$DEST" ] && [ "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist")" != io.github.reu98.dipstick ]; then
    echo "$DEST is another app; not replacing it." >&2
    exit 1
fi

# A free account's profile lasts 7 days from when it was issued and Xcode reuses the saved one,
# so drop Dipstick's to have a new one issued.
for profile in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"/*.provisionprofile; do
    case "$(security cms -D -i "$profile" 2>/dev/null | plutil -extract Name raw - 2>/dev/null)" in
        "Mac Team Provisioning Profile: io.github.reu98.dipstick" | \
        "Mac Team Provisioning Profile: io.github.reu98.dipstick.widget") rm "$profile" ;;
    esac
done

build() {
    xcodebuild -project Dipstick/Dipstick.xcodeproj -scheme Dipstick -configuration Release "$@"
}
build -allowProvisioningUpdates -quiet clean build
APP="$(build -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{print $2; exit}')/Dipstick.app"
codesign --verify --deep --strict "$APP"

rm -rf "$DEST"
ditto "$APP" "$DEST"
codesign --verify --deep --strict "$DEST"
echo "Installed. Signing approval expires: $(security cms -D -i "$DEST/Contents/embedded.provisionprofile" 2>/dev/null | plutil -extract ExpirationDate raw -)"
open "$DEST"
