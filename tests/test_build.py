"""build.py on the example profile: the answer file it writes."""
import json


def test_example_profile_builds_a_well_formed_answer_file(build):
    built = build()

    assert built.returncode == 0, built.stderr
    assert 'Answer file written' in built.stdout
    assert built.document().documentElement.tagName == 'unattend'


def test_forced_name_reaches_the_station_config(build):
    built = build('--forced-name', 'SPARE-1')

    assert built.returncode == 0, built.stderr
    config = json.loads(built.embedded('config.json'))
    assert config['forced_name'] == 'SPARE-1'
    assert config['organization'] == 'Example Federation'


def test_roles_are_embedded_as_written_in_the_profile(build, profile):
    built = build()

    assert built.returncode == 0, built.stderr
    assert built.embedded('roles.csv') == (profile.folder / 'roles.csv').read_text(encoding='utf-8')


def test_edition_home_selects_the_home_key(build):
    built = build('--edition', 'home')

    assert built.returncode == 0, built.stderr
    assert 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7' in built.output.read_text(encoding='utf-8')


def test_a_missing_profile_value_is_named(build, profile):
    profile.set(timezone='')

    built = build()

    assert built.returncode != 0
    assert 'profile.json is missing: timezone' in built.stderr
    assert not built.written


def test_a_missing_stations_csv_is_named_before_any_secrets_file(build, profile, tmp_path):
    (profile.folder / 'stations.csv').unlink()

    built = build()

    assert built.returncode != 0
    assert 'Traceback' not in built.stderr, built.stderr
    assert built.stderr.strip().endswith('stations.csv is missing'), built.stderr
    assert not (tmp_path / 'config').exists()
    assert not built.written
