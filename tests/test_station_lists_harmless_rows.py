"""build.py on a stations.csv holding a row a person cleared in a spreadsheet (only ';')
or a comment indented with spaces: harmless lines, left out of the check of the names."""


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, (built.returncode, built.stdout, built.stderr)
    return lines[0]


def test_cleared_row_builds(build, profile):
    # Cleared row.
    # Given a stations.csv with a row holding only ';'
    # When I run build.py
    # Then the answer file is written.
    # Clauses:
    #   - a stations.csv in its right form, its header first, a row holding only
    #     ';' below it, and a laptop with a right name (SANDA1-H) so the file is
    #     otherwise one that builds: profile.write
    #   - the answer file is written: built.written (first assertion)
    #   - the build succeeds: returncode == 0
    # Cheapest wrong change: leaving out only fully blank lines, as today; the ';'
    # row still names "" and the answer file is not written.
    profile.write('stations.csv', 'serial_number;name\n;\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr


def test_indented_comment_builds(build, profile):
    # Indented comment.
    # Given a stations.csv with a line of spaces then '#', below the header
    # When I run build.py
    # Then the answer file is written.
    # Clauses:
    #   - the header first, then a line of spaces then '#', then a laptop with a
    #     right name (SANDA1-H): profile.write
    #   - the answer file is written: built.written (first assertion)
    #   - the build succeeds: returncode == 0
    # Cheapest wrong change: skipping comments only when '#' is the first
    # character, as today; the indented line is read as a laptop named "" and
    # the answer file is not written.
    profile.write('stations.csv', 'serial_number;name\n    # laptop moved to mat 2\n5CD1234ABC;SANDA1-H\n')

    built = build()

    assert built.written, built.stderr
    assert built.returncode == 0, built.stderr


def test_wrong_name_below_a_cleared_row_is_still_found(build, profile):
    # Wrong name still found.
    # Given a cleared row and, below it, a laptop named SANDA-1H, absent from roles.csv
    # When I run build.py
    # Then one line names SANDA-1H and its line number, and no other line, and no
    #   answer file is written.
    # Clauses:
    #   - the cleared row ';' on line 2, SANDA-1H (roles.csv has SANDA1-H) on
    #     line 3: profile.write
    #   - one line, no traceback: the_one_line
    #   - it names SANDA-1H: 'SANDA-1H' in what follows the file's path
    #   - with its line number 3: 'line 3' in it, as the check writes line numbers
    #   - no other line: neither 'line 2' nor a name "" in it
    #   - no answer file: not built.written
    # Cheapest wrong change: dropping every check of stations.csv; the answer file
    # is written and the line assertions fail. Today it also names line 2 as "".
    profile.write('stations.csv', 'serial_number;name\n;\n5CD1234ABC;SANDA-1H\n')

    built = build()

    line = the_one_line(built)
    said = line.rsplit('stations.csv', 1)[-1]
    assert 'SANDA-1H' in said, line
    assert 'line 3' in said, line
    assert 'line 2' not in said, line
    assert '""' not in said, line
    assert not built.written


def test_indented_comment_above_the_header_stops_the_build(build, profile):
    # Header not first.
    # Given an indented '#' line above the header
    # When I run build.py
    # Then it stops and names serial_number;name, as today.
    # Clauses:
    #   - a line of spaces then '#' as the file's first line, the header and a
    #     right laptop (SANDA1-H) below it: profile.write
    #   - it stops on one line, no traceback: the_one_line
    #   - the line names stations.csv and serial_number;name: in line
    #   - no answer file: not built.written; exit status not 0
    # Guard: passes today; fails if the change leaves out an indented '#' line
    # before reading the header, which the stations would read as their header.
    profile.write('stations.csv', '  # stations of the Sanda mats\nserial_number;name\n5CD1234ABC;SANDA1-H\n')

    built = build()

    line = the_one_line(built)
    assert 'stations.csv' in line, line
    assert 'serial_number;name' in line, line
    assert not built.written
    assert built.returncode != 0
