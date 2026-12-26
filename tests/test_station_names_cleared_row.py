"""build.py on a roles.csv holding a row a person cleared in a spreadsheet (only ';;;'):
it names no station, so the check of the computer names leaves it out, as before the check."""


def test_cleared_role_row_builds(build, profile):
    profile.write('roles.csv', 'name;label;launch;wifi\n;;;\nSANDA1-H;Sanda mat 1 Head;scoreboard;*\n')
    profile.write('stations.csv', 'serial_number;name\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr


def test_row_with_a_label_and_no_name_still_stops(build, profile):
    profile.write('roles.csv', 'name;label;launch;wifi\n;Sanda mat 1 Head;scoreboard;*\n'
                               'SANDA1-H;Sanda mat 1 Head;scoreboard;*\n')
    profile.write('stations.csv', 'serial_number;name\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert not built.written
    assert 'line 2 ""' in built.stderr, built.stderr
