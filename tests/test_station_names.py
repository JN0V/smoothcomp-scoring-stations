"""build.py on the names of the stations: a name Windows cannot give a PC (more than
15 characters, a character other than a letter, a digit or a hyphen, digits only),
in roles.csv or in --forced-name, stops the build on one line before anything is
written; a name that fits builds as today."""
import json

import pytest

ROLES_HEADER = 'name;label;launch;wifi\n'
SPARE = 'SPARE-1;Spare station 1;none;*\n'


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, (built.returncode, built.stdout, built.stderr)
    return lines[0]


def nothing_written(built, tmp_path):
    """Neither the answer file nor the secrets file (nor its folder) was written."""
    assert not built.written
    assert not (tmp_path / 'config').exists(), list((tmp_path / 'config').rglob('*'))
    assert built.returncode != 0


def test_too_long_name_stops_the_build(build, profile, tmp_path):
    # Too long.
    # Given a roles.csv whose line 2 names a station SANDA1-SIDE-JUDGE-1
    # When I run build.py
    # Then it stops on one line naming roles.csv, line 2 and that name, and writes
    #   neither an answer file nor a secrets file.
    # Clauses:
    #   - roles.csv right in its form, line 2 the 19-character name, the rest of
    #     its names right; stations.csv the example's (no laptop): profile.write
    #   - one line, no traceback: the_one_line
    #   - names roles.csv, the profile's one: '<profile>/roles.csv:' in line
    #   - line 2 and that name together: 'line 2 "SANDA1-SIDE-JUDGE-1"' in line
    #   - no answer file, no secrets file, exit not 0: nothing_written
    # Cheapest wrong change: refusing the name after read_secrets; the secrets
    # folder then exists and nothing_written fails.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-SIDE-JUDGE-1;Sanda mat 1 Side Judge 1;browser;Venue-Sanda1\n'
                  + SPARE)

    built = build()

    line = the_one_line(built)
    assert f'{profile.folder / "roles.csv"}:' in line, line
    assert 'line 2 "SANDA1-SIDE-JUDGE-1"' in line, line
    nothing_written(built, tmp_path)


def test_name_with_a_space_stops_the_build(build, profile, tmp_path):
    # A space.
    # Given a station named MAT 1 HEAD (line 2 of roles.csv)
    # When I run build.py
    # Then it stops the same way: one line naming roles.csv, line 2 and that name,
    #   and neither an answer file nor a secrets file written.
    # Clauses:
    #   - the name is 10 characters, so only its spaces are wrong: profile.write
    #   - one line, no traceback: the_one_line
    #   - names roles.csv: '<profile>/roles.csv:' in line
    #   - line 2 and the name whole, spaces kept: 'line 2 "MAT 1 HEAD"' in line
    #   - nothing written, exit not 0: nothing_written
    # Cheapest wrong change: checking the length alone; this name then builds.
    profile.write('roles.csv', ROLES_HEADER
                  + 'MAT 1 HEAD;Mat 1 Head Judge;scoreboard;Venue-Sanda1\n'
                  + SPARE)

    built = build()

    line = the_one_line(built)
    assert f'{profile.folder / "roles.csv"}:' in line, line
    assert 'line 2 "MAT 1 HEAD"' in line, line
    nothing_written(built, tmp_path)


def test_several_wrong_names_on_one_line(build, profile, tmp_path):
    # Several at once.
    # Given SANDA1-SIDE-JUDGE-1 on line 2 and MAT 1 HEAD on line 3 of roles.csv
    # When I run build.py
    # Then the one line names both, each with its line number.
    # Clauses:
    #   - both names, lines 2 and 3, a right name after them: profile.write
    #   - one line, no traceback: the_one_line
    #   - names roles.csv: in line
    #   - the first with its line: 'line 2 "SANDA1-SIDE-JUDGE-1"' in line
    #   - the second with its line: 'line 3 "MAT 1 HEAD"' in line
    #   - nothing written: nothing_written
    # Cheapest wrong change: stopping on the first wrong name; the line 3
    # assertion fails.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-SIDE-JUDGE-1;Sanda mat 1 Side Judge 1;browser;Venue-Sanda1\n'
                  + 'MAT 1 HEAD;Mat 1 Head Judge;scoreboard;Venue-Sanda1\n'
                  + SPARE)

    built = build()

    line = the_one_line(built)
    assert f'{profile.folder / "roles.csv"}:' in line, line
    assert 'line 2 "SANDA1-SIDE-JUDGE-1"' in line, line
    assert 'line 3 "MAT 1 HEAD"' in line, line
    nothing_written(built, tmp_path)


def test_digits_only_name_stops_the_build(build, profile, tmp_path):
    # Digits only.
    # Given a station named 12345 (line 2 of roles.csv)
    # When I run build.py
    # Then it stops the same way.
    # Clauses:
    #   - 12345 fits the length and the characters, only digits-only is
    #     wrong: profile.write
    #   - one line, no traceback: the_one_line
    #   - names roles.csv, line 2 and the name: in line
    #   - nothing written: nothing_written
    # Cheapest wrong change: a length and character check alone; 12345 builds.
    profile.write('roles.csv', ROLES_HEADER
                  + '12345;Station 12345;browser;Venue-Sanda1\n'
                  + SPARE)

    built = build()

    line = the_one_line(built)
    assert f'{profile.folder / "roles.csv"}:' in line, line
    assert 'line 2 "12345"' in line, line
    nothing_written(built, tmp_path)


def test_wrong_forced_name_stops_the_build(build, profile, tmp_path):
    # Forced name.
    # Given the example profile
    # When I run build.py --forced-name "JUDGE TABLE NUMBER 1"
    # Then it stops on one line naming --forced-name and that name, and writes
    #   nothing.
    # Clauses:
    #   - the example profile untouched, so only the forced name is wrong
    #   - one line, no traceback: the_one_line
    #   - --forced-name and the name together:
    #     '--forced-name "JUDGE TABLE NUMBER 1"' in line
    #   - nothing written, secrets included: nothing_written
    # Cheapest wrong change: checking roles.csv alone; the forced name builds.
    built = build('--forced-name', 'JUDGE TABLE NUMBER 1')

    line = the_one_line(built)
    assert '--forced-name "JUDGE TABLE NUMBER 1"' in line, line
    nothing_written(built, tmp_path)


@pytest.mark.parametrize('args, forced', [((), ''), (('--forced-name', 'SPARE-1'), 'SPARE-1')])
def test_names_that_fit_build(build, profile, args, forced):
    # Names that fit.
    # Given the example profile, with or without --forced-name SPARE-1, and a
    #   station named SANDA10-SIDE-J1 (15 characters)
    # When I run build.py
    # Then the answer file is written as today.
    # Clauses:
    #   - the example's roles.csv with SANDA10-SIDE-J1 added, 15 characters,
    #     the bound itself: profile.write
    #   - with and without the forced name: the two rows
    #   - the answer file written, exit 0: built.written, returncode
    #   - the forced name carried as today: config.json forced_name
    #   - roles.csv embedded as written: embedded('roles.csv')
    # Guard, kept as today: fails if the check refuses 15 characters, hyphens,
    # digits within a name, or a right forced name.
    roles = (profile.folder / 'roles.csv').read_text(encoding='utf-8')
    roles += 'SANDA10-SIDE-J1;Sanda mat 10 Side Judge 1;browser;Venue-Sanda10\n'
    profile.write('roles.csv', roles)

    built = build(*args)

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr
    assert json.loads(built.embedded('config.json'))['forced_name'] == forced
    assert built.embedded('roles.csv') == roles
