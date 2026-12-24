"""What stations.csv accepted before the list checks stays accepted: comment lines,
a name in another case, and the mark Excel puts at the start of a UTF-8 file."""


def test_comment_lines_and_a_name_in_another_case_build(build, profile):
    profile.write('stations.csv', 'serial_number;name\n# a comment;NOT-A-ROLE\n5CD1234ABC;sanda1-h\n')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written


def test_excel_utf8_mark_builds(build, profile):
    profile.write('stations.csv', '\ufeffserial_number;name\n5CD1234ABC;SANDA1-H\n')
    profile.write('roles.csv', '\ufeff' + (profile.folder / 'roles.csv').read_text(encoding='utf-8'))

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written


def test_every_unknown_name_is_named_on_one_line(build, profile):
    profile.write('stations.csv', 'serial_number;name\n5CD1;SANDA-1H\n5CD2;SANDA1-H\n5CD3;TAOLU-1H\n')

    built = build()

    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, built.stderr
    assert 'SANDA-1H' in lines[0] and 'TAOLU-1H' in lines[0] and '"SANDA1-H"' not in lines[0]
    assert not built.written
    assert built.returncode != 0
