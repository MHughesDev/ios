#!/usr/bin/env bash
# Manual smoke test on a Mac: runs a built runner on a booted simulator and calls hello, health and ui_tree.
#
# Usage: runner/scripts/run-local.sh <simulator-udid> [port] [path/to/DeviceLabRunner.xctestrun]
# The simulator must be in the default device set (`xcrun simctl list devices booted`); see README "Device sets".
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
udid="${1:?usage: run-local.sh <simulator-udid> [port] [xctestrun]}"
port="${2:-8100}"
xctestrun="${3:-$here/build/stage/devicelab-ios-runner-$(tr -d '[:space:]' < "$here/VERSION")-iphonesimulator/DeviceLabRunner.xctestrun}"
token="$(openssl rand -hex 24)"  # 192 bits
log="$(mktemp -t devicelab-runner).log"

TEST_RUNNER_DEVICELAB_RUNNER_TOKEN="$token" TEST_RUNNER_DEVICELAB_RUNNER_PORT="$port" \
  xcodebuild test-without-building -xctestrun "$xctestrun" -destination "id=$udid" \
  -only-testing:RunnerUITests/DeviceLabRunnerTests/testServe >"$log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT
echo "xcodebuild pid $pid, log $log"

hello="{\"id\":1,\"method\":\"hello\",\"params\":{\"protocol\":\"devicelab-guest/1\",\"token\":\"$token\"}}"
for _ in $(seq 1 120); do
  if ! kill -0 "$pid" 2>/dev/null; then echo "xcodebuild exited; see $log" >&2; exit 1; fi
  # Any HTTP answer (a GET gets 405) means the runner listens.
  if curl -s --max-time 1 -o /dev/null "http://127.0.0.1:$port/rpc"; then break; fi
  sleep 1
done
# Every request carries the token as a bearer header (guest-protocol.md, "iOS: HTTP on loopback").
auth="Authorization: Bearer $token"
url="http://127.0.0.1:$port/rpc"
json='Content-Type: application/json'
curl -sS --max-time 60 -H "$auth" -H "$json" --data "$hello" "$url" --next \
  -H "$auth" -H "$json" --data '{"id":2,"method":"health","params":{}}' "$url" --next \
  -H "$auth" -H "$json" --data '{"id":3,"method":"ui_tree","params":{"max_nodes":50}}' "$url"
echo
