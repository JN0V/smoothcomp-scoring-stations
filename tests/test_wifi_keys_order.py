"""The Wi-Fi key warning comes after the build's summary also when both outputs go to one file,
as with `./build.py ... 2>&1 | tee log`: the README says the build ends with that line."""
import subprocess
import sys

from conftest import ROOT


def test_warning_follows_the_summary_in_one_merged_output(profile, tmp_path):
    profile.write('roles.csv', 'name;label;launch;wifi\nSANDA1-H;Sanda head;scoreboard;Venue-Sanda1\n')
    secrets = tmp_path / 'config' / 'smoothcomp-scoring-stations' / 'profile.secrets.env'
    secrets.parent.mkdir(parents=True)
    secrets.write_text('ADMIN_PASSWORD=Abcde-12345-Fghij-67890\n', encoding='utf-8')
    env = {
        'PATH': '/usr/bin:/bin',
        'HOME': str(tmp_path / 'home'),
        'XDG_CONFIG_HOME': str(tmp_path / 'config'),
        'XDG_CACHE_HOME': str(tmp_path / 'cache'),
    }
    process = subprocess.run(
        [sys.executable, str(ROOT / 'build.py'), '--profile', str(profile.folder),
         '--output', str(tmp_path / 'out' / 'autounattend.xml')],
        cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    lines = process.stdout.splitlines()
    assert process.returncode == 0, process.stdout
    assert lines[-1].startswith('Warning:'), process.stdout
    assert any(line.startswith('Answer file written:') for line in lines[:-1]), process.stdout
