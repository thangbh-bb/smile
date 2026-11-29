#!/bin/sh
# Dựng video demo có nhạc nền (tự sáng tác bằng code): ../dist/Smile-demo.mp4
set -e
cd "$(dirname "$0")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swiftc -O -swift-version 5 -o "$WORK/soundtrack" soundtrack.swift
swift make-video.swift --cues > "$WORK/cues.txt"
swift make-video.swift "$WORK/silent.mp4"
mkdir -p ../dist
"$WORK/soundtrack" "$WORK/silent.mp4" "$WORK/cues.txt" ../dist/Smile-demo.mp4
