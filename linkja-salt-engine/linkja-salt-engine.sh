#!/bin/sh
set -eu

# $1 - salt engine program mode (--generateProject, --addSites, --version)
data_dir="${LINKJA_DATA_DIR:-/data}"

if [ "${1:-}" = "--generateProject" ]; then
  # $2 - site file
  # $3 - project name
  if [ "$#" -ne 3 ]; then
    echo "Usage: linkja-salt-engine.sh --generateProject <siteFile> <projectName>" >&2
    exit 2
  fi

  if [ ! -r "$data_dir/$2" ]; then
    echo "Error: $data_dir/$2 is not readable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi

  site_dir=$(dirname "$data_dir/$2")
  if [ ! -d "$site_dir" ] || [ ! -w "$site_dir" ]; then
    echo "Error: $site_dir is not writable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi

  exec java -Djava.library.path="$data_dir" -jar linkja-salt-engine.jar \
    --generateProject \
    --siteFile "$data_dir/$2" \
    --projectName "$3"
elif [ "${1:-}" = "--addSites" ]; then
  # $2 - site file
  # $3 - existing salt file
  if [ "$#" -ne 3 ]; then
    echo "Usage: linkja-salt-engine.sh --addSites <siteFile> <saltFile>" >&2
    exit 2
  fi

  for rel_path in "$2" "$3"; do
    if [ ! -r "$data_dir/$rel_path" ]; then
      echo "Error: $data_dir/$rel_path is not readable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
      exit 1
    fi
  done

  site_dir=$(dirname "$data_dir/$2")
  if [ ! -d "$site_dir" ] || [ ! -w "$site_dir" ]; then
    echo "Error: $site_dir is not writable by UID $(id -u). On Linux, pass --user \"\$(id -u):\$(id -g)\"." >&2
    exit 1
  fi

  exec java -Djava.library.path="$data_dir" -jar linkja-salt-engine.jar \
    --addSites \
    --siteFile "$data_dir/$2" \
    --saltFile "$data_dir/$3"
elif [ "$#" -eq 0 ] || { [ "$#" -eq 1 ] && [ "$1" = "--version" ]; }; then
  exec java -Djava.library.path="$data_dir" -jar linkja-salt-engine.jar --version
else
  echo "Usage: linkja-salt-engine.sh --generateProject <siteFile> <projectName> | --addSites <siteFile> <saltFile> | --version" >&2
  exit 2
fi
