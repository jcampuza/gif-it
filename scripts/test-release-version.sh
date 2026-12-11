#!/bin/bash
set -euo pipefail

version="$(cd "$(dirname "$0")" && pwd)/release-version.sh"
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
git init --quiet "$repo"
cd "$repo"
git config user.name "Release test"
git config user.email "release-test@example.invalid"
git config commit.gpgsign false
git config tag.gpgsign false
git commit --quiet --allow-empty -m Initial

expect_version() {
  local actual
  actual=$("$version")
  if [[ "$actual" != "$1" ]]; then
    echo "Expected $1, got $actual" >&2
    exit 1
  fi
}

expect_version 0.1.0
git tag v0.1.9
git tag -a v0.1.10 -m Release
git tag v1.0.0-beta
git tag v2.01.0
expect_version 0.1.10
git commit --quiet --allow-empty -m Merge
expect_version 0.1.11
git tag v1.0.0
expect_version 1.0.0
git commit --quiet --allow-empty -m Earlier
git commit --quiet --allow-empty -m Later
git tag v1.0.1
git checkout --quiet --detach HEAD^
if "$version" >/dev/null 2>&1; then
  echo "Refusing an outdated release failed" >&2
  exit 1
fi
[[ "$("$version" v3.2.1)" == 3.2.1 ]]
if "$version" v1.2.3-beta 2>/dev/null; then
  echo "Invalid tag was accepted" >&2
  exit 1
fi
echo "Release version checks passed."
