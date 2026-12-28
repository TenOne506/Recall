#!/bin/bash
# Build source-only and app-only archives. Source is packaged from an allowlist,
# not the entire checkout: never include notes, personal data or DerivedData.
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d "$PWD/.build/release.XXXXXX")"
mkdir "$stage/Recall"
for path in .gitignore README.md Info.plist build.sh test.sh package.json package-lock.json project.yml \
    Sources/*.swift Tests/*.swift Tools/*.swift Tools/*.sh Tools/Recall.png Resources/*.html Resources/*.css Resources/*.js \
    Resources/fonts/*.woff2 Resources/licenses/*.txt Recall.xcodeproj/project.pbxproj \
    Recall.xcodeproj/project.xcworkspace/contents.xcworkspacedata Recall.xcodeproj/xcshareddata/xcschemes/Recall.xcscheme; do
    mkdir -p "$stage/Recall/$(dirname "$path")"
    cp -X "$path" "$stage/Recall/$path"
done
(
    cd "$stage"
    zip -Xqr Recall-source.zip Recall
)
codesign --verify --strict --deep .build/Recall.app
ditto -c -k --norsrc --noextattr --keepParent .build/Recall.app "$stage/Recall-macOS.zip"
for archive in "$stage"/*.zip; do
    unzip -tq "$archive"
    cp "$archive" .build/
done
shasum -a 256 .build/Recall-*.zip
