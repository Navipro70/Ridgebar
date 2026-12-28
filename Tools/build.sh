#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${CONFIGURATION:-release}
identity=${SIGN_IDENTITY:--}
dest="$HOME/Applications/Ridgebar.app"
mkdir -p build
work=$(mktemp -d "$PWD/build/temp.XXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ ${1:-} == --install && -e "$dest" ]]; then
    codesign -d --extract-certificates="$work/cert" "$dest"
    if [[ -f "$work/cert0" ]]; then
        # Resolve renewals under the same policy as in-app updates.
        if [[ -z ${SIGN_IDENTITY:-} ]]; then
            swiftc -swift-version 6 Sources/Ridgebar/Settings/DevelopmentSigner.swift \
                Tools/install-identity.swift -o "$work/install-identity"
            identity=$("$work/install-identity" "$work/cert0")
        fi
        requirement=$(codesign -d -r- "$dest" 2>&1 | sed -n 's/^designated => //p')
        [[ -n "$requirement" ]] || exit 1
    fi
fi
swift build -c "$mode" --product Ridgebar
bin=$(swift build -c "$mode" --show-bin-path)
app="$PWD/build/Ridgebar.app"
ext="$app/Contents/PlugIns/RidgebarWidget.appex"
icons="$work/Ridgebar.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        px=$((size*scale))
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -z "$px" "$px" Resources/Icon.png --out "$icons/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icons" -o "$work/Ridgebar.icns"
swiftc -swift-version 6 -parse-as-library -O -target "$(uname -m)-apple-macos26.0" \
    -application-extension Sources/Ridgebar/App/{WidgetSnapshot,Strings,Horizon,Clock}.swift Widget/RidgebarWidgets.swift \
    -Xlinker -e -Xlinker _NSExtensionMain -o "$work/RidgebarWidget"
if [[ -e "$app" ]]; then mv "$app" "$work/prior.app"; fi
for bundle in "$app" "$ext"; do
    mkdir -p "$bundle/Contents/"{MacOS,Resources}
    cp -R Resources/*.lproj "$bundle/Contents/Resources/"
done
cp Resources/Info.plist "$app/Contents/"
cp Widget/Info.plist "$ext/Contents/"
if [[ -n ${BUILD_NUMBER:-} ]]; then
    for bundle in "$app" "$ext"; do
        plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$bundle/Contents/Info.plist"
    done
fi
cp "$bin/Ridgebar" "$app/Contents/MacOS/"
cp "$work/Ridgebar.icns" "$app/Contents/Resources/"
cp "$work/RidgebarWidget" "$ext/Contents/MacOS/"
codesign --force --sign "$identity" --entitlements Widget/Widget.entitlements "$ext"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
if [[ ${1:-} == --install ]]; then
    if [[ -f "$work/cert0" ]]; then
        codesign --verify -R="$requirement" "$app" || {
            echo "Signing identity changed. Keeping the installed Ridgebar." >&2
            exit 1
        }
    elif [[ $identity == - ]]; then
        echo "Ad hoc builds may lose recording access on update. For a stable install set SIGN_IDENTITY." >&2
    fi
    mkdir -p "$HOME/Applications"
    if [[ -e "$dest" ]]; then
        if pgrep -x Ridgebar >/dev/null; then echo "Quit Ridgebar and try again." >&2; exit 1; fi
        mv "$dest" "$HOME/.Trash/Ridgebar-$(date +%s).app"
    fi
    ditto "$app" "$dest"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
    pluginkit -a "$dest/Contents/PlugIns/RidgebarWidget.appex"
    echo "Installed $dest"
fi
