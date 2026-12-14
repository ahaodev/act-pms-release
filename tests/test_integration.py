"""Composite Action wiring checks for the PMS publisher."""
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
ACTION = ROOT / 'action.yml'
BASH = os.environ.get('TEST_BASH', '/bin/bash')


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='pms-integration-')
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.notes = self.base / 'existing.md'
        self.notes.write_text('Provided notes')
        self.capture = self.base / 'captured'
        self.publisher = self.base / 'pms-publish.sh'
        self.publisher.write_text('''#!/bin/bash
printf '%s\\n' "$@" > "$CAPTURE"
cat "$5" > "$CAPTURE.notes"
exit "${PUBLISH_EXIT:-0}"
''')
        self.env = os.environ.copy()
        for key in list(self.env):
            if key.startswith(('GIT_', 'GITHUB_')):
                self.env.pop(key)
        self.env.update({
            'CAPTURE': str(self.capture),
            'PUBLISHER': str(self.publisher),
            'FILE_PATH': 'app.apk',
            'VERSION': 'v1',
            'PROJECT_NAME': 'project',
            'PACKAGE_NAME': 'package',
            'CHANGELOG_FILE': str(self.notes),
            'ARTIFACT_NAME': 'MyApp',
            'TARGET_OS': 'linux',
            'TARGET_ARCH': 'arm64',
        })

    def action_run_command(self):
        action = ACTION.read_text()
        return textwrap.dedent(action.split('      run: |\n', 1)[1])

    def run_action_step(self, **overrides):
        env = dict(self.env, **overrides)
        return subprocess.run([BASH, '-c', self.action_run_command()],
                              cwd=self.base, env=env, capture_output=True, text=True)

    def test_action_is_composite_shell(self):
        action = ACTION.read_text()
        self.assertIn("using: 'composite'", action)
        self.assertIn('shell: bash', action)
        self.assertIn('PUBLISHER: ${{ github.action_path }}/scripts/pms-publish.sh', action)

    def test_action_requires_changelog_and_maps_all_inputs(self):
        action = ACTION.read_text()
        changelog = action.split('  changelog_file:\n', 1)[1].split('\n  access_token:', 1)[0]
        self.assertIn('required: true', changelog)
        for name in ('file_path', 'version', 'project_name', 'package_name',
                     'changelog_file', 'artifact_name', 'os', 'arch',
                     'access_token', 'release_url', 'ref', 'ref_name', 'sha'):
            self.assertIn('${{ inputs.' + name + ' }}', action)

    def test_action_forwards_inputs_in_publisher_order(self):
        result = self.run_action_step()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.capture.read_text().splitlines(),
            ['app.apk', 'v1', 'project', 'package', str(self.notes),
             'MyApp', 'linux', 'arm64']
        )
        self.assertEqual(Path(str(self.capture) + '.notes').read_text(), 'Provided notes')

    def test_action_maps_github_compatible_context(self):
        action = ACTION.read_text()
        self.assertIn('PMS_ACTION_REF: ${{ inputs.ref }}', action)
        self.assertIn('PMS_ACTION_REF_NAME: ${{ inputs.ref_name }}', action)
        self.assertIn('PMS_ACTION_SHA: ${{ inputs.sha }}', action)

    def test_publisher_failure_propagates(self):
        result = self.run_action_step(PUBLISH_EXIT='9')
        self.assertEqual(result.returncode, 9)


if __name__ == '__main__':
    unittest.main()
