#!/bin/sh
set -eu

if [ "${1:-}" = "--decrypt" ]; then
  # $2 - the directory to read input files (encrypted) from
  # $3 - the encrypted file prefix
  # $4 - the encrypted file suffix
  # $5 - path to the RSA private key to be used for decryption
  if [ "$#" -ne 5 ]; then
    echo "Usage: linkja-matching.sh --decrypt <directory> <prefix> <suffix> <decryptionKey>" >&2
    exit 2
  fi

  data_dir="${LINKJA_DATA_DIR:-/data}"

  if [ ! -d "$data_dir/$2" ] || [ ! -r "$data_dir/$2" ] || [ ! -w "$data_dir/$2" ]; then
    echo "Error: $data_dir/$2 is not readable and writable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi

  if [ ! -r "$data_dir/$5" ]; then
    echo "Error: $data_dir/$5 is not readable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi

  exec java -Djava.library.path="$data_dir" -jar linkja-matching.jar \
    --decrypt \
    --directory "$data_dir/$2" \
    --prefix "$3" \
    --suffix "$4" \
    --decryptionKey "$data_dir/$5"
else
  echo "For modes other than decryption, please run linkja-matching natively on your machine." >&2
  [ "$#" -eq 0 ] || exit 2
fi
