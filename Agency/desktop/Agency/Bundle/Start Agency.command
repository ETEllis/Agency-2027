#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export AGENCY_STUDIO_HOME="${AGENCY_STUDIO_HOME:-$HOME/.agency/studio}"
echo 'Keep this window open to run your private Agency office. Control-C stops the host.'
exec ./agency studio serve --open --team launch
