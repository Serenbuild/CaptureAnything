#!/bin/bash
# 用法：publish.sh v0.8.0
# release.yml 只建草稿。这里在本机给两个安装包签名、传上签名文件，再正式发布。
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=${1:?用法：publish.sh v0.8.0}
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
gh release download "$TAG" --pattern '*.dmg' --dir "$DIR"
test "$(find "$DIR" -name '*.dmg' | wc -l)" -eq 2 || { echo "草稿里应当正好有两个 DMG。"; exit 1; }
xcrun swift Scripts/updatekey.swift sign "$DIR"/*.dmg
shasum -a 256 "$DIR"/*.dmg
gh release upload "$TAG" "$DIR"/*.sig --clobber
gh release edit "$TAG" --draft=false
