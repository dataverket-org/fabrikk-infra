#!/bin/sh
# Builds the site image the pods run (deployment.yaml): the two site layers of the image the offentlig-data
# repository published, on the nginx base named here, platform linux/amd64. The same three pins give the same
# digest on every machine with the same crane, which is what lets git carry the digest before anything is pushed.
#
#   image.sh            build, and write the digest into deployment.yaml; commit the result
#   image.sh --check    build, and fail if deployment.yaml names another digest
#   image.sh --push     --check, then copy the image into zot; bin/artifact runs this with $user and $password set
#
# The build runs in crane's in-memory registry on a free local port and reads both sources without a login.
# Needs crane on PATH. README.md says when this file goes.
set -eu
unset CDPATH
cd "$(dirname "$0")"

command -v crane >/dev/null || { echo "crane not on PATH" >&2; exit 1; }

repo=registry.dataverket.org/dataverket/offentlig-data
base=docker.io/nginx/nginx-unprivileged:1.30.9-alpine-slim@sha256:169b069632fc542f6cee7a4bc7df2c50c27364faa26df14a0fbff44ea2092607
# Of the image built 2026-11-02, sha256:564f9dcad4ddf2aead027b30a977cb00a0eb00ac78345a3a92e30c4aac81e843:
# site/nginx.conf as /etc/nginx/conf.d/default.conf, then site/public/ as /usr/share/nginx/html/.
conf_layer=sha256:d859c8020379e7303b7db7031696618623ea158cd4812019b7b1131d2e5d98b8
site_layer=sha256:7f17f477e21dd5f29dc7ed5dc17009161588b53b24af3df142b5d9eb75943035

tmp=$(mktemp -d)
reg_pid=
cleanup() {
  if [ -n "$reg_pid" ]; then
    kill "$reg_pid" 2>/dev/null || true
    wait "$reg_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

crane blob "$repo@$conf_layer" > "$tmp/conf.tar.gz"
crane blob "$repo@$site_layer" > "$tmp/site.tar.gz"

crane registry serve --address 127.0.0.1:0 > "$tmp/registry.log" 2>&1 &
reg_pid=$!
port=
for _ in 1 2 3 4 5 6 7 8 9 10; do
  port=$(sed -n 's/.*serving on port \([0-9]*\).*/\1/p' "$tmp/registry.log")
  [ -z "$port" ] || break
  sleep 0.2
done
[ -n "$port" ] || { echo "crane's local registry did not start" >&2; cat "$tmp/registry.log" >&2; exit 1; }
local_repo=127.0.0.1:$port/offentlig-data

built=$(crane append --platform linux/amd64 -b "$base" -f "$tmp/conf.tar.gz" -f "$tmp/site.tar.gz" \
  -t "$local_repo:build" 2>/dev/null)
digest=${built#*@}
ref=$repo@$digest

committed=$(sed -n "s#^ *image: \($repo@sha256:[0-9a-f]*\)\$#\1#p" deployment.yaml)

case "${1:-}" in
  "")
    if [ "$committed" = "$ref" ]; then
      echo "deployment.yaml already names $ref"
    else
      sed -i.bak "s#^\( *image: \)$repo[:@][^ ]*\$#\1$ref#" deployment.yaml
      rm -f deployment.yaml.bak
      grep -q "image: $ref\$" deployment.yaml || { echo "no image in deployment.yaml to update" >&2; exit 1; }
      echo "deployment.yaml now names $ref; commit it"
    fi
    ;;
  --check|--push)
    if [ "$committed" != "$ref" ]; then
      echo "the pins build to $digest, deployment.yaml names ${committed:-nothing}; run image.sh and commit" >&2
      exit 1
    fi
    echo "the image is true to deployment.yaml ($digest)"
    if [ "$1" = --push ]; then
      : "${user:?bin/artifact sets user}" "${password:?bin/artifact sets password}"
      # crane reads credentials only from a Docker config; this one lives in $tmp and goes with it.
      DOCKER_CONFIG=$tmp/docker
      export DOCKER_CONFIG
      printf '%s' "$password" | crane auth login registry.dataverket.org -u "$user" --password-stdin >/dev/null
      crane copy "$local_repo@$digest" "$repo:$(git rev-parse HEAD)"
      echo "pushed $ref"
    fi
    ;;
  *)
    echo "usage: image.sh [--check | --push]" >&2
    exit 1
    ;;
esac
