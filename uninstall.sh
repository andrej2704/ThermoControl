#!/bin/bash
#
# ThermoControl Uninstall
# Removes the daemon, app, CLI, and ThermoControl files in the caller's home.
#

set -e

echo "Uninstalling ThermoControl..."

cli=/usr/local/bin/thermocontrol
if [ ! -x "$cli" ]; then
    cd "$(dirname "$0")"
    cli=.build/release/thermocontrol
fi
if [ ! -x "$cli" ]; then
    echo "ThermoControl CLI not found. Run swift build -c release from the checkout, then retry." >&2
    exit 1
fi
sudo "$cli" uninstall
rm -rf ~/Library/Logs/ThermoControl
rm -rf ~/Library/Application\ Support/ThermoControl

echo "ThermoControl removed."
