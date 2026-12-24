#!/bin/bash
# Makes dist/VitalNotch.zip, ready to download: for Apple silicon and Intel, signed and checked by Apple.
#
#   scripts/release.sh            build, sign, send to Apple and pack
#   scripts/release.sh --draft    the same, and then a draft release on GitHub. Nobody sees it until you publish it.
#
# It needs a "Developer ID Application" certificate in the keychain, and the access to Apple's check, saved once with
#   xcrun notarytool store-credentials vitalnotch
set -euo pipefail
cd "$(dirname "$0")/.."

profile=${NOTARY_PROFILE:-vitalnotch}
app=dist/VitalNotch.app
zip=dist/VitalNotch.zip

die() { echo "error: $*" >&2; exit 1; }
case "${1:-}" in "" | --draft) ;; *) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
[ -z "$(git status --porcelain)" ] || die "commit your changes first, so the release matches the code"
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -n 1)}
[ -n "$identity" ] || die "there is no Developer ID Application certificate in the keychain"

version=$(sed -n 's/^version=//p' scripts/build-app.sh)
if [ "${1:-}" = --draft ]; then
    # Asked first, because the rest takes minutes. A published version stays as people downloaded it.
    draft=$(gh release view "v$version" --json isDraft --jq .isDraft 2>/dev/null || echo none)
    [ "$draft" != false ] || die "version $version is already published, raise it in scripts/build-app.sh"
fi

ARCHS="arm64 x86_64" SIGN_IDENTITY="$identity" scripts/build-app.sh

for file in MacOS/VitalNotch Helpers/vitalnotch-hook; do
    if LC_ALL=C grep -aqF "$HOME" "$app/Contents/$file"; then die "$file contains paths of this Mac"; fi
done

pack() { rm -f "$zip" && ditto -c -k --keepParent "$app" "$zip"; }
pack
answer=$(xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait --output-format json)
if [ "$(plutil -extract status raw - <<< "$answer")" != Accepted ]; then
    echo "$answer" >&2
    xcrun notarytool log "$(plutil -extract id raw - <<< "$answer")" --keychain-profile "$profile" >&2 || true
    die "Apple did not accept the app"
fi
# With the ticket inside, the app opens on a Mac without internet too.
xcrun stapler staple -q "$app"
pack

# The same questions that macOS asks when somebody opens the download.
check=$(mktemp -d)
trap 'rm -rf "$check"' EXIT
ditto -x -k "$zip" "$check"
codesign --verify --deep --strict "$check/VitalNotch.app"
xcrun stapler validate -q "$check/VitalNotch.app"
spctl --assess --type execute "$check/VitalNotch.app"
(cd dist && shasum -a 256 VitalNotch.zip | tee VitalNotch.zip.sha256)
echo "Ready: $zip, version $version"

if [ "${draft:-}" = true ]; then
    gh release upload "v$version" "$zip" "$zip.sha256" --clobber
elif [ "${1:-}" = --draft ]; then
    gh release create "v$version" "$zip" "$zip.sha256" --draft --target main --title "VitalNotch $version" --generate-notes
fi
