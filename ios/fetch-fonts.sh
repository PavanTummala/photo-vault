#!/bin/sh
# Fetch the bundled OFL display fonts (Italiana + Cormorant Garamond)
# from the official google/fonts repository, verifying SHA-256.
#
# Why this script exists: the fonts are binary assets. If you cloned this
# repo and ios/PhotoVault/Resources/Fonts/*.ttf are missing (some push
# routes cannot carry binaries), run this once before building:
#
#     sh ios/fetch-fonts.sh
#
# The app itself never touches the network; this is build-time only,
# from pinned upstream URLs, checksum-verified. Licenses (SIL OFL 1.1)
# live beside the fonts as OFL-*.txt.
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)/PhotoVault/Resources/Fonts"
mkdir -p "$DIR"
BASE="https://raw.githubusercontent.com/google/fonts/main/ofl"

verify() { # filename sha256
    [ -f "$DIR/$1" ] && echo "$2  $DIR/$1" | shasum -a 256 -c - >/dev/null 2>&1
}
fetch() { # url filename sha256
    if verify "$2" "$3"; then echo "have $2 (SHA-256 ok)"; return; fi
    echo "fetching $2"
    TMP="$DIR/.$2.tmp"
    rm -f "$TMP"
    if ! curl -fsSL --retry 3 -o "$TMP" "$1"; then
        echo "error: could not download $2 from $1" >&2
        echo "Check your internet connection and build again." >&2
        rm -f "$TMP"; exit 1
    fi
    if ! echo "$3  $TMP" | shasum -a 256 -c - >/dev/null 2>&1; then
        echo "error: CHECKSUM MISMATCH for $2 — refusing to use it." >&2
        rm -f "$TMP"; exit 1
    fi
    mv "$TMP" "$DIR/$2"
    echo "fetched $2 (SHA-256 ok)"
}

fetch "$BASE/italiana/Italiana-Regular.ttf" \
      "Italiana-Regular.ttf" \
      "0ad271d9cd42a57cd5c5fa483ae2406a8138b95acb2a43eb73a8d37b7291fee9"
fetch "$BASE/cormorantgaramond/CormorantGaramond%5Bwght%5D.ttf" \
      "CormorantGaramond.ttf" \
      "b20b7d9626dd956b2c5e558692ad328b1f19e3275e2782db4fa07670d83f35e0"
fetch "$BASE/cormorantgaramond/CormorantGaramond-Italic%5Bwght%5D.ttf" \
      "CormorantGaramond-Italic.ttf" \
      "0f48ea6abb2084537854f7174c470991a463b13036309e3b50a81511611c530d"
echo "fonts ready in $DIR"
