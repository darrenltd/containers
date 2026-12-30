#!/usr/bin/env bash
# Runs an image's goss.yaml inside a container started from it, with goss's static Linux binary called through
# `docker exec`, as ADR-0013 in ~/.claude sets out: dgoss would run each check through `sh -c`, which a shell-less image
# lacks. `just test` and CI both reach goss through this file, so its release is pinned here alone.
#
# Usage: image-test.sh <image> <goss.yaml>
set -euo pipefail

image="$1"
spec="$2"

goss_version="0.4.10"

# goss runs inside the container, so its binary follows the image's architecture rather than this machine's. Each
# SHA-256 comes from the release's goss_<version>_SHA256SUMS.
case "$(docker image inspect --format '{{.Architecture}}' "$image")" in
amd64)
    goss_arch=x86_64
    goss_sha256=26e365428946294bcec0c61d867bb3c8349f39feb3d0e6f59084e98632785cc7
    ;;
arm64)
    goss_arch=arm64
    goss_sha256=90a59612b4d67d9f1a9038634c000790136bb82526a69de1e81ac075c2f6d2c6
    ;;
*)
    echo "$image is built for an architecture goss has no archive pinned for here." >&2
    exit 1
    ;;
esac

goss_dir="tmp/goss/$goss_version"
archive="$goss_dir/goss_${goss_version}_linux_${goss_arch}.tar.gz"
if [[ ! -f "$archive" ]]; then
    mkdir -p "$goss_dir"
    curl --fail --silent --show-error --location --max-time 60 --output "$archive.part" \
        "https://github.com/goss-org/goss/releases/download/v$goss_version/goss_${goss_version}_linux_${goss_arch}.tar.gz"
    mv "$archive.part" "$archive"
fi
if ! echo "$goss_sha256  $archive" | shasum --algorithm 256 --check --status; then
    echo "$archive doesn't match the SHA-256 pinned in $0. Delete it, and check the pin before testing again." >&2
    exit 1
fi

staged="$(mktemp -d "${TMPDIR:-/tmp}/goss.XXXXXX")"
tar -xzf "$archive" -C "$staged" goss
cp "$spec" "$staged/goss.yaml"
# docker cp keeps each file's mode, and mktemp makes the folder its owner's alone, where the image's own user reads it.
chmod -R a+rX "$staged"

# The toolchain image's own command exits at once, so the container idles until goss has run.
container="$(docker create --entrypoint tail "$image" -f /dev/null)"
trap 'docker rm --force "$container" > /dev/null; rm -r "$staged"' EXIT
# A copy into the created container rather than a bind mount, which an editor that saves by replacing a file defeats.
docker cp --quiet "$staged/." "$container:/goss"
docker start "$container" >/dev/null

timeout 300 docker exec "$container" /goss/goss --gossfile /goss/goss.yaml validate
