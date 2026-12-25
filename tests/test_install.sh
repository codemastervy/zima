#!/usr/bin/env bash
# Tests src/install.sh with a made-up release: no network, nothing outside a temporary folder is changed.
# Usage: bash tests/test_install.sh
# shellcheck disable=SC2001,SC2016,SC2329
set -uo pipefail

cd "$(dirname "$0")/.." || exit 2

WORK=$(mktemp -d) || exit 2
trap 'rm -rf "$WORK"' EXIT
FAILED=0

# run <digest> <asset name> [setup command]: runs install.sh with stand-ins for the parts the base image provides.
run() {
  export DIGEST_IN="$1" ASSET="$2" SETUP="${3:-true}"
  export STORAGE="${WORK:?}/storage"
  rm -rf "$STORAGE" && mkdir -p "$STORAGE"
  OUT=$(bash -c '
    set -Eeuo pipefail
    info() { echo "info: $*"; }; warn() { echo "warn: $*"; }; error() { echo "error: $*"; }
    makeDir() { mkdir -p "$1"; }
    setOwner() { :; }
    hasData() { [ -s "$STORAGE/data.img" ]; }
    wget() {
      echo "asked: ${*: -1}" >&2
      jq -n --arg n "$ASSET" --arg d "$DIGEST_IN" \
        "{assets: [{name: \$n, size: 5, browser_download_url: \"https://example.invalid/x.iso\", digest: (if \$d == \"\" then null else \$d end)}]}"
    }
    downloadRetry() { echo "downloaded: $6"; printf image > "$1"; }
    eval "$SETUP"
    load() { . src/install.sh; }
    load
    echo "boot: ${BOOT#"$STORAGE"/}"
  ' 2>&1)
  CODE=$?
}

check() {
  local what="$1"; shift
  if "$@"; then echo "ok    $what"; else echo "FAIL  $what (exit $CODE)"; echo "$OUT" | sed 's/^/        /'; FAILED=1; fi
}
says() { grep -qF -- "$1" <<< "$OUT"; }
silent() { ! says "$1"; }

GOOD="sha256:$(printf image | sha256sum | cut -d' ' -f1)"
ISO="zimaos-x86_64-1.6.2.iso"

run "$GOOD" "$ISO"
check "a matching image is used" [ "$CODE" = 0 ]
check "it becomes the boot image" says "boot: boot.iso"
check "the default version is asked for" says "releases/tags/v1.6.2"

run "sha256:$(printf other | sha256sum | cut -d' ' -f1)" "$ISO"
check "a changed image stops the start" [ "$CODE" = 60 ]
check "and is deleted" [ -z "$(ls -A "$STORAGE")" ]

run "" "$ISO"
check "an old release without a fingerprint still works" [ "$CODE" = 0 ]
check "with a warning" says "only its size was checked"

run "$GOOD" "something-else.iso"
check "a release without the installer stops the start" [ "$CODE" = 60 ]
check "before anything is downloaded" silent "downloaded:"

run "$GOOD" "zimaos-x86_64-1.5.0.iso" "VERSION=v1.5.0"
check "VERSION may start with a v" [ "$CODE" = 0 ]

run "$GOOD" "$ISO" 'printf disk > "$STORAGE/data.img"; printf old > "$STORAGE/boot.iso"'
check "an installed disk is used as it is" says "boot: none"
check "without downloading" silent "downloaded:"
check "and the old installer is removed" [ ! -e "$STORAGE/boot.iso" ]

run "$GOOD" "$ISO" 'printf own > "$STORAGE/boot.iso"'
check "your own installer is kept" [ "$(cat "$STORAGE/boot.iso")" = own ]
check "without downloading" silent "downloaded:"

exit "$FAILED"
