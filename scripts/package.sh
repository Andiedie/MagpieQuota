#!/bin/sh
# Package only the selected commit, never a developer's pre-existing app bundle.
set -eu
cd "$(dirname "$0")/.."
commit=$(git rev-parse --verify HEAD)
if [ -n "$(git status --porcelain --untracked-files=normal)" ]; then
    printf '%s\n' 'Commit or set aside local changes before packaging.' >&2
    exit 1
fi
mkdir -p dist
out="$PWD/dist"
work=$(mktemp -d "${TMPDIR:-$out}/magpie-release.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/source" "$work/verify"
git archive -o "$work/source.tar" "$commit"
tar -xf "$work/source.tar" -C "$work/source"
cd "$work/source"
sh build.sh
app=build/MagpieQuota.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="MagpieQuota-$version-$(uname -m).zip"
ditto -c -k --keepParent --norsrc "$app" "$work/$name"
ditto -x -k "$work/$name" "$work/verify"
copy="$work/verify/MagpieQuota.app"
codesign --verify --strict --verbose=2 "$copy"
cmp "$app/Contents/MacOS/MagpieQuota" "$copy/Contents/MacOS/MagpieQuota"
cd "$work"
shasum -a 256 "$name" > "$name.sha256"
mv "$name" "$name.sha256" "$out/"
cd "$out"
shasum -a 256 -c "$name.sha256"
printf 'Packaged %s from %s\n' "$name" "$commit"
