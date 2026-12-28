#!/usr/bin/env bash

# Fails when a manifest starts a Docker daemon whose API listens beyond the
# pod's loopback address or a unix socket. The API has no authentication, so
# a job container or another pod that reaches it is root in the privileged
# Docker-in-Docker container.

set -eu -o pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v yj >/dev/null 2>&1 || .buildkite/install-yj.sh

# Prints every listen address outside loopback: from the --host/-H flags of
# containers that run dockerd, and from "hosts" in a ConfigMap's daemon.json.
# shellcheck disable=SC2016
FILTER='
def flag_hosts:
  . as $argv
  | range(0; $argv | length) as $i
  | $argv[$i]
  | if test("^(--host|-H)=") then sub("^(--host|-H)="; "")
    elif . == "--host" or . == "-H" then $argv[$i + 1] // ""
    else empty end;

[
  (.. | objects
    | [(.command?, .args?) | arrays | .[] | strings]
    | select(any(.[]; test("(^|/)dockerd$")))
    | flag_hosts),
  (select(.kind? == "ConfigMap") | .data?["daemon.json"]? | strings | fromjson? | .hosts? | arrays | .[] | strings)
]
| .[]
| select(test("^(unix://|fd://|tcp://(127\\.0\\.0\\.1|localhost|\\[::1\\])(:[0-9]+)?$)") | not)
'

docs="$(mktemp -d)"
trap 'rm -rf "$docs"' EXIT

status=0
while IFS= read -r -d '' file; do
  # yj reads one YAML document per input, so split multi-document files.
  rm -f "$docs"/*
  awk -v dir="$docs" '/^---[ \t]*$/ { n++; next } { print > (dir "/" n) }' n=0 "$file"
  for doc in "$docs"/*; do
    [ -e "$doc" ] || continue
    exposed="$(yj <"$doc" | jq -r "$FILTER")"
    if [ -n "$exposed" ]; then
      echo "$file: the Docker daemon must only listen on loopback or a unix socket, found: $(echo "$exposed" | paste -sd' ' -)"
      status=1
    fi
  done
done < <(find base components examples instances -name '*.yaml' -print0)

exit "$status"
