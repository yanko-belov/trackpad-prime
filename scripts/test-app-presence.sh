#!/bin/bash
# Runs the production presence coordinator against a deterministic fake host.
# No AppKit, visible windows, Dock/menu-bar changes, or login registration.
set -euo pipefail

task_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_workspace="$(mktemp -d "${TMPDIR:-/tmp}/trackpad-prime-presence-tests.XXXXXX")"
trap 'rm -rf "$test_workspace"' EXIT

swiftc -swift-version 5 \
  "$task_root/Sources/TrackpadPrime/AppPresenceCoordinator.swift" \
  "$task_root/Tests/Presence/main.swift" \
  -o "$test_workspace/presence-tests"
"$test_workspace/presence-tests"
