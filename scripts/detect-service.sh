#!/usr/bin/env bash
set -euo pipefail

directory=$(git diff --name-only --no-renames "$1" "$2" -- terraform/services/ |
  awk -F/ 'NF >= 5 && $3 ~ /^[a-z0-9][a-z0-9-]*$/ && $4 ~ /^(dev|prod|shared)$/ {
    print $1 "/" $2 "/" $3 "/" $4
  }' | sort -u)

[[ -n "$directory" && "$directory" != *$'\n'* ]]
test -f "$directory/main.tf"

{
  echo "working-directory=$directory"
  echo "state-key=${directory#terraform/}/terraform.tfstate"
} >> "$GITHUB_OUTPUT"