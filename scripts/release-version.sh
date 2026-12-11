#!/bin/bash
set -euo pipefail

# Print the numeric bundle version. A manually pushed tag sets it explicitly.
pattern='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if (( $# )); then
  if [[ ! "$1" =~ $pattern ]]; then
    echo "Expected a release tag like v1.2.3" >&2
    exit 1
  fi
  echo "${1#v}"
  exit 0
fi

# Reuse a tag on this commit when retrying a failed upload or rerunning a release.
at_head=$(git tag --points-at HEAD --sort=-version:refname --list 'v*')
while read -r tag; do
  if [[ "$tag" =~ $pattern ]]; then
    echo "${tag#v}"
    exit 0
  fi
done <<< "$at_head"

tags=$(git tag --sort=-version:refname --list 'v*')
while read -r tag; do
  if [[ "$tag" =~ $pattern ]]; then
    if git merge-base --is-ancestor HEAD "refs/tags/$tag"; then
      echo "A later commit already has release tag $tag" >&2
      exit 1
    fi
    echo "${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"
    exit 0
  fi
done <<< "$tags"

echo 0.1.0
