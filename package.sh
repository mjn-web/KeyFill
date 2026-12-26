#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -eu
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
image="build/KeyFill-${version}-universal.dmg"
stage=$(mktemp -d "$PWD/build/staging.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# 只打包应用与许可证，登录项由用户自行选择。
ditto --norsrc --noextattr build/KeyFill.app "$stage/KeyFill.app"
ln -s /Applications "$stage/Applications"
cat LICENSE > "$stage/LICENSE.txt"
codesign --verify --strict "$stage/KeyFill.app"
archs=$(lipo -archs "$stage/KeyFill.app/Contents/MacOS/KeyFill")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
hdiutil create -ov -volname "KeyFill $version" -fs HFS+ -format UDZO -srcfolder "$stage" "$image"
hdiutil verify "$image"
