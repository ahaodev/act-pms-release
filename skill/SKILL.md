---
name: pms-release
description: Publish a build artifact and its Markdown changelog to a PMS release server. Use whenever the user wants to release, upload, ship, or publish a build to PMS (apk, aab, ipa, zip, tar, binary), asks about ACCESS_TOKEN or RELEASE_URL for a release, or reports a failed PMS upload from pms-releaser.sh or pms-publish.sh. Also use it for 发布、上传制品、发版 to PMS. Run the release scripts instead of hand-writing curl.
compatibility: bash 3.2+, git, curl 7.76+ for --fail-with-body, and jq or python3.
---

# PMS Release

One artifact, one version, uploaded once with the notes that belong to it. This
skill covers the release step only: it does not build the artifact and does not
invent release notes.

`release.sh` wraps the repository's `pms-releaser.sh`, so behavior stays identical
to a manual release and notes follow the documented order: a `## [1.2.3]` /
`## v1.2.3` section of `CHANGELOG.md`, then Git commits since the previous tag.
Pass `--notes` to use a file verbatim.

## Rules that matter

**The upload is one non-idempotent POST.** A retry after a timeout can create a
duplicate release for the same version. Never loop on failure; read the status, fix
the cause, and confirm in PMS before resending. The publisher already refuses to
retry internally.

**Secrets stay in the environment.** `ACCESS_TOKEN` and `RELEASE_URL` are read from
env only — never pass the token as an argument, echo it, or write it into a file.
Redact it when showing commands.

**Look before publishing.** `--check` and `--dry-run` upload nothing. Show the user
the preflight block, especially the notes preview and endpoint, and publish only
after they agree. A release is visible to others the moment it lands.

**The version is the tag name.** `v1.2.3`, not `refs/tags/v1.2.3`, and not `1.2.3`
when the tag carries the `v`. Notes lookup and previous-tag detection both key off
tags, so a mismatched string quietly changes the notes.

## Commands

Paths below are relative to this skill directory; run them from the repository root
so `CHANGELOG.md` and Git history resolve correctly.

```bash
export ACCESS_TOKEN='…'                 # from the user's secret store
export RELEASE_URL='https://pms.example.com/access/release'

# 1. Validate and preview the notes. Nothing is uploaded.
bash skill/scripts/release.sh --file ./app-release.apk --version v1.2.3 \
  --project my-project --package my-package --check

# 2. Show the exact upload command with the token redacted.
bash skill/scripts/release.sh --file ./app-release.apk --version v1.2.3 \
  --project my-project --package my-package --dry-run

# 3. Publish. --yes skips the prompt when stdin is not a terminal.
bash skill/scripts/release.sh --file ./app-release.apk --version v1.2.3 \
  --project my-project --package my-package --yes
```

The output is a preflight block (artifact, endpoint, notes source and preview, Git
state), the upload, then the server's JSON response. Report that response as-is; do
not invent a release URL or ID the server did not return.

## Inputs

| Input | Flag | Notes |
|---|---|---|
| Artifact | `--file` | Must exist and be non-empty; uploaded as-is |
| Version | `--version` | Tag name, e.g. `v1.2.3` |
| Project / package | `--project`, `--package` | PMS names, case-sensitive |
| Changelog | `--notes` | Optional; whole file, uploaded verbatim |
| Display name | `--artifact-name` | Defaults to the filename |
| Platform | `--os`, `--arch` | Defaults `android` / `universal` |
| Credentials | env `ACCESS_TOKEN`, `RELEASE_URL` | `--url` overrides the endpoint |

If the user has no changelog file or version tag yet, ask rather than inventing
notes; a release with wrong notes is worse than a delayed one.

## What the server must return

Success means: curl exit 0, HTTP 2xx, a non-HTML `Content-Type`, and exactly one
JSON value. Anything else is a failure and is reported with the response body.

| Symptom | Meaning | Next step |
|---|---|---|
| HTML body, `text/html` | `RELEASE_URL` is the web UI, not the API | Use the `.../access/release` endpoint |
| 401 / 403 | Token missing, wrong, or expired | Re-issue the token |
| 404 | Endpoint path or project/package wrong | Check the names and endpoint |
| 5xx, or HTTP `000` | Server or network failure | Diagnose before resending |
| `Invalid JSON response` | Empty, multiple, or non-JSON values | Wrong endpoint or a proxy |

The publisher sends `access_token` in the `x-access-token` header, multipart fields
`file`, `version`, `project_name`, `package_name`, `artifact`, `os`, `arch`,
`changelog`, plus `drone_tag`, `drone_commit`, `drone_branch` filled from GitHub
variables for server compatibility. Do not rename those fields.

## Finding the scripts

`release.sh` uses the repository's own scripts: `$PMS_RELEASER_HOME`, then the
current repository, then the checkout this skill lives in. It needs
`pms-releaser.sh`, `resolve-changelog.sh`, and `pms-publish.sh`. If preflight says
the scripts are missing, set `PMS_RELEASER_HOME` to a pms-releaser checkout.

## Files

```
SKILL.md
scripts/release.sh      release flow with --check, --dry-run, confirmation
scripts/preflight.sh    validation and notes preview only
scripts/lib.sh          toolchain lookup and output helpers
```
