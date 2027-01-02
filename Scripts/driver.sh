#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
pkg=BlackHole16ch-0.7.1.pkg
scratch=$(mktemp -d)
trap 'rm -f "$scratch/$pkg"; rmdir "$scratch"' EXIT
curl -fLsS "https://existential.audio/downloads/$pkg" -o "$scratch/$pkg"
echo "57254e2f76cd40db7f3f715238b1a2cb2bd08819d38abf4087f2944f71a3641a  $scratch/$pkg" | shasum -a 256 -c -
pkgutil --check-signature "$scratch/$pkg"
mv "$scratch/$pkg" "dist/$pkg"
