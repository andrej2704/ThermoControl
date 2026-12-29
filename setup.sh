#!/bin/bash
#
# ThermoControl Setup
# Run once: ./setup.sh
#

set -e

cd "$(dirname "$0")"

echo "Building ThermoControl..."
swift build -c release --quiet

echo "Installing (requires admin password once)..."

# Kill old app and reset fans
pkill -x ThermoControlApp 2>/dev/null || true
sleep 1
/usr/local/bin/thermocontrol auto 2>/dev/null || true

# Generate app icon if needed
if [ ! -f ThermoControl.icns ]; then
    echo "Generating app icon..."
    swift Scripts/generate-icon.swift
    iconutil -c icns ThermoControl.iconset -o ThermoControl.icns
fi

# Clear extended attributes (quarantine) with Apple's xattr by full path: a bare
# `xattr` can resolve to a non-Apple one earlier in PATH (e.g. Python's xattr
# tool), which has no -r and fails the install.
XATTR=/usr/bin/xattr

# Install CLI and daemon (handles stopping old daemon if present)
sudo "$XATTR" -c .build/release/thermocontrol
sudo .build/release/thermocontrol install

# Create the .app bundle in /Applications via the single shared assembler.
# Version and macOS floor come from ThermoControlVersion — no hardcoding, and
# byte-identical to the bundle the Homebrew path assembles.
sudo .build/release/thermocontrol build-app \
    --binary .build/release/ThermoControlApp \
    --icon ThermoControl.icns \
    --dest /Applications/ThermoControl.app
# Clear every file in the bundle, not just the top folder. find walks the tree
# instead of relying on -r; -s clears a symlink itself, never what it points to.
sudo find /Applications/ThermoControl.app -exec "$XATTR" -cs {} +

# Update Spotlight index
sudo mdimport /Applications/ThermoControl.app 2>/dev/null || true

echo ""
echo "ThermoControl installed."
echo "  - Open from Spotlight: search 'ThermoControl'"
echo "  - Open from Finder: Applications > ThermoControl"
echo "  - Or from terminal: open /Applications/ThermoControl.app"
echo ""
echo "Turn on 'Launch at Login' in ThermoControl Settings and it starts automatically."
