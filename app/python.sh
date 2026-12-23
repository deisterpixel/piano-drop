#!/bin/bash
# Builds Python from its source without OpenSSL, because Piano Drop encrypts nothing and says so
# in App Store Connect. Everything stays in build/python. Prints the folder of the result.
#
#   app/python.sh 3.10.21
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$1
SHA256=a0da1e72132e950154eca0f6f47d5db828454700de20e5113667940d81e0db04   # of the source below
OUT="$PWD/build/python/plain-$VERSION"
if [ ! -x "$OUT/bin/python3" ]; then
  WORK="$PWD/build/python/src"
  ARCHIVE="$WORK/Python-$VERSION.tar.xz"
  mkdir -p "$WORK"
  [ -f "$ARCHIVE" ] || curl -sSfL -o "$ARCHIVE" "https://www.python.org/ftp/python/$VERSION/Python-$VERSION.tar.xz"
  echo "$SHA256  $ARCHIVE" | shasum -a 256 -c - >&2
  rm -rf "$WORK/Python-$VERSION" "$OUT"
  tar xf "$ARCHIVE" -C "$WORK"
  cd "$WORK/Python-$VERSION"
  # Encryption, and parts that the app does not use and that would need libraries from this Mac.
  printf '%s\n' '*disabled*' _ssl _hashlib _crypt _lzma _tkinter _gdbm _dbm nis readline _curses _curses_panel _sqlite3 > Modules/Setup.local
  # Only Apple's tools and libraries, nothing from Homebrew.
  export PATH=/usr/bin:/bin:/usr/sbin:/sbin MACOSX_DEPLOYMENT_TARGET=14.0
  {
    ./configure --prefix="$OUT" --enable-shared --without-ensurepip --disable-test-modules \
      CFLAGS="-O3" ac_cv_working_openssl_ssl=no ac_cv_working_openssl_hashlib=no
    make -j "$(sysctl -n hw.ncpu)"
    make install
  } > "$WORK/build.log" 2>&1 || { tail -30 "$WORK/build.log" >&2; exit 1; }
fi
echo "$OUT"
