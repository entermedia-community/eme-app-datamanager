#!/bin/zsh
# ./build.sh <dest> [https://host]  production web (wasm) build, copied to <dest>
#                                   (replaces its contents), e.g.
#                                   ./build.sh ../airandes-server/webapp/site/app
#                                   Server defaults to https://appmaker.eme.world

set -e

DEST="${1%/}"
SITEROOT="${2:-https://appmaker.eme.world}"
SITEROOT="${SITEROOT%/}"
if [[ -z "$DEST" || ! "$SITEROOT" =~ '^https?://' ]]; then
  echo "Usage: ./build.sh <dest> [https://host]   (destination directory, production server URL)" >&2
  exit 1
fi

cd "${0:a:h}"

if [[ ! -d "${DEST:h}" ]]; then
  echo "Missing ${DEST:h}: is the server checked out next to this repo?" >&2
  exit 1
fi

# The app is served at DEST's path below the server's webapp root,
# e.g. ../airandes-server/webapp/site/app -> /site/app/
if [[ "$DEST" != *webapp/* ]]; then
  echo "DEST must live under the server's webapp/ directory: $DEST" >&2
  exit 1
fi
BASE_HREF="/${DEST#*webapp/}/"

# GOOGLE_MAP_API_KEY for the track map; without .env the map is left out.
ENV_FILE=()
[[ -f .env ]] && ENV_FILE=(--dart-define-from-file=.env)

flutter build web --release --wasm --base-href "$BASE_HREF" $ENV_FILE \
  --dart-define=SITEROOT=$SITEROOT

# Only reached if the build succeeded (set -e). --delete drops stale files.
mkdir -p "$DEST"
rsync -a --delete --exclude=.DS_Store build/web/ "$DEST/"
echo "Copied to ${DEST:a}"