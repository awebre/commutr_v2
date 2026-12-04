#!/bin/bash
set -euo pipefail

dataset_dir=$(cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(cd -- "$dataset_dir/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/commutr-trip-benchmark.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -module-cache-path "$build_dir/modules" \
    "$project_dir/commutr_v2/Shared/MathUtils.swift" \
    "$project_dir/commutr_v2/Features/FillUps/PumpDisplayReader.swift" \
    "$project_dir/commutr_v2/Features/FillUps/TripDisplayReader.swift" \
    "$dataset_dir/main.swift" \
    -o "$build_dir/benchmark"

cd "$dataset_dir"
"$build_dir/benchmark" "${1:-development}"
