"""build.py keeps building what it built before the check of blanks around a name:
a roles.csv row a spreadsheet cleared into blanks only names no station, and a name
with a blank inside a stations.csv comment is not read."""


def test_role_row_of_blanks_only_builds(build, profile):
    profile.write('roles.csv', 'name;label;launch;wifi\n ; ;\t; \nSANDA1-H;Sanda mat 1 Head;scoreboard;*\n')
    profile.write('stations.csv', 'serial_number;name\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written, built.stderr


def test_blank_name_in_a_station_comment_builds(build, profile):
    profile.write('roles.csv', 'name;label;launch;wifi\nSANDA1-H;Sanda mat 1 Head;scoreboard;*\n')
    profile.write('stations.csv', 'serial_number;name\n  # 5CD0000000;SANDA1-H \n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written, built.stderr


def test_blank_name_message_says_why(build, profile):
    profile.write('roles.csv', 'name;label;launch;wifi\nSANDA1-H ;Sanda mat 1 Head;scoreboard;*\n')

    built = build()

    assert not built.written
    assert 'line 2 "SANDA1-H "' in built.stderr, built.stderr
    assert 'blank before or after' in built.stderr, built.stderr
