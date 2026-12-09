#!/usr/bin/env bash
set -euo pipefail

runtime=$1
shift
if [[ $(basename "$(command -v "$runtime")") == podman ]]; then
  exec "$runtime" run --cgroup-manager=cgroupfs "$@"
fi
exec "$runtime" run "$@"
