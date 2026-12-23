#!/usr/bin/env bash
set -euo pipefail
SRC="${1:?usage: install-helper.sh <helper-binary>}"
DEST="/Library/PrivilegedHelperTools/com.coolbar.helper"
ESC_SRC="$(printf '%s' "$SRC" | sed "s/'/'\\\\''/g")"

osascript <<EOF
do shell script "mkdir -p /Library/PrivilegedHelperTools && cp '$ESC_SRC' '$DEST' && chown root:wheel '$DEST' && chmod 4755 '$DEST'" with administrator privileges
EOF

echo "Installed $DEST"
