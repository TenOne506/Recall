#!/bin/bash
# Refresh the browser bundles from a local npm install (not needed to build).
set -euo pipefail
cd "$(dirname "$0")/.."
src="${1:-node_modules}"
dest=Resources
mkdir -p "$dest/fonts" "$dest/licenses"
cp "$src/markdown-it/dist/browser/markdown-it.umd.min.js" "$dest/markdown-it.js"
cp "$src/katex/dist/"katex.min.{js,css} "$dest/"
cp "$src/katex/dist/fonts/"*.woff2 "$dest/fonts/"
for lib in markdown-it katex entities mdurl punycode.js linkify-it uc.micro argparse commander; do
    cp "$src/$lib/"LICENSE* "$dest/licenses/$lib.txt"
done
