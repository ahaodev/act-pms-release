"""Compatibility checks for the publisher entrypoint and action wiring."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BASH = os.environ.get('TEST_BASH', '/bin/bash')


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='pms-integration-')
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.scripts = self.base / 'scripts'
        self.scripts.mkdir()
        (self.scripts / 'pms-releaser.sh').write_bytes((ROOT / 'scripts/pms-releaser.sh').read_bytes())
        self.env = dict(os.environ, CAPTURE=str(self.base / 'captured'))
        for key in list(self.env):
            if key.startswith(('GIT_', 'GITHUB_')):
                self.env.pop(key)
        (self.scripts / 'pms-publish.sh').write_text('''#!/bin/bash
printf '%s\\n' "$@" > "$CAPTURE"
cat "$5" > "$CAPTURE.notes"
exit "${PUBLISH_EXIT:-0}"
''')

    def run_wrapper(self, *extra):
        return subprocess.run([BASH, str(self.scripts / 'pms-releaser.sh'),
                               'app.apk', 'v1', 'project', 'package', *extra],
                              cwd=self.base, env=self.env, capture_output=True, text=True)

    def test_existing_notes_forwarded_in_publisher_order(self):
        notes = self.base / 'existing.md'
        notes.write_text('Provided notes')
        result = self.run_wrapper(str(notes), 'MyApp', 'linux', 'arm64')
        self.assertEqual(result.returncode, 0, result.stderr)
        args = Path(self.env['CAPTURE']).read_text().splitlines()
        self.assertEqual(args[:5], ['app.apk', 'v1', 'project', 'package', str(notes)])
        self.assertEqual(args[5:], ['MyApp', 'linux', 'arm64'])
        self.assertEqual(notes.read_text(), 'Provided notes')
        self.assertEqual(Path(self.env['CAPTURE'] + '.notes').read_text(), 'Provided notes')

    def test_publisher_failure_propagates(self):
        self.env['PUBLISH_EXIT'] = '9'
        notes = self.base / 'existing.md'
        notes.write_text('Provided notes')
        result = self.run_wrapper(str(notes))
        self.assertEqual(result.returncode, 9)

    def test_action_requires_changelog_file_in_publisher_position(self):
        action = (ROOT / 'action.yml').read_text()
        changelog = action.split('  changelog_file:\n', 1)[1].split('\n  access_token:', 1)[0]
        self.assertIn('required: true', changelog)

        args = action.split('  args:\n', 1)[1].split('  env:\n', 1)[0]
        order = ['file_path', 'version', 'project_name', 'package_name',
                 'changelog_file', 'artifact_name', 'os', 'arch']
        positions = [args.index('${{ inputs.' + name + ' }}') for name in order]
        self.assertEqual(positions, sorted(positions))

    def test_docker_action_passes_github_compatible_context(self):
        action = (ROOT / 'action.yml').read_text()
        self.assertIn('PMS_ACTION_REF: ${{ inputs.ref }}', action)
        self.assertIn('PMS_ACTION_REF_NAME: ${{ inputs.ref_name }}', action)
        self.assertIn('PMS_ACTION_SHA: ${{ inputs.sha }}', action)
        # Forgejo rejects github context in Docker action runs.env; inputs are portable.
        runs = action.split('runs:\n', 1)[1]
        self.assertNotIn('${{ github.', runs)

    def test_installed_command_alias_finds_sibling_scripts(self):
        alias = self.scripts / 'pms-releaser'
        alias.symlink_to(self.scripts / 'pms-releaser.sh')
        notes = self.base / 'existing.md'
        notes.write_text('Provided notes')
        result = subprocess.run([BASH, str(alias), 'app.apk', 'v1', 'project', 'package', str(notes)],
                                cwd=self.base, env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(Path(self.env['CAPTURE'] + '.notes').read_text(), 'Provided notes')


if __name__ == '__main__':
    unittest.main()
