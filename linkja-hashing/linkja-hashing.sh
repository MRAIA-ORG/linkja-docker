#!/bin/sh
set -eu

# $1 - aggregator public key
# $2 - patient data file to hash
# $3 - project-specific salt file
# $4 - project-specific private date
# $5 - output directory
if [ "$#" -ne 5 ]; then
  echo "Usage: linkja-hashing.sh <encryptionKey> <patientFile> <saltFile> <privateDate> <outDirectory>" >&2
  exit 2
fi

data_dir="${LINKJA_DATA_DIR:-/data}"

for rel_path in "$1" "$2" "$3"; do
  if [ ! -r "$data_dir/$rel_path" ]; then
    echo "Error: $data_dir/$rel_path is not readable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi
done

if [ -d "$data_dir/$5" ]; then
  out_check="$data_dir/$5"
else
  out_check="$data_dir"
fi

if [ ! -d "$out_check" ] || [ ! -w "$out_check" ]; then
  echo "Error: $out_check is not writable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
  exit 1
fi

exec java -Djava.library.path="$data_dir" -jar linkja-hashing.jar \
  --encryptionKey "$data_dir/$1" \
  --patientFile "$data_dir/$2" \
  --saltFile "$data_dir/$3" \
  --privateDate "$4" \
  --outDirectory "$data_dir/$5"
