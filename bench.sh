#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")"
for source in benchmarks/*.jello; do
  jelloc run --path src "$source"
done
