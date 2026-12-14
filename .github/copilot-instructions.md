# Repository instructions

PMS Releaser is a composite shell Action that uploads release artifacts and existing Markdown changelogs to PMS. Changelog extraction and Git collection live in the separate `ahaodev/act-release-note` repository. Usage, parameters, and defaults are documented in [README.md](../README.md); keep those and `action.yml` consistent with the script.

## Files

- `scripts/pms-publish.sh`: upload an artifact and existing notes; no Git calls.
- `action.yml`: composite shell Action; forwards inputs to `scripts/pms-publish.sh` and maps GitHub-compatible context explicitly.
- `tests/test_pms_publish.py`: real HTTP uploads without Git; `tests/test_integration.py`: composite Action wiring.
- `.github/workflows/test.yml`: reusable Linux/macOS tests.
- Tag workflows wait for tests: `github-release.yml` publishes notes and source to GitHub, while `release.yml` optionally publishes to PMS when project/package variables exist. Both obtain notes from `ahaodev/act-release-note`.

## Behavior to preserve

- Support Bash 3.2.
- Use `--form-string` for text fields and curl-level quoting for file paths.
- Send credentials in `x-access-token`; never hardcode secrets.
- Require HTTP 2xx, a non-HTML response, and exactly one JSON value. Do not retry the POST; the upload timeout is 600 seconds.
- Keep API fields `drone_tag`, `drone_commit`, `drone_branch` populated from GitHub-compatible Actions context inputs for server compatibility. Do not restore Drone integration.
- Keep changelog collection out of this repository; require callers to provide `changelog_file`.

## Validation

```bash
for script in scripts/*.sh; do /bin/bash -n "$script"; done
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -v
```

Tests require curl and Python 3; install jq to exercise both JSON backends. For script execution, either jq or Python 3 is sufficient.
