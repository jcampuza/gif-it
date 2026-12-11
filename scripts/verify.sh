#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
./scripts/test-release-version.sh
swift format lint --recursive --strict Sources Tests Package.swift
swift test
