#!/usr/bin/env bash

# ./build.sh <dest> <https://host>  production web (wasm) build, copied to <dest>
#                                   (replaces its contents)

set -euo pipefail

DEST="${1:-}"
SITEROOT="${2:-}"
re='^https?://'

if [[ -z "$DEST" || ! "$SITEROOT" =~ $re ]]; then
  echo "Usage: $0 <dest> <https://host>   (destination directory, production server URL)" >&2
  exit 1
fi

# Resolve the script's real directory (handles symlinks safely on Linux)
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
cd -- "$SCRIPT_DIR"

# Strip any trailing slashes from DEST (except if DEST is '/')
[[ "$DEST" != "/" ]] && DEST="${DEST%/}"

DEST_PARENT="$(dirname -- "$DEST")"
if [[ ! -d "$DEST_PARENT" ]]; then
  echo "Missing $DEST_PARENT: is the server checked out next to this repo?" >&2
  exit 1
fi

# The app is served at DEST's path below the server's webapp root,
# e.g. ../airandes-server/webapp/site/app -> /site/app/
if [[ "$DEST" != *webapp/* ]]; then
  echo "DEST must live under the server's webapp/ directory: $DEST" >&2
  exit 1
fi
BASE_HREF="/site/appmaker/"

# Hardcoded Flutter SDK location
FLUTTER_BIN="$HOME/sdks/flutter/bin/flutter"
export PATH="$HOME/sdks/flutter/bin:$PATH"

if [[ ! -x "$FLUTTER_BIN" ]]; then
  echo "Error: Flutter binary not found or not executable at $FLUTTER_BIN" >&2
  exit 1
fi

if ! command -v rsync &>/dev/null; then
  echo "Error: 'rsync' is required but not installed." >&2
  exit 1
fi

# GOOGLE_MAP_API_KEY for the track map; without .env the map is left out.
ENV_FILE=()
if [[ -f .env ]]; then
  ENV_FILE=(--dart-define-from-file=.env)
fi

"$FLUTTER_BIN" build web --release --wasm --base-href "$BASE_HREF" "${ENV_FILE[@]}" \
  --dart-define=SITEROOT="$SITEROOT"

echo "Build succeeded. BASE_HREF=$BASE_HREF SITEROOT=$SITEROOT"

# Only reached if the build succeeded. --delete drops stale files.
mkdir -p -- "$DEST"
rsync -a --delete --exclude=.DS_Store build/web/ "$DEST/"
echo "Copied to $(realpath "$DEST")"