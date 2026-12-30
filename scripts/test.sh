#!/usr/bin/env bash
# Run each Bake target's goss.yaml against the image `just build` loaded, then, where the image carries a fixture
# repository, run that repository's gate inside it as a GitHub Actions job would.
set -euo pipefail

docker buildx bake --print 2>/dev/null |
    jq -r '.target[] | "\(.tags[0]) \(.context)"' |
    while read -r image context; do
        # Stdin stays closed so no step can read the rest of the target list.
        bash scripts/image-test.sh "$image" "$context/goss.yaml" </dev/null
        if [[ -d "$context/consumer" ]]; then
            bash scripts/consumer.sh "$image" "$context/consumer" </dev/null
        fi
    done
