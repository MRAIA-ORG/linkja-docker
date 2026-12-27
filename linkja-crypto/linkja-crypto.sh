#!/bin/sh
set -eu

if [ "$#" -ne 0 ]; then
  echo "Usage: linkja-crypto.sh (takes no arguments)" >&2
  exit 2
fi

data_dir="${LINKJA_DATA_DIR:-/data}"
src_dir="${LINKJA_SRC_DIR:-/opt/linkja}"

if [ ! -d "$data_dir" ] || [ ! -w "$data_dir" ]; then
  echo "Error: $data_dir is not writable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
  exit 1
fi

if [ -e "$data_dir/liblinkjacrypto.so" ] && [ ! -w "$data_dir/liblinkjacrypto.so" ]; then
  echo "Error: $data_dir/liblinkjacrypto.so is not writable by UID $(id -u). Fix ownership or remove the old file." >&2
  exit 1
fi

build_dir=$(mktemp -d "${TMPDIR:-/tmp}/linkja-crypto.XXXXXX")
cleanup() {
  rm -rf "$build_dir"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

cp -RP "$src_dir"/. "$build_dir"/
chmod -R u+w "$build_dir"
cd "$build_dir"

cmake . -DCMAKE_BUILD_TYPE=Release
make clean
make

cp ./target/liblinkjacrypto.so "$data_dir/liblinkjacrypto.so"
