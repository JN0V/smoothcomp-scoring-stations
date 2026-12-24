"""build.py on stations.csv and roles.csv: a name matching no station, or a list
written with commas, stops the build on one line before anything is written."""


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, (built.returncode, built.stdout, built.stderr)
    return lines[0]


def test_unknown_station_name_stops_the_build(build, profile):
    # Unknown station.
    # Given a stations.csv that gives a laptop the name SANDA-1H, absent from roles.csv
    # When I run build.py
    # Then one line names stations.csv and SANDA-1H, no answer file is written,
    #   and the exit status is not 0.
    # Clauses:
    #   - stations.csv in its right form (semicolons, its header) with one laptop
    #     named SANDA-1H, a name roles.csv lacks (it has SANDA1-H): profile.write
    #   - one line, no traceback: the_one_line
    #   - the line names stations.csv: 'stations.csv' in line
    #   - the line names the wrong name SANDA-1H: 'SANDA-1H' in line
    #   - no answer file: not built.written
    #   - exit status not 0: returncode != 0
    # Cheapest wrong change: stopping on any stations.csv with a laptop in it,
    # naming no station; fails the SANDA-1H assertion (and "Right list" goes red).
    profile.write('stations.csv', 'serial_number;name\n5CD1234ABC;SANDA-1H\n')

    built = build()

    line = the_one_line(built)
    assert 'stations.csv' in line, line
    assert 'SANDA-1H' in line, line
    assert not built.written
    assert built.returncode != 0


def test_stations_written_with_commas_stops_the_build(build, profile):
    # Commas.
    # Given a stations.csv written with commas
    # When I run build.py
    # Then one line names stations.csv and serial_number;name, no answer file is
    #   written, and the exit status is not 0.
    # Clauses:
    #   - stations.csv with commas in its header and its line, the name itself
    #     a right one (SANDA1-H): profile.write
    #   - one line, no traceback: the_one_line
    #   - names stations.csv: 'stations.csv' in line
    #   - names the expected header serial_number;name: in line
    #   - no answer file: not built.written
    #   - exit status not 0: returncode != 0
    # Cheapest wrong change: a message "stations.csv: bad header" without the
    # header to write; fails the serial_number;name assertion.
    profile.write('stations.csv', 'serial_number,name\n5CD1234ABC,SANDA1-H\n')

    built = build()

    line = the_one_line(built)
    assert 'stations.csv' in line, line
    assert 'serial_number;name' in line, line
    assert not built.written
    assert built.returncode != 0


def test_roles_written_with_commas_stops_the_build(build, profile):
    # Commas in the roles.
    # Given a roles.csv written with commas
    # When I run build.py
    # Then one line names roles.csv and name;label;launch;wifi, and no answer
    #   file is written.
    # Clauses:
    #   - roles.csv with commas in its header and lines; stations.csv the
    #     example's, listing no laptop, so only roles.csv is wrong: profile.write
    #   - one line, no traceback: the_one_line
    #   - names roles.csv: 'roles.csv' in line
    #   - names the expected header name;label;launch;wifi: in line
    #   - no answer file: not built.written
    # Cheapest wrong change: checking stations.csv's separator alone; roles.csv
    # with commas then builds, fails the line count and the not-written assertion.
    profile.write('roles.csv',
                  'name,label,launch,wifi\n'
                  'SANDA1-H,Sanda mat 1 Head Judge,scoreboard,Venue-Sanda1\n'
                  'SPARE-1,Spare station 1,none,*\n')

    built = build()

    line = the_one_line(built)
    assert 'roles.csv' in line, line
    assert 'name;label;launch;wifi' in line, line
    assert not built.written


def test_right_station_name_builds(build, profile):
    # Right list.
    # Given a stations.csv that gives a laptop the name SANDA1-H
    # When I run build.py
    # Then the answer file is written, as today.
    # Clauses:
    #   - SANDA1-H is a name of the example roles.csv: profile.write
    #   - the answer file is written: built.written
    #   - the build succeeds: returncode == 0
    # Guard: passes today; fails if the new check refuses a right name.
    profile.write('stations.csv', 'serial_number;name\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr


def test_example_stations_with_no_laptop_builds(build, profile):
    # Empty list.
    # Given the example stations.csv, which lists no laptop
    # When I run build.py
    # Then the answer file is written, as today.
    # Clauses:
    #   - the example's stations.csv as shipped, whatever its comment lines say:
    #     the profile fixture's copy, untouched
    #   - the answer file is written: built.written
    #   - the build succeeds: returncode == 0
    # Guard: passes today; fails if comment lines or a header-only list are refused.
    built = build()

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr
