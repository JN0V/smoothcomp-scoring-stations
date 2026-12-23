"""The comment lines of profiles/example/stations.csv: what they promise about an unlisted PC."""
import re
from pathlib import Path

STATIONS = Path(__file__).resolve().parent.parent / 'profiles' / 'example' / 'stations.csv'

UNLISTED = re.compile(r'missing|unlisted|not listed|not in (?:the|this) list', re.IGNORECASE)
KEEPS_NAME = re.compile(
    r'keeps? (?:its|the) (?:current |own |existing |present )?name'
    r'|name is (?:left|kept) as (?:it )?is'
    r'|is not renamed|is never renamed',
    re.IGNORECASE)
NEW_NAME = re.compile(r'\b(?:re)?named\s+[A-Z0-9<{"\'`]')


def comment_lines():
    return [line for line in STATIONS.read_text(encoding='utf-8').splitlines()
            if line.lstrip().startswith('#')]


def comment_sentences(lines):
    """The comment's text, its '#' marks dropped, cut into sentences (a sentence may wrap lines)."""
    text = ' '.join(line.lstrip().lstrip('#').strip() for line in lines)
    return [s.strip() for s in re.split(r'(?<=[.;])\s+', text) if s.strip()]


def test_example_stations_comment_tells_what_an_unlisted_pc_gets():
    """The example's comment.

    Given profiles/example/stations.csv, as shipped.
    When its comment lines (those starting with '#') are read.
    Then they say an unlisted PC keeps its name and shows the role
    chooser, and no line mentions PC-<end of serial number>.

    Clauses and their assertions:
    - no comment line promises PC-<end of serial number>: the first
      assertion, on every comment line (also catches "PC-<" in another
      form);
    - no comment line promises any other new name ("named X",
      "renamed X"): the second assertion;
    - the comment says, about an unlisted / missing PC, that it keeps
      its name and shows the role chooser: the third assertion, one
      sentence holding the unlisted PC, "role chooser" and a keeps-its-
      name wording ("keeps its name", "name is left as is" as in step 1
      of windows/station-setup.ps1, "is not renamed").
    Cheapest wrong changes: deleting the third line fails the third
    assertion; "renamed STATION-<serial> and shows the role chooser"
    fails the second and the third.
    """
    lines = comment_lines()

    promising = [line for line in lines
                 if 'PC-<end of serial number>' in line or 'PC-<' in line]
    assert promising == [], promising

    renaming = [line for line in lines if NEW_NAME.search(line)]
    assert renaming == [], renaming

    about_unlisted = [s for s in comment_sentences(lines)
                      if UNLISTED.search(s)
                      and 'role chooser' in s.lower()
                      and KEEPS_NAME.search(s)]
    assert about_unlisted, lines
