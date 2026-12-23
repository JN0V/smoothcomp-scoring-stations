"""build.py on the edition a profile names: the answer file for it, or one line naming the values it takes."""
import re

PRO_KEY = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T'
ACCEPTED = ('auto', 'home', 'pro')


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, built.stderr
    return lines[0]


def names_the_accepted_values(line):
    for value in ACCEPTED:
        assert re.search(rf'\b{value}\b', line, re.I), (value, line)


def product_key(built):
    keys = built.document().getElementsByTagName('Key')
    assert len(keys) == 1, built.output.read_text(encoding='utf-8')
    node = keys[0].firstChild
    return node.data.strip() if node is not None else ''


def test_edition_in_capitals_builds_pro_or_names_the_values(build, profile):
    # Edition in capitals.
    # Given a profile with "edition": "Pro"
    # When I run build.py on it
    # Then I get either the Pro answer file or one line naming auto, home and pro,
    #   and no traceback.
    # Clauses:
    #   - the profile says "Pro", no --edition given: profile.set(edition='Pro'), build()
    #   - no traceback, on either path: 'Traceback' not in stderr, checked first
    #   - path taken as pro (exit 0): the answer file is written and its
    #     ProductKey Key is exactly the Pro generic key (not home, not blank)
    #   - path refused (exit not 0): one line on stderr, naming auto, home and pro
    #     each as a word, and no answer file written
    # Both allowed outcomes pass; neither is refused.
    # Cheapest wrong change: catching the KeyError and building with a blank or
    # Home key, which exits 0 and fails the key check; or printing
    # "unknown edition Pro", which fails the names of the values.
    profile.set(edition='Pro')

    built = build()

    assert 'Traceback' not in built.stderr, built.stderr
    if built.returncode == 0:
        assert built.written, built.stdout
        assert product_key(built) == PRO_KEY
    else:
        line = the_one_line(built)
        names_the_accepted_values(line)
        assert not built.written


def test_unknown_edition_names_the_accepted_values(build, profile):
    # Unknown edition.
    # Given a profile with "edition": "enterprise"
    # When I run build.py
    # Then one line names the accepted values, no answer file is written,
    #   and there is no traceback.
    # Clauses:
    #   - the profile says "enterprise", no --edition given: profile.set, build()
    #   - no traceback, one line: the_one_line
    #   - names the accepted values: auto, home and pro each as a word in that line
    #   - no answer file: nothing at the --output path
    #   - it stops: returncode != 0
    # Cheapest wrong change: falling back to auto for an unknown edition, which
    # exits 0 with an answer file and no error line, failing the line count.
    profile.set(edition='enterprise')

    built = build()

    line = the_one_line(built)
    names_the_accepted_values(line)
    assert not built.written
    assert built.returncode != 0
