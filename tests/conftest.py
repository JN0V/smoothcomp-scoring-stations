"""Shared by the tests in tests/: a profile to edit and a way to run build.py.

build.py is run as a person runs it, as a command. Its secrets and its cache go
to folders under pytest's tmp_path, never to the real home.
"""
import base64
import json
import shutil
import subprocess
import sys
import xml.dom.minidom
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent


class Profile:
    """A copy of profiles/example that a test may change before building."""

    def __init__(self, folder):
        self.folder = folder

    def set(self, **values):
        path = self.folder / 'profile.json'
        data = json.loads(path.read_text(encoding='utf-8'))
        data.update(values)
        path.write_text(json.dumps(data, indent=2), encoding='utf-8')
        return self

    def write(self, name, text):
        (self.folder / name).write_text(text, encoding='utf-8')
        return self


class Built:
    """What one run of build.py gave: exit status, output, and the answer file if written."""

    def __init__(self, process, output):
        self.returncode = process.returncode
        self.stdout = process.stdout
        self.stderr = process.stderr
        self.output = output

    @property
    def written(self):
        return self.output.exists()

    def document(self):
        return xml.dom.minidom.parseString(self.output.read_bytes())

    def embedded(self, name):
        """Text of a file embedded in the answer file, such as config.json."""
        for node in self.document().getElementsByTagName('File'):
            if node.getAttribute('name') == name:
                return base64.b64decode(node.firstChild.data).decode('utf-8')
        raise AssertionError(f'{name} is not embedded in the answer file')


@pytest.fixture
def profile(tmp_path):
    folder = tmp_path / 'profile'
    shutil.copytree(ROOT / 'profiles' / 'example', folder)
    return Profile(folder)


@pytest.fixture
def build(tmp_path, profile):
    def run(*args):
        output = tmp_path / 'out' / 'autounattend.xml'
        env = {
            'PATH': '/usr/bin:/bin',
            'HOME': str(tmp_path / 'home'),
            'XDG_CONFIG_HOME': str(tmp_path / 'config'),
            'XDG_CACHE_HOME': str(tmp_path / 'cache'),
        }
        process = subprocess.run(
            [sys.executable, str(ROOT / 'build.py'), '--profile', str(profile.folder),
             '--output', str(output), *args],
            env=env, capture_output=True, text=True, timeout=60)
        return Built(process, output)
    return run
