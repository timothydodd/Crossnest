#!/usr/bin/env bash
# Build Crossnest.app (universal, with the Drydock updater) on this Mac and publish it to Drydock as a release of the
# project "crossnest" (https://registry.dodd.rocks/p/crossnest). Mac builds are made
# here, never in CI.
#
#   scripts/release-mac.sh [version]     default: the v* tag on HEAD (tag first)
#   DRY_RUN=1 scripts/release-mac.sh ...  build and show the notes; publish nothing
#
# Signs the app with Developer ID (hardened runtime, secure timestamp) and notarizes and staples it
# (~/github/drydock/scripts/mac-notarize.sh, notarytool profile drydock-notary), also on a dry run.
# Ships a .zip (for the updater and the install script) and a .dmg installer (mac-dmg.sh) to Drydock.
#
# Builds the working tree as it is. Notes: the GitHub release's body, else the
# annotated tag's message, else the commits since the previous tag. Token:
# $DRYDOCK_TOKEN, else the registry.dodd.rocks login in the macOS keychain
# (`docker login registry.dodd.rocks` with a Drydock API token once).
set -euo pipefail
cd "$(dirname "$0")/.."

TAG=${1:-$(git describe --tags --exact-match --match 'v*' HEAD 2>/dev/null || true)}
[ -n "$TAG" ] || { echo "No v* tag on HEAD: tag first or pass a version." >&2; exit 1; }
TAG=v${TAG#v}
VERSION=${TAG#v}
export CI=true   # no Finder windows from packaging steps

rm -rf dist && mkdir -p dist
SWIFT_BUILD_FLAGS="--arch arm64 --arch x86_64 -Xswiftc -DDRYDOCK_UPDATES" \
  APP_VERSION="$VERSION" scripts/bundle.sh release
# Drydock releases are signed with Developer ID (hardened runtime, secure timestamp) and
# notarized by Apple, so they open on any Mac with no Gatekeeper warning. Both are required:
# this stops if the identity or the notarytool profile (drydock-notary) is missing.
# For a build without the certificate, use the ad-hoc fallback of the build script instead.
SIGN_IDENTITY=${MAC_SIGN_IDENTITY:-Developer ID Application: Timothy Dodd (473TMQ54K3)}
security find-identity -v -p codesigning | grep -qF "\"$SIGN_IDENTITY\"" ||
  { echo "Signing identity not in the keychain: $SIGN_IDENTITY" >&2; exit 1; }
codesign --force --options runtime --timestamp --entitlements Resources/Crossnest.entitlements --sign "$SIGN_IDENTITY" build/Crossnest.app
"$HOME/github/drydock/scripts/mac-notarize.sh" build/Crossnest.app
ditto -c -k --keepParent build/Crossnest.app "dist/Crossnest-$VERSION-macos-universal.zip"
# Drag-to-Applications installer next to the zip (the download button offers it; the app updater and the
# install script keep using the zip). Signed, notarized and stapled; nothing is mounted.
"$HOME/github/drydock/scripts/mac-dmg.sh" build/Crossnest.app "dist/Crossnest-$VERSION-macos-universal.dmg" Crossnest

notes=$(mktemp); trap 'rm -f "$notes"' EXIT
gh release view "$TAG" --json body -q .body > "$notes" 2>/dev/null || true
if [ -z "$(tr -d '[:space:]' < "$notes")" ] && [ "$(git cat-file -t "$TAG" 2>/dev/null)" = tag ]; then
  git tag -l --format='%(contents)' "$TAG" > "$notes"
fi
if [ -z "$(tr -d '[:space:]' < "$notes")" ]; then
  prev=$(git describe --tags --abbrev=0 --match 'v*' "$TAG^" 2>/dev/null || true)
  git log --pretty='- %s' "${prev:+$prev..}$(git rev-parse -q --verify "$TAG" >/dev/null && echo "$TAG" || echo HEAD)" > "$notes"
fi

if [ -n "${DRY_RUN:-}" ]; then
  echo "--- notes ---"; cat "$notes"; echo "--- would publish to Drydock as $VERSION ---"; ls -l dist
  exit 0
fi

export DRYDOCK_URL=${DRYDOCK_URL:-https://registry.dodd.rocks}
if [ -z "${DRYDOCK_TOKEN:-}" ]; then
  DRYDOCK_TOKEN=$(echo registry.dodd.rocks | docker-credential-osxkeychain get | python3 -c 'import json,sys; print(json.load(sys.stdin)["Secret"])')
  export DRYDOCK_TOKEN
fi
pre=()
case "$VERSION" in *-*) pre=(--prerelease) ;; esac
"$HOME/github/drydock/scripts/publish.sh" crossnest "$VERSION" --notes-file "$notes" ${pre[@]+"${pre[@]}"} dist/*.zip dist/*.dmg
