# The forge

`git.dataverket.org`: Forgejo from the upstream chart (`release.yaml`, `repo.yaml`), its database (`postgres.yaml`,
`backup.yaml`, `docs/storage.md`, `backup/README.md`), the Dataverket theme, and the actions org the forge keeps as a
mirror (decisions 022 and 023). Its admin, mailer and OAuth Secrets are `*.enc.yaml` here since 2026-10-05.

## Settings in the release

- `DEFAULT_ACTIONS_URL: self`: a workflow's `uses: actions/<name>` resolves on this forge's actions org, not on
  data.forgejo.org. An action from elsewhere needs its full address in the workflow.
- `SECRET_KEY`, `INTERNAL_TOKEN`, `JWT_SECRET` and `LFS_JWT_SECRET` come from `forgejo-security.enc.yaml`. Forgejo
  generated them into `app.ini` on the volume at first start; pinned here, a restore onto an empty volume can still
  read what the database holds encrypted with them (`backup/README.md`, "Needed for any restore").
- The forge refuses basic authentication, so the admin credential is of no use over the API. Anything that needs
  a user or a token without a password runs the `forgejo` CLI inside the forgejo pod.

## Merge commits only

fabrikk attests a work item with a signed tag, `attestation/<commit>`, on the commit it verified. A rebase, a rebase
with a merge commit or a squash on the forge makes a new commit that the tag does not name, and "Update branch
by rebase" rewrites the pull request's head before the merge. So a repository whose pull requests carry attestations
merges with a merge commit only, the default style. Fast-forward would also keep the commit, and is off all the
same, so every pull request shows in the branch's history as a merge. Its branch rule does not require an
up-to-date branch, which would force an update before every merge that follows another. The workflow
`@dataverket/forgejo-stagecraft-merge-settings`, shipped with `@dataverket/forgejo`, sets this; `dataverket/fabrikk`
has it since 2026-11-11, and is the only such repository:

```sh
swamp workflow run @dataverket/forgejo-stagecraft-merge-settings \
  --input forgejo=forgejo --input owner=dataverket --input name=fabrikk
```

- "Update branch by merge" stays. It keeps the attested commit but moves the head, and fabrikk refuses a head that is
  not the attested commit; `validate-attestation` tells the reader to open a new pull request from the attested
  commit.
- `requireSignedCommits` is off on `main`: it refuses a merge of a branch with unsigned commits, and a commit on a
  branch is unsigned by rule. The forge signs the merge instead, see below.
- `validate-attestation` runs on every pull request as `validate-attestation / validate (pull_request)` and is not a
  required check on `main`: a change to the factory itself carries no attestation, so a required check would refuse
  it. Making it required is `branch_protection_ensure` with `enableStatusCheck` and that context, run from here,
  since fabrikk's token is refused on branch protection and gets no new scope.

## The forge signs its merges

