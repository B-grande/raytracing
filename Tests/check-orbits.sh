#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/periapsis.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

"${CXX:-c++}" -std=c++20 -O2 -Wall -Wextra -Wpedantic -Iinclude Tests/orbits.cpp -o "$work/check"
"$work/check"
