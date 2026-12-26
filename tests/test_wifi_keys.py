"""build.py warns about each Wi-Fi network that roles.csv names and the secrets file has no key for.

The secrets file is written before the run, under the build's XDG_CONFIG_HOME, at the path
build.py reads for the profile folder "profile" and shows in its messages.
"""

ROLES_HEADER = 'name;label;launch;wifi\n'


def secrets_path(tmp_path):
    return tmp_path / 'config' / 'smoothcomp-scoring-stations' / 'profile.secrets.env'


def write_secrets(tmp_path, *wifi):
    path = secrets_path(tmp_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = ['ADMIN_PASSWORD=Abcde-12345-Fghij-67890'] + [f'WIFI={w}' for w in wifi]
    path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    return path


def warning_lines(built):
    return [line for line in built.stderr.splitlines() if line.startswith('Warning:')]


def warned_names(built, tmp_path):
    """The text of every Warning line, the secrets file's path taken out, so only names remain."""
    return '\n'.join(line.replace(str(secrets_path(tmp_path)), '') for line in warning_lines(built))


def test_a_name_typed_differently_is_warned_about(build, profile, tmp_path):
    # Given roles.csv naming Venue-Sanda1, and a secrets file holding WIFI=Venue-Sanda-1|sanda-key-1
    # When build.py runs
    # Then the answer file is written, the exit status is 0, and one line starting with
    #   Warning: names Venue-Sanda1 and the secrets file.
    # Clauses:
    #   the answer file written: built.written
    #   exit status 0: returncode == 0
    #   exactly one Warning line: len(lines) == 1
    #   it names Venue-Sanda1: the name in the line, path taken out
    #   it names the secrets file: its path, as build.py shows it, in the same line
    # Cheapest wrong change: a warning without the path, or on stdout; both fail here.
    profile.write('roles.csv', ROLES_HEADER + 'SANDA1-H;Sanda head;scoreboard;Venue-Sanda1\n')
    path = write_secrets(tmp_path, 'Venue-Sanda-1|sanda-key-1')

    built = build()

    lines = warning_lines(built)
    assert len(lines) == 1, built.stderr
    assert 'Venue-Sanda1' in lines[0].replace(str(path), ''), lines[0]
    assert str(path) in lines[0], lines[0]
    assert built.returncode == 0, built.stderr
    assert built.written


def test_every_network_with_its_key_gives_no_warning(build, profile, tmp_path):
    # Given a secrets file holding a WIFI= line for each network roles.csv names
    #   (the example roles: Venue-Sanda1, Venue-Taolu1, ORG-DISPLAY and *)
    # When build.py runs
    # Then no line starts with Warning:
    # Clauses:
    #   every network has its key: one WIFI= line for each name of the example roles.csv
    #   no Warning line: warning_lines is empty, on the error output and the output alike
    # Cheapest wrong change: a warning for every network; it fails here.
    write_secrets(tmp_path, 'Venue-Sanda1|sanda-key-1', 'Venue-Taolu1|taolu-key-1',
                  'ORG-DISPLAY|display-key-1')

    built = build()

    assert warning_lines(built) == [], built.stderr
    assert [l for l in built.stdout.splitlines() if l.startswith('Warning:')] == [], built.stdout
    assert built.returncode == 0, built.stderr


def test_a_network_of_four_stations_is_named_once(build, profile, tmp_path):
    # Given four stations naming Venue-Sanda1, and a secrets file without its key
    # When build.py runs
    # Then the warning names Venue-Sanda1 once
    # Clauses:
    #   four stations: four rows of roles.csv naming Venue-Sanda1
    #   without its key: the secrets file holds no WIFI= line
    #   named once: Venue-Sanda1 counted once in all Warning lines, path taken out
    # Cheapest wrong change: one name a row (four times); it fails here.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-H;Sanda head;scoreboard;Venue-Sanda1\n'
                  + 'SANDA1-S1;Sanda side 1;browser;Venue-Sanda1\n'
                  + 'SANDA1-S2;Sanda side 2;browser;Venue-Sanda1\n'
                  + 'SANDA1-S3;Sanda side 3;browser;Venue-Sanda1\n')
    write_secrets(tmp_path)

    built = build()

    assert warned_names(built, tmp_path).count('Venue-Sanda1') == 1, built.stderr
    assert built.returncode == 0, built.stderr


def test_several_networks_of_one_role_are_compared_one_by_one(build, profile, tmp_path):
    # Given a role whose wifi is "Venue-A, Venue-B", and a secrets file holding Venue-A only
    # When build.py runs
    # Then the warning names Venue-B, and not Venue-A
    # Clauses:
    #   names Venue-B: Venue-B in the Warning lines
    #   not Venue-A: Venue-A absent from them (path taken out)
    # Cheapest wrong change: the whole cell compared as one name; it names Venue-A and fails.
    profile.write('roles.csv', ROLES_HEADER + 'SANDA1-H;Sanda head;scoreboard;Venue-A, Venue-B\n')
    write_secrets(tmp_path, 'Venue-A|venue-a-key')

    built = build()

    names = warned_names(built, tmp_path)
    assert 'Venue-B' in names, built.stderr
    assert 'Venue-A' not in names, names
    assert built.returncode == 0, built.stderr


def test_all_networks_star_is_never_named(build, profile, tmp_path):
    # Given a role whose wifi is *, beside a role whose network Venue-Sanda1 has no key,
    #   so that a warning is printed
    # When build.py runs
    # Then * is never named
    # Clauses:
    #   a warning is printed: Venue-Sanda1 in the Warning lines
    #   * never named: no * in them (path taken out)
    # Cheapest wrong change: * taken as a network name; it fails here.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-H;Sanda head;scoreboard;Venue-Sanda1\n'
                  + 'SPARE-1;Spare;none;*\n')
    write_secrets(tmp_path)

    built = build()

    names = warned_names(built, tmp_path)
    assert 'Venue-Sanda1' in names, built.stderr
    assert '*' not in names, names
    assert built.returncode == 0, built.stderr


def test_same_name_in_another_case_is_not_warned_about(build, profile, tmp_path):
    # Given roles.csv naming venue-sanda1, and a secrets file holding Venue-Sanda1,
    #   beside a role whose network Venue-Taolu1 has no key, so that a warning is printed
    # When build.py runs
    # Then no warning names venue-sanda1
    # Clauses:
    #   a warning is printed: Venue-Taolu1 in the Warning lines
    #   case ignored: venue-sanda1 absent from them in any case (path taken out)
    # Cheapest wrong change: names compared in their case; it fails here.
    profile.write('roles.csv', ROLES_HEADER
                  + 'SANDA1-H;Sanda head;scoreboard;venue-sanda1\n'
                  + 'TAOLU1-H;Taolu head;scoreboard;Venue-Taolu1\n')
    write_secrets(tmp_path, 'Venue-Sanda1|sanda-key-1')

    built = build()

    names = warned_names(built, tmp_path)
    assert 'Venue-Taolu1' in names, built.stderr
    assert 'venue-sanda1' not in names.lower(), names
    assert built.returncode == 0, built.stderr
