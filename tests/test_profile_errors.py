"""build.py on a missing or broken profile: one line naming the file to fix, never a traceback."""
import re

import pytest

MISSING = re.compile(r'missing|not found|no such|does not exist|cannot find|can\'t find', re.I)


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, built.stderr
    return lines[0]


def test_no_such_profile_names_its_profile_json(build):
    # No such profile.
    # Given no folder `nope`
    # When I run build.py --profile nope
    # Then one line names nope/profile.json as missing, with no traceback,
    #   and the exit status is not zero.
    # Clauses:
    #   - folder nope does not exist: --profile nope given last (argparse keeps the
    #     last one), relative to a working folder that holds no `nope`
    #   - exit status not zero: returncode != 0
    #   - no traceback, one line: the_one_line
    #   - names nope/profile.json (not just profile.json): 'nope/profile.json' in line
    #   - says it is missing: MISSING matches the line
    # Cheapest wrong change: catching every exception and printing the exception
    # text; a FileNotFoundError text names the path, but fails without the
    # "missing"/"no such" wording only if reworded, and fails the one-line check
    # only if it prints more than one line.
    built = build('--profile', 'nope')

    assert built.returncode != 0
    line = the_one_line(built)
    assert 'nope/profile.json' in line, line
    assert MISSING.search(line), line


def test_missing_roles_csv_is_named(build, profile):
    # Missing roles.
    # Given a profile without roles.csv
    # When I run build.py on it
    # Then one line names roles.csv as missing, with no traceback.
    # Clauses:
    #   - profile otherwise valid, roles.csv removed: unlink in the example copy
    #   - no traceback, one line: the_one_line
    #   - names roles.csv: 'roles.csv' in line
    #   - says it is missing: MISSING matches the line
    #   - it stops: returncode != 0
    # Cheapest wrong change: skipping a missing roles.csv silently, which exits 0
    # with no error line and fails the line count.
    (profile.folder / 'roles.csv').unlink()

    built = build()

    line = the_one_line(built)
    assert 'roles.csv' in line, line
    assert MISSING.search(line), line
    assert built.returncode != 0


def test_broken_profile_json_names_the_file_and_line(build, profile):
    # Broken JSON.
    # Given a profile.json holding {"organization": "x",}
    # When I run build.py
    # Then one line names profile.json and the line of the mistake, with no traceback.
    # Clauses:
    #   - profile.json holds exactly that text: profile.write
    #   - no traceback, one line: the_one_line
    #   - names profile.json: 'profile.json' in line
    #   - names the line of the mistake (line 1): "line 1" or "profile.json:1"
    #   - it stops: returncode != 0
    # Cheapest wrong change: printing "profile.json is not valid JSON" with no
    # position, which fails the line-number assertion.
    profile.write('profile.json', '{"organization": "x",}')

    built = build()

    line = the_one_line(built)
    assert 'profile.json' in line, line
    assert re.search(r'line\s*1\b|profile\.json:1\b', line, re.I), line
    assert built.returncode != 0


def _no_profile(profile):
    return ('--profile', 'nope')


def _no_roles(profile):
    (profile.folder / 'roles.csv').unlink()
    return ()


def _broken_json(profile):
    profile.write('profile.json', '{"organization": "x",}')
    return ()


@pytest.mark.parametrize('given', [_no_profile, _no_roles, _broken_json],
                         ids=['no_such_profile', 'missing_roles', 'broken_json'])
def test_no_answer_file_is_left_behind(build, profile, given):
    # No file left behind.
    # Given any of the three (no folder nope, no roles.csv, broken profile.json)
    # When build.py stops
    # Then no answer file is written.
    # Clauses:
    #   - each of the three: one parametrised row each, set up as in the tests above
    #   - build.py stops: returncode != 0
    #   - no answer file: nothing at the --output path
    # Guard: the base already stops before writing, by a traceback; this keeps it so
    # once the error is caught and reported.
    args = given(profile)

    built = build(*args)

    assert built.returncode != 0
    assert not built.written
