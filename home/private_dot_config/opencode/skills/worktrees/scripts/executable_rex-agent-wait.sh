#!/usr/bin/env bash
# Wait until the program in a Rex pane reports one of the given states (OSC 7501).
# Usage: rex-agent-wait.sh SESSION_ID BLOCK_ID [STATE,...]
# Prints the matching root status record as JSON.
# Prints {"state":"exited",...} when the program removes its root record, for example when it exits.
set -euo pipefail
session=$1 block=$2 states=${3:-idle,done,blocked,error}

coproc EVENTS { exec rex events -s "$session" --json 2>/dev/null; }
trap 'kill "$EVENTS_PID" 2>/dev/null || true' EXIT

# Let the event stream connect before the first check, so no change is lost.
sleep 0.5
out=$(rex block call -s "$session" -b "$block" program_status |
  jq -c --arg s "$states" 'first(.records[]? | select((.id // "") == "" and (.state | IN($s | split(",")[]))))')
if [[ -n $out ]]; then echo "$out"; exit 0; fi

while IFS= read -r line <&"${EVENTS[0]}"; do
  out=$(jq -c --arg b "$block" --arg s "$states" '
    .payload.event? | select(.type == "block_event" and .payload.block_id == $b) | .payload |
    if .name == "program_status_changed" and .payload.id == "" and (.payload.record.state | IN($s | split(",")[]))
    then .payload.record
    elif .name == "program_status_removed" and (.payload.ids | index(""))
    then {state: "exited", reason: .payload.reason}
    else empty end' <<<"$line")
  if [[ -n $out ]]; then echo "$out"; exit 0; fi
done
echo "rex events stopped before the state changed" >&2
exit 1
