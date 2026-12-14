#!/usr/bin/env bash
set -euo pipefail
core="$(cd "$(dirname "$0")/.." && pwd)"
project="${1:-$core}"
product="${2:-HopgridFree}"
configuration="${CONFIGURATION:-release}"
repository="${HOPGRID_RELEASE_REPOSITORY-xseven77/Hopgrid}"
if [[ -n "$repository" && ! "$repository" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ]] || [[ "$repository" == */. || "$repository" == */.. ]]; then
    echo "HOPGRID_RELEASE_REPOSITORY must be a GitHub owner/repository pair." >&2
    exit 1
fi
case "$product" in
  HopgridFree) edition=Free; app_name="Hopgrid Free"; bundle_id="com.qiimac.Hopgrid.free" ;;
  HopgridPro) edition=Pro; app_name="Hopgrid"; bundle_id="com.qiimac.Hopgrid" ;;
  *) echo "Unknown application product: $product" >&2; exit 1 ;;
esac
swift build --package-path "$project" -c "$configuration" --product "$product"
bin="$(swift build --package-path "$project" -c "$configuration" --show-bin-path)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/$app_name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$project/dist"
cp "$bin/$product" "$app/Contents/MacOS/$app_name"
install -m 644 "$core/Resources/Info.plist" "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleName -string "$app_name" "$plist"
plutil -insert CFBundleDisplayName -string "$app_name" "$plist"
plutil -replace CFBundleExecutable -string "$app_name" "$plist"
plutil -replace CFBundleIdentifier -string "$bundle_id" "$plist"
/usr/libexec/PlistBuddy -c "Add :HopgridEdition string $edition" "$app/Contents/Info.plist"
if [[ -n "$repository" ]]; then
    plutil -insert HopgridReleaseRepository -string "$repository" "$app/Contents/Info.plist"
fi
if [[ "$edition" == Pro && -n "${HOPGRID_RECEIPT_PUBLIC_KEY:-}" ]]; then
    plutil -insert HopgridReceiptPublicKey -string "$HOPGRID_RECEIPT_PUBLIC_KEY" "$app/Contents/Info.plist"
    plutil -insert HopgridTrialURL -string "${HOPGRID_TRIAL_URL:?Set the HTTPS trial endpoint}" "$app/Contents/Info.plist"
fi
if [[ -n "${HOPGRID_INFO_PLIST_ADDITIONS:-}" ]]; then
    plutil -lint "$HOPGRID_INFO_PLIST_ADDITIONS" >/dev/null
    /usr/libexec/PlistBuddy -c "Merge $HOPGRID_INFO_PLIST_ADDITIONS" "$plist"
fi
install -m 644 "$core/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
shopt -s nullglob
for lproj in "$core"/Resources/*.lproj; do
    cp -R "$lproj" "$app/Contents/Resources/"
done
shopt -u nullglob
if [[ -n "${HOPGRID_EXTRA_RESOURCES_DIR:-}" ]]; then
    cp -Rf "$HOPGRID_EXTRA_RESOURCES_DIR"/. "$app/Contents/Resources/"
fi
for bundle in "$bin"/*.bundle; do
    [[ -d "$bundle" ]] || continue
    cp -R "$bundle" "$app/Contents/Resources/"
done
# SwiftPM command-line builds may resolve bundles beside the executable's bundle.
# App lookup is verified independently of the original build directory.
if [[ "$edition" == Pro && -n "${HOPGRID_PACKAGED_CONFIG:-}" ]]; then
    plutil -lint "$HOPGRID_PACKAGED_CONFIG" >/dev/null
    install -m 644 "$HOPGRID_PACKAGED_CONFIG" "$app/Contents/Resources/AppConfiguration.plist"
fi
if [[ -n "${HOPGRID_ENTITLEMENTS:-}" ]]; then
    plutil -lint "$HOPGRID_ENTITLEMENTS" >/dev/null
    codesign --force --options runtime --entitlements "$HOPGRID_ENTITLEMENTS" --sign "${SIGN_IDENTITY:--}" "$app"
else
    codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
fi
codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
ln -s /Applications "$stage/Applications"
image="$project/dist/Hopgrid-$edition-$version.dmg"
hdiutil create -ov -volname "Hopgrid $edition $version" -srcfolder "$stage" -format UDZO "$image"
echo "$image"
