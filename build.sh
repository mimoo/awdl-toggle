#!/bin/bash
# Usage: ./build.sh             build into ./build
#        ./build.sh --install   build, copy to ~/Applications, and open
#        ./build.sh --uninstall remove the app, login item, and password-free rule
set -euo pipefail
cd "$(dirname "$0")"

NAME="AWDL Toggle"
BUILT="build/$NAME.app"
INSTALLED="$HOME/Applications/$NAME.app"
AGENT="$HOME/Library/LaunchAgents/local.awdl-toggle.plist"
RULE="/etc/sudoers.d/awdl-toggle"

stop_running() {
  if pkill -x AWDLToggle; then sleep 1; fi
}

if [[ "${1:-}" == "--uninstall" ]]; then
  stop_running
  rm -rf "$INSTALLED" "$AGENT"
  if [[ -e "$RULE" ]]; then
    osascript -e "do shell script \"/bin/rm -f $RULE\" with prompt \"Remove AWDL Toggle's password-free access.\" with administrator privileges"
  fi
  echo "Removed. AWDL stays in its current state until macOS or a restart turns it back on."
  exit 0
fi

rm -rf build
mkdir -p "$BUILT/Contents/MacOS"
swiftc -O -swift-version 5 -o "$BUILT/Contents/MacOS/AWDLToggle" main.swift
cp Info.plist "$BUILT/Contents/Info.plist"
codesign --force --sign - "$BUILT"
echo "Built $BUILT"

if [[ "${1:-}" == "--install" ]]; then
  stop_running
  mkdir -p "$HOME/Applications"
  rm -rf "$INSTALLED"
  ditto "$BUILT" "$INSTALLED"
  open "$INSTALLED"
  echo "Installed and opened $INSTALLED"
fi
