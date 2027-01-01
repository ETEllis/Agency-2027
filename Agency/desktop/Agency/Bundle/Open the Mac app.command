#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export AGENCY_STUDIO_HOME="${AGENCY_STUDIO_HOME:-$HOME/.agency/studio}"
export AGENCY_STUDIO_URL=http://127.0.0.1:7463
listener="$(/usr/sbin/lsof -nP -t -iTCP@127.0.0.1:7463 -sTCP:LISTEN 2>/dev/null || true)"
if [[ -z "$listener" ]]; then exec /usr/bin/open "$PWD/Agency.app"; fi
[[ "$listener" =~ ^[0-9]+$ ]] || { echo 'The office address is busy.'; exit 1; }
program="$(/bin/ps -p "$listener" -o comm=)"
if [[ "$program" == "$PWD/Agency.app/Contents/Helpers/agency" ]]; then exec /usr/bin/open "$PWD/Agency.app"; fi
if [[ "$program" != "$PWD/agency" ]] || ! /usr/sbin/lsof -a -p "$listener" -t -- "$AGENCY_STUDIO_HOME/office.sqlite" >/dev/null 2>&1; then
    echo 'Another office is open. Use its Mac app or close that office before continuing.'
    exit 1
fi
if ! ./agency studio identity >/dev/null 2>&1; then echo 'Open Start Agency.command first.'; exit 1; fi
export AGENCY_STUDIO_TOKEN="$(cat "$AGENCY_STUDIO_HOME/owner.token")"
# Launch the signed bundle through Launch Services so macOS associates
# privacy prompts with Agency. The token stays out of the command line.
export AGENCY_APP="$PWD/Agency.app"
exec /usr/bin/osascript -l JavaScript <<'AGENCY_OPEN'
ObjC.import('AppKit');
const env=$.NSProcessInfo.processInfo.environment;
const get=k=>ObjC.unwrap(env.objectForKey(k));
const url=$.NSURL.fileURLWithPath(get('AGENCY_APP'));
const config=$.NSWorkspaceOpenConfiguration.configuration;
config.activates=true;
config.createsNewApplicationInstance=false;
config.environment=$({AGENCY_STUDIO_URL:get('AGENCY_STUDIO_URL'), AGENCY_STUDIO_TOKEN:get('AGENCY_STUDIO_TOKEN')});
let complete=false, ok=false;
$.NSWorkspace.sharedWorkspace.openApplicationAtURLConfigurationCompletionHandler(url,config,(app,error)=>{
    ok=Boolean(app && !app.isNil());
    complete=true;
});
const deadline=Date.now()+18000;
while (!complete&&Date.now()<deadline) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05));
if (!ok) throw Error('Agency did not open. Check access to the app and try again.');
AGENCY_OPEN
