# Repository instructions

PMS Releaser uploads release artifacts and existing Markdown changelogs to PMS. Changelog extraction and Git collection live in the separate `ahaodev/changelog-action` repository. Usage, parameters, and defaults are documented in [README.md](../README.md); keep those and `action.yml` consistent with the scripts.

## Files

- `scripts/pms-publish.sh`: upload an artifact and existing notes; no Git calls.
- `scripts/pms-releaser.sh`: compatibility wrapper that forwards the same arguments to `pms-publish.sh`.
- `action.yml`: Docker Action wrapper; positional arguments follow the README signature and GitHub context values are passed explicitly for compatible runners.
- `Dockerfile`: upload runtime dependencies; runs as root for CI workspace access.
- `tests/test_pms_publish.py`: real HTTP uploads without Git; `test_integration.py`: wrapper and Action wiring.
- `.github/workflows/test.yml`: reusable Linux/macOS tests and Linux container checks.
- Tag workflows wait for tests: `github-release.yml` publishes notes and source to GitHub, `docker-publish.yml` publishes GHCR, `release.yml` optionally publishes to PMS when project/package variables exist. Both release workflows obtain notes from `ahaodev/changelog-action`.

## Behavior to preserve

- Support Bash 3.2; use indexed arrays rather than associative arrays.
- Use `--form-string` for text fields and curl-level quoting for file paths.
- Send credentials in `x-access-token`; never hardcode secrets.
- Require HTTP 2xx, a non-HTML response, and exactly one JSON value. Do not retry the POST; the upload timeout is 600 seconds.
- Keep API fields `drone_tag`, `drone_commit`, `drone_branch` populated from GitHub-compatible Actions context variables for server compatibility. Do not restore Drone integration.
- Keep changelog collection out of this repository; require callers to provide `changelog_file`.

## Validation

```bash
for script in scripts/*.sh; do bash -n "$script"; done
python3 -m unittest discover -s tests -v
docker build -t pms-releaser:test .
```

Tests require curl and Python 3; install jq to exercise both JSON backends. For script execution, either jq or Python 3 is sufficient. Docker includes the runtime dependencies.