A commit on a branch is unsigned, an agent's included; the signature is on the merge, where it attests the whole
branch (decision 036). A merge made with the forge's button is signed by the forge's instance key, an ed25519 SSH
key with the identity `git.dataverket.org <noreply@dataverket.org>`. `[repository.signing]` in
`artifacts/forgejo/recipe/values.yaml` signs merges and nothing else: initial commits, web and API edits and wiki
changes stay unsigned, since nobody reviewed them.

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAcfXj8LExrU6aA9kLpzMr9rJ3xZJzTgVIN2pqgix121
```

The forge serves the same line at `/api/v1/signing-key.ssh`. To verify a merge in a clone, put
`noreply@dataverket.org ssh-ed25519 AAAA...` in a file and name it in `gpg.ssh.allowedSignersFile`.

The private half is the Secret `forgejo-ssh-signing-key`, key `privateKey`, which the chart's `signing.ssh` values
name. It is the one Secret here that is not a cluster file: a person makes it from
`vaults/operator/osl1/forgejo-signing.enc.json`, and the chart's `configure-ssh-signing` init container installs it
at `/data/git/.ssh-signing/key` and derives `key.pub` on every start. Without the Secret the pod does not start, so a
rebuilt forge waits for a person: `docs/runbooks/forge-signing-key.md`. The key cannot be rotated.

Tested on Forgejo 15.0.11 on 2026-11-18: with the private half missing a merge fails and none is made unsigned;
with the public half missing the forge does not start; a private half readable by group or others is refused.
In use since 2026-11-20; the first merge the forge signed is `1ca7fa9` on this repository. The `health` workflow
compares the key the forge serves with the one above (`forge-signing-key`).

## The theme

Four ConfigMaps, `forgejo-theme-css`, `-img`, `-fonts` and `-locale`, rendered in the factory from the theme
repository `git.dataverket.org/dataverket/forgejo-theme` and Forgejo's own en-US locale, and delivered as the
artifact `platform/forgejo-theme-config` (`artifacts/forgejo-theme/README.md`, decision 028). `theme.yaml` is its
`OCIRepository` and Kustomization. `release.yaml` mounts the first three over Forgejo's `public/assets/{css,img,fonts}`
and the locale over `options/locale`. A theme change is a new pin in `artifacts/forgejo-theme/recipe/source.env`,
rendered and pushed; a Forgejo upgrade is the same render against the new chart, which `bin/artifact forgejo-theme --check` enforces.

CSS, images and fonts are served within a reconcile, since a mounted ConfigMap is synced into the running pod.
Forgejo loads locale strings at startup, so a copy change reaches visitors after the pod's next restart, which a
person does.

The site name in the page title and header is `APP_NAME` in `release.yaml`, not a locale string; the chart's default
is "Forgejo: Beyond coding. We forge."

All four theme volumes are `optional`. A rebuilt cluster starts with an empty zot, so the forge starts on its
built-in assets and copy, and takes the theme once `bin/artifact forgejo-theme --push` has run again, the locale
after one restart.

## The actions mirror

`actions-mirror.yaml` is two pieces.

**The Job `actions-mirror-bootstrap`** runs once per cluster: it makes the bot user `actions-mirror` through the
`forgejo` CLI in the forgejo pod, a token for it, written straight into Secret `actions-mirror-token` and nowhere
else, and the org `actions` with the bot as owner, through the API with that token, since Forgejo has no CLI for
orgs. The token carries `write:organization`, `write:repository` and `read:organization`. A rerun while the Secret
exists is a no-op, so Flux may recreate the Job; the force annotation lets it replace an immutable Job on change.
The Role allows `exec` on the namespace's pods, since `exec` cannot be limited to one pod by name. The Job is
applied with the release, so it waits for the forge to answer. The bot's password is random and kept by nobody.

A lost Secret while the token lives is a state a person resolves, since a second token of the same name is
refused, the CLI has no command to delete one, and the API deletes a token only as its user under basic
authentication, which `ENABLE_BASIC_AUTHENTICATION=false` turns off here. It happened on 2026-11-08, when the
namespace was garbage-collected and the database came back from the archive with the token in it. Delete the row
in the database through the CNPG plugin, remove the failed Job and let Flux recreate it; the Kustomization is not
`Ready` until the Job succeeds:

```sh
kubectl cnpg psql forgejo-postgres -n forgejo --context dataverket-prod-admin -- -d forgejo \
  -c "SELECT id, uid, name, scope FROM access_token WHERE name = 'actions-mirror';" \
  -c "DELETE FROM access_token WHERE name = 'actions-mirror' AND uid = (SELECT id FROM \"user\" WHERE lower_name = 'actions-mirror');"
kubectl --context dataverket-prod-admin -n forgejo delete job actions-mirror-bootstrap --ignore-not-found
swamp behavior run dataverket-prod-kustomizations-admin reconcile --arg name=forgejo
```

**The CronJob `actions-mirror`** runs daily and keeps the org a frozen copy of `code.forgejo.org/actions`,
promoted after a quarantine (decision 023). No mirror has a sync interval of its own. A repository is created here,
or synced, only when the source's newest change is `QUARANTINE_DAYS` old, read from the source repository's
`updated_at`, which moves on a push or a tag and not on the source's own mirror syncs; a sync takes every ref at
once. Nothing is deleted. The org's name, description, avatar and website follow the source org on every run; the
avatar is a few kilobytes, sent whole, and the forge keeps one copy. The log names what was promoted, with the date
of the change it carries, and what still waits; a failed Job is the signal. A person promotes early by running the
Job with `QUARANTINE_DAYS=0`. The forge's "never" timestamp, year 1, counts as long ago.

Both pods run curl's image pinned by digest as its unprivileged user; jq and kubectl are release binaries fetched
by pinned version and verified by sha256, so neither needs root or a package manager.

## What needs a login

Anyone can read the latest code, files at a branch or tag, raw files, issues and pull requests, use the API, and clone
over HTTPS. The pages that run git over history need a login: blame, commits and commit lists, compare, the branch
feeds, the graph, activity, code search, and files at a commit. A scraper overloaded the forge through them on
2026-12-15.

`artifacts/forgejo/history-login.yaml` does this in Envoy, before the forge. A request without a session cookie is
redirected to the login and never reaches the forge. With one, Envoy first asks the forge whether the session is signed
in. After that login a person lands on their notifications or the front page, not on the page they asked for.
