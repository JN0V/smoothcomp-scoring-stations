"""tools/volunteer_guide.py on a copy of the example profile: the guide it writes.

The tool is loaded from its file and its main() run as the command runs it,
its arguments in sys.argv. Its config folder goes under pytest's tmp_path,
never the real home.

Pillow and WeasyPrint are not installed where the suite runs, so the tool
gets two small stand-ins in their place: a canvas that keeps each screen's
colour and the texts the tool writes on it, and an HTML writer that keeps
the page the tool hands it and writes it to the path the tool asks for.
What is checked is what the tool itself draws and asks to be written.
"""
import importlib.util
import json
import sys
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# The end-of-setup screen's colour in the tool.
GREEN = (34, 139, 34)
# The station shown on the end-of-setup picture of the example profile:
# its first station that opens the browser, from its roles.csv.
GREEN_LABEL = 'Sanda · mat 1 · Side Judge 1'
GREEN_NAME = 'SANDA1-S1'


def fake_libraries(monkeypatch):
    """Stand-ins for PIL and weasyprint; returns the screens drawn and the pages written."""
    screens, pages = [], []

    class Picture:
        def __init__(self, mode, size, color):
            self.color, self.texts = color, []
            screens.append(self)

        def save(self, buf, kind):
            buf.write(b'picture')

    class Canvas:
        def __init__(self, picture):
            self.picture = picture

        def text(self, xy, text, **kwargs):
            self.picture.texts.append(text)

        def textlength(self, text, **kwargs):
            return 0

        def __getattr__(self, name):  # rectangle, ellipse...: shapes, no text
            return lambda *args, **kwargs: None

    class HTML:
        def __init__(self, string):
            self.string = string

        def write_pdf(self, target):
            pages.append((self.string, Path(target)))
            Path(target).write_text(self.string, encoding='utf-8')

    pil = types.ModuleType('PIL')
    pil.Image = types.SimpleNamespace(new=Picture, open=None)
    pil.ImageDraw = types.SimpleNamespace(Draw=Canvas)
    pil.ImageFont = types.SimpleNamespace(truetype=lambda *args, **kwargs: object())
    weasyprint = types.ModuleType('weasyprint')
    weasyprint.HTML = HTML
    for name, module in (('PIL', pil), ('PIL.Image', pil.Image), ('PIL.ImageDraw', pil.ImageDraw),
                         ('PIL.ImageFont', pil.ImageFont), ('weasyprint', weasyprint)):
        monkeypatch.setitem(sys.modules, name, module)
    return screens, pages


def run_guide(tmp_path, monkeypatch, profile_folder):
    """Run the guide tool on a profile; returns the output path, the screens drawn and the pages written."""
    screens, pages = fake_libraries(monkeypatch)
    monkeypatch.setenv('XDG_CONFIG_HOME', str(tmp_path / 'config'))
    monkeypatch.setenv('HOME', str(tmp_path / 'home'))
    spec = importlib.util.spec_from_file_location(
        'volunteer_guide_under_test', ROOT / 'tools' / 'volunteer_guide.py')
    guide = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guide)
    output = tmp_path / 'out' / 'guide.pdf'
    output.parent.mkdir()
    monkeypatch.setattr(sys, 'argv', [
        'volunteer_guide.py', '--profile', str(profile_folder), '--output', str(output)])
    guide.main()
    return output, screens, pages


def ready_text():
    strings = json.loads((ROOT / 'windows' / 'strings.json').read_text(encoding='utf-8'))
    return strings['en']['ready']


def test_guide_is_written_when_roles_csv_starts_with_excels_mark(profile, tmp_path, monkeypatch, capsys):
    """Excel's mark.

    Given a profile whose roles.csv starts with Excel's UTF-8 mark (U+FEFF),
    When the guide is built,
    Then the guide is written and the end-of-setup picture shows a station's
    label and name from roles.csv.

    Clauses and their checks:
    - roles.csv starts with the mark: the copy's file is rewritten with
      '\\ufeff' before its header, its rows unchanged; checked on its bytes.
    - the guide is built without a traceback: main() returns (today it
      raises KeyError: 'name' while drawing the green picture).
    - the end-of-setup picture shows the label and the name: the one green
      screen holds exactly 'Station ready', the first browser station's
      label and its name in brackets, then OK; an empty name or a label
      read with the mark fails.
    - the guide is written: the page is handed to the PDF writer once, for
      the output path, with the green step in it, and the tool says where
      it wrote it.
    """
    roles = profile.folder / 'roles.csv'
    roles.write_text('\ufeff' + roles.read_text(encoding='utf-8'), encoding='utf-8')
    assert roles.read_bytes().startswith(b'\xef\xbb\xbfname;label;launch;wifi')

    output, screens, pages = run_guide(tmp_path, monkeypatch, profile.folder)

    green = [screen.texts for screen in screens if screen.color == GREEN]
    assert green == [[ready_text(), '', GREEN_LABEL, f'({GREEN_NAME})', 'OK']]
    assert [target for _, target in pages] == [output]
    assert 'Green screen: done' in pages[0][0]
    assert output.exists()
    assert f'Guide written: {output}' in capsys.readouterr().out


def test_guide_of_the_example_profile_is_written_as_today(profile, tmp_path, monkeypatch, capsys):
    """No mark (kept as today).

    Given the example profile (roles.csv with no mark),
    When the guide is built,
    Then it is written as today.

    Clauses and their checks:
    - no mark: the copy's roles.csv starts with its header, checked.
    - written: main() returns, the page goes to the PDF writer once for
      the output path, and the tool says where it wrote it.
    - as today: the end-of-setup picture still shows 'Station ready', the
      first browser station's label and its name in brackets, then OK.
    """
    assert (profile.folder / 'roles.csv').read_bytes().startswith(b'name;label;launch;wifi')

    output, screens, pages = run_guide(tmp_path, monkeypatch, profile.folder)

    assert [target for _, target in pages] == [output]
    assert output.exists()
    assert f'Guide written: {output}' in capsys.readouterr().out
    green = [screen.texts for screen in screens if screen.color == GREEN]
    assert green == [[ready_text(), '', GREEN_LABEL, f'({GREEN_NAME})', 'OK']]
