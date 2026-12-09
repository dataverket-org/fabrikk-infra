# The offentlig-data artifact

`offentlig-data.dataverket.org` serves the public overview site built in `../offentlig-data`.
The site image is `registry.dataverket.org/dataverket/offentlig-data` (tenant-first, decision 034), named by digest in
`deployment.yaml`; this directory is a separate Flux config artifact, pushed as `platform/offentlig-data-config` by `bin/artifact offentlig-data --push`. The pointer is
`apps/offentlig-data/source.yaml`.

`deployment.yaml` manages a two-replica ReplicaSet of unprivileged nginx pods. The image listens
on port 8080 and serves `/healthz`; `service.yaml` exposes it on port 80. `httproute.yaml` uses
the Gateway's wildcard HTTPS listener, with an HTTP-to-HTTPS redirect. external-dns creates
the DNS record from the route.

## Ship

```sh
git add artifacts/offentlig-data apps/offentlig-data apps/kustomization.yaml
git commit -m 'Add offentlig-data site artifact'
bin/artifact offentlig-data --push  # requires a terminal and the operator YubiKey
```

Flux picks up the `current` config artifact within ten minutes. A new digest in `deployment.yaml` rolls the pods,
one at a time. After zot is rebuilt empty, `bin/artifact offentlig-data --push` pushes the image again.

## The image

`image.sh` builds the image the pods run: the two site layers of the image the `offentlig-data` repository
published on 2026-11-02, `site/nginx.conf` and `site/public/`, on `nginx/nginx-unprivileged:1.30.9-alpine-slim`.
It works as `artifacts/www/site.sh` does: the pins give one digest, `image.sh` writes it into `deployment.yaml`,
and `prepush.sh` pushes the image when the artifact is pushed.

The image of 2026-11-02 was built on `nginxinc/nginx-unprivileged:1.28-alpine`, a name the nginx project stopped
publishing under in October 2026. The image scan had two known-exploited findings open on it. The site's pages
cannot be built here: they come from research snapshots only the site's builder holds. The repository's
`site/Dockerfile` names the new base since 2026-12-09.

`image.sh` and `prepush.sh` go when the repository publishes an image built from that Dockerfile. Then
`deployment.yaml` names that image's digest and nothing is built here. Until then a new nginx release is a new
`base=` in `image.sh`, by tag and digest, then `image.sh` and a commit.
