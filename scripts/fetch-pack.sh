#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Fetches a published pack of cases (docs/eval.md, «Пакет случаев») instead of building it from the sources:
# checks its SHA-256, keeps it in the cache and unpacks it. Prints the folder of the cases on stdout.
#
# Usage: scripts/fetch-pack.sh <url or file> <sha256> [cache folder]
#
#   <url or file>   an https:// address or a path of a .tar.zst file (a local copy of the asset, for tests)
#   <sha256>        SHA-256 of the .tar.zst file. Required: a pack that is not checked is not read
#   cache folder    default: .build/pack-cache. The file is kept as <sha256>.tar.zst, unpacked into <sha256>/
#
# The unpacked folder counts only with the mark <sha256>/.ok, put after the whole unpacking. A file in the cache is checked again every time; a wrong one is deleted and fetched again. A download that
# does not match the hash is deleted and the script stops with status 2. Needs `zstd` and `curl` (for a URL).
# The address of the pack of Perekey:
#   https://github.com/tlgnkl/perekey/releases/download/layoutbench-v1/layoutbench-v1-e1.tar.zst
set -euo pipefail

[[ $# -ge 2 && $# -le 3 ]] || { echo "fetch-pack: <url or file> <sha256> [cache folder]" >&2; exit 2; }
source="$1"
want="$(printf '%s' "$2" | tr 'A-F' 'a-f')"
[[ "$want" =~ ^[0-9a-f]{64}$ ]] || { echo "fetch-pack: the hash must be 64 hex digits of SHA-256" >&2; exit 2; }
cache="${3:-$(cd "$(dirname "$0")/.." && pwd)/.build/pack-cache}"
command -v zstd >/dev/null || { echo "fetch-pack: zstd is not in PATH (brew install zstd)" >&2; exit 2; }
mkdir -p "$cache"
file="$cache/$want.tar.zst"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

if [[ -f "$file" && "$(sha "$file")" != "$want" ]]; then
    echo "fetch-pack: the cached file does not match its hash; fetching again" >&2
    rm -f "$file"
fi
if [[ ! -f "$file" ]]; then
    part="$file.part.$$"
    trap 'rm -f "$part"' EXIT
    case "$source" in
        https://*) curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$part" "$source" || { echo "fetch-pack: cannot download $source" >&2; exit 2; } ;;
        http://*) echo "fetch-pack: only https:// is fetched" >&2; exit 2 ;;
        *) [[ -f "$source" ]] || { echo "fetch-pack: no file $source" >&2; exit 2; }; cp "$source" "$part" ;;
    esac
    got="$(sha "$part")"
    if [[ "$got" != "$want" ]]; then
        echo "fetch-pack: SHA-256 of $source is $got, expected $want; the file is not used" >&2
        exit 2
    fi
    mv "$part" "$file"
    rm -rf "$cache/$want"
fi

if [[ ! -f "$cache/$want/.ok" ]]; then
    rm -rf "$cache/$want.part"
    mkdir -p "$cache/$want.part"
    zstd -dc "$file" | tar -x -C "$cache/$want.part"
    # The pack has one folder, named as the pack; its content is moved up to <sha256>/.
    inner=("$cache/$want.part"/*/)
    [[ ${#inner[@]} -eq 1 && -d "${inner[0]}cases" ]] || { echo "fetch-pack: the archive has no <name>/cases" >&2; rm -rf "$cache/$want.part"; exit 2; }
    rm -rf "$cache/$want"
    mv "${inner[0]}" "$cache/$want"
    : > "$cache/$want/.ok"    # the mark of a complete unpacking; a folder without it is unpacked again
    rm -rf "$cache/$want.part"
fi
echo "$cache/$want/cases"
