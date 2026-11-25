#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
destination=${1:-"$PWD/dist/Status Trio Slim.app"}
identity=${CODE_SIGN_IDENTITY:?Set CODE_SIGN_IDENTITY to a signing identity from security find-identity -v -p codesigning}
bundle_id=$(plutil -extract CFBundleIdentifier raw -o - Support/Info.plist)
team_id=$(awk -F'"' '/static let clientTeamIdentifier =/ {print $2}' Sources/PowerHelperProtocol/PowerHelperProtocol.swift)
[[ $team_id =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid helper signing team" >&2; exit 1; }
sdk=$(xcrun --sdk macosx --show-sdk-version)
[[ ${sdk%%.*} -ge 26 ]]
[[ ! -e "$destination" ]] || { echo "Output already exists: $destination" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
stage=$(mktemp -d "$(dirname "$destination")/.slim.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Status Trio Slim.app"
contents="$app/Contents"
resources="$contents/Resources"
daemon_dir="$contents/Library/LaunchDaemons"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$daemon_dir" "$resources"

build_args=(--disable-sandbox -c release -j 4 -Xswiftc -Osize)
swift build "${build_args[@]}" --product StatusTrio
swift build "${build_args[@]}" --product StatusTrioPowerHelper
products=$(swift build "${build_args[@]}" --show-bin-path)
for product in StatusTrio StatusTrioPowerHelper; do
    target="$contents/Helpers/$product"
    if [[ $product == StatusTrio ]]; then target="$contents/MacOS/$product"; fi
    xcrun vtool -set-build-version macos 13.0 "$sdk" -replace -output "$target" "$products/$product"
    chmod +x "$target"
    xcrun strip -S -x "$target"
    bash scripts/verify-platform-version.sh "$target" 13.0
done

ditto "$products/StatusTrio_StatusTrioCore.bundle" "$resources/StatusTrio_StatusTrioCore.bundle"
cp LICENSE NOTICE Sources/DDCPrivateAPI/LICENSE-AppleSiliconDDC.txt Support/SlimDefaults.plist "$resources/"
cp Support/Info.plist "$contents/Info.plist"
daemon="$daemon_dir/$bundle_id.PowerHelper.plist"
cp Support/StatusTrioPowerHelper.plist "$daemon"
plutil -lint "$daemon" "$contents/Info.plist" "$resources/SlimDefaults.plist"
xcrun actool Support/AppIcon.icon --compile "$resources" --platform macosx \
    --minimum-deployment-target 13.0 --app-icon AppIcon --output-partial-info-plist "$stage/icon.plist"
bash scripts/generate-app-icon-icns.sh Support/AppIcon.icon/Assets/AppIcon-light.png "$resources/AppIcon.icns"
codesign --force --options runtime --timestamp=none --sign "$identity" "$contents/Helpers/StatusTrioPowerHelper"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
codesign --verify -R="anchor apple generic and identifier \"$bundle_id\" and certificate leaf[subject.OU] = \"$team_id\"" "$app"
mv "$app" "$destination"
