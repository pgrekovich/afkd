#!/bin/bash
# Prints the Homebrew cask for a version: scripts/cask.sh 1.2.3 path/to/afkd-1.2.3.dmg
set -euo pipefail
version="$1"
sha="$(shasum -a 256 "$2" | cut -d' ' -f1)"
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" "$(dirname "$0")/../packaging/afkd.rb"
