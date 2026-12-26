"""build.py on a blank before or after a station's name: a space, a tab or a
non-breaking space around a name in roles.csv or stations.csv stops the build on
one line naming the file, the line and the name, before anything is written, as
the station reads the name with its blank and would rename itself at every boot.
Clean names build as today."""
import re

import pytest

ROLES_HEADER = 'name;label;launch;wifi\n'
STATIONS_HEADER = 'serial_number;name\n'
SPARE = 'SPARE-1;Spare station 1;none;*\n'
# Lines between the header and the row, so the file's line number of the row
# differs from its position among the rows read: a blank line in roles.csv
# (row on line 3), a comment and a blank line in stations.csv (row on line 4).
ROLES_ABOVE = '\n'
STATIONS_ABOVE = '# a comment\n\n'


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


def names_line_and_name(line, number, name):
    """The line number and the name together, the name quoted as build.py quotes it,
    its blank shown as written or escaped (anything inside the quotes around it)."""
    assert re.search(rf'line {number} "[^"]*{re.escape(name)}[^"]*"', line), line


def test_space_after_a_role_name_stops_the_build(build, profile, tmp_path):
    # Space after a role's name.
    # Given SANDA1-H followed by a space on line 2 of roles.csv
    # When I run build.py
    # Then it stops, writes nothing, and names roles.csv, the line and the name.
    # Clauses:
    #   - the name is right but for its trailing space; stations.csv the
    #     example's (no laptop), so only roles.csv is wrong: profile.write
    #   - it stops on one line, no traceback: the_one_line
    #   - names roles.csv of this profile: its path in line
    #   - line 2 with the name: names_line_and_name
    #   - nothing written, secrets included, exit not 0: nothing_written
    # Cheapest wrong change: checking the name after strip(), as today; the
    # build then succeeds and the_one_line / nothing_written fail.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-H ;Sanda mat 1 Head;scoreboard;Venue-Sanda1\n'
                  + SPARE)

    built = build()

    line = the_one_line(built)
    assert str(profile.folder / 'roles.csv') in line, line
    names_line_and_name(line, 2, 'SANDA1-H')
    nothing_written(built, tmp_path)


def test_space_after_a_station_name_stops_the_build(build, profile, tmp_path):
    # Space after a station's name.
    # Given SANDA1-H in roles.csv and SANDA1-H followed by a space on line 4 of
    #   stations.csv, under a comment line and a blank line, as in the example
    # When I run build.py
    # Then it stops, writes nothing, and names stations.csv, the line and the name.
    # Clauses:
    #   - roles.csv clean, so only stations.csv is wrong: profile.write
    #   - it stops on one line, no traceback: the_one_line
    #   - names stations.csv, not roles.csv: its path in line
    #   - line 4, the file's line, not the row's position among the rows
    #     read (2), with the name: names_line_and_name
    #   - nothing written, exit not 0: nothing_written
    # Cheapest wrong change: checking roles.csv alone; stations.csv's name, once
    # stripped, matches roles.csv and the build succeeds. Or numbering the rows
    # after the comment and blank lines are taken out: line 2 is reported.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-H;Sanda mat 1 Head;scoreboard;Venue-Sanda1\n'
                  + SPARE)
    profile.write('stations.csv', STATIONS_HEADER + STATIONS_ABOVE
                  + '5CD1234ABC;SANDA1-H \n')

    built = build()

    line = the_one_line(built)
    assert str(profile.folder / 'stations.csv') in line, line
    names_line_and_name(line, 4, 'SANDA1-H')
    nothing_written(built, tmp_path)


@pytest.mark.parametrize('fname', ['roles.csv', 'stations.csv'])
@pytest.mark.parametrize('where', ['before', 'after'])
@pytest.mark.parametrize('blank', [' ', '\t', '\u00a0'], ids=['space', 'tab', 'nbsp'])
def test_blank_around_a_name_stops_the_build(build, profile, tmp_path, fname, where, blank):
    # Space before, tab, non-breaking space.
    # Given a space, a tab or a non-breaking space before or after SANDA1-H on
    #   line 3 of roles.csv (under a blank line) or on line 4 of stations.csv
    #   (under a comment line and a blank line)
    # When I run build.py
    # Then it stops the same way: one line naming that file, the line and the
    #   name, nothing written.
    # Clauses:
    #   - each blank, each side, each file: the parameters
    #   - the other file clean (roles.csv names SANDA1-H when stations.csv is
    #     the wrong one): profile.write
    #   - one line, no traceback: the_one_line
    #   - names the file holding the blank: its path in line
    #   - the file's line (3 or 4, not the row's position 2) with the name:
    #     names_line_and_name
    #   - nothing written: nothing_written
    # Cheapest wrong change: refusing a trailing ASCII space alone; a tab, a
    # non-breaking space or a leading blank then builds.
    name = blank + 'SANDA1-H' if where == 'before' else 'SANDA1-H' + blank
    if fname == 'roles.csv':
        profile.write('roles.csv', ROLES_HEADER + ROLES_ABOVE
                      + f'{name};Sanda mat 1 Head;scoreboard;Venue-Sanda1\n' + SPARE)
        number = 3
    else:
        profile.write('roles.csv', ROLES_HEADER
                      + 'SANDA1-H;Sanda mat 1 Head;scoreboard;Venue-Sanda1\n' + SPARE)
        profile.write('stations.csv', STATIONS_HEADER + STATIONS_ABOVE
                      + f'5CD1234ABC;{name}\n')
        number = 4

    built = build()

    line = the_one_line(built)
    assert str(profile.folder / fname) in line, line
    names_line_and_name(line, number, 'SANDA1-H')
    nothing_written(built, tmp_path)


def test_clean_example_names_build_as_today(build, profile):
    # Clean names, as today.
    # Given the example profile, its names without any blank
    # When I run build.py
    # Then it writes the same files as before: the answer file, with roles.csv
    #   and stations.csv embedded as written in the profile.
    # Clauses:
    #   - the example profile untouched: profile fixture
    #   - the answer file written, exit 0: built.written, returncode
    #   - both lists embedded byte for byte as written: embedded()
    # Guard, kept as today: fails if the new check refuses a clean name or the
    # comment lines of stations.csv, or rewrites the lists it embeds.
    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written, built.stderr
    for fname in ('roles.csv', 'stations.csv'):
        assert built.embedded(fname) == (profile.folder / fname).read_text(encoding='utf-8')
