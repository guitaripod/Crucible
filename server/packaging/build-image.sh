#!/usr/bin/env bash
# Builds ghcr.io/guitaripod/crucible-server for x86_64 and arm64 from a published release's own binaries and pushes it as that
# version and as latest. Needs podman, and gh signed in with write:packages.
#   build-image.sh VERSION DOCKERFILE
set -euo pipefail
version=$1
dockerfile=$(realpath "$2")
repo=guitaripod/Crucible
image=ghcr.io/guitaripod/crucible-server

context=$(mktemp -d "${XDG_CACHE_HOME:-$HOME/.cache}/crucible-server-image.XXXXXX")
store() { podman --root "$context/storage" --runroot "$context/run" "$@"; }
finish() {
    podman logout ghcr.io > /dev/null 2>&1 || true
    store system reset --force > /dev/null 2>&1 || true
    rm -r "$context"
}
trap finish EXIT

cd "$context"
cp "$dockerfile" Dockerfile
gh release download "server-v$version" --repo "$repo" --pattern '*linux*'
sha256sum --quiet -c ./*.sha256
tar xzOf "crucible-server-$version-linux-x86_64.tar.gz" crucible-server > crucible-server-amd64
tar xzOf "crucible-server-$version-linux-aarch64.tar.gz" crucible-server > crucible-server-arm64

store manifest create "$image:$version" > /dev/null
store build -q --platform linux/amd64,linux/arm64 --manifest "$image:$version" . > /dev/null
[[ "$(store run --rm "$image:$version" --version)" == "crucible-server $version" ]]

gh auth token | podman login ghcr.io -u "${repo%%/*}" --password-stdin > /dev/null
for name in "$version" latest; do
    store manifest push -q --all "$image:$version" "docker://$image:$name"
done
echo "$image:$version"
