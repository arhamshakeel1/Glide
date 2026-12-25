#!/bin/bash
# For the owner. Double-click to install the newest Glide from Releases. Glide stays closed afterwards, and the version
# you had is kept in Recovery.
exec /usr/bin/python3 -I "$(dirname "$0")/Scripts/update.py" "$@"
