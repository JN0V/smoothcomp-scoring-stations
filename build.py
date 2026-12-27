#!/usr/bin/env python3
"""Build the Windows answer file (autounattend.xml) for an organization's scoring stations.

Combines windows/autounattend.template.xml, the station scripts, an organization profile
(a folder holding profile.json, roles.csv and stations.csv) and the organization's secrets.

Secrets are read from $XDG_CONFIG_HOME/smoothcomp-scoring-stations/<profile name>.secrets.env,
which is created with a random administrator password on first use. The built file contains
those secrets: it belongs on the installation USB key only, never in a shared drive or in git.

Examples:
  ./build.py --profile profiles/example --forced-name SPARE-1 --edition home
  ./build.py --profile ~/Drive/org/stations-profile --output /media/usb/autounattend.xml
"""
import argparse, base64, csv, json, os, secrets, string, subprocess, sys, xml.dom.minidom
from xml.sax.saxutils import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
WINDOWS = HERE / 'windows'
CONFIG_HOME = Path(os.environ.get('XDG_CONFIG_HOME', Path.home() / '.config')) / 'smoothcomp-scoring-stations'
CACHE_HOME = Path(os.environ.get('XDG_CACHE_HOME', Path.home() / '.cache')) / 'smoothcomp-scoring-stations'

# Microsoft's public generic keys: they select the edition and activate nothing.
# 'auto' leaves the key blank: Setup then installs the edition of the licence stored in the firmware
# (OEM laptops), which also activates. A PC without such a licence asks for the edition.
EDITION_KEYS = {
    'auto': '',
    'home': 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7',
    'pro': 'VK7JG-NPHTM-C97JM-9MPGT-3V66T',
}
SCRIPTS = ['station-setup.ps1', 'session-start.ps1', 'set-event.ps1', 'role-agent.ps1', 'strings.json']
PROFILE_FILES = ['roles.csv', 'stations.csv']
REQUIRED = ['organization', 'data_folder', 'language', 'windows_ui_language', 'input_locale',
            'timezone', 'edition', 'admin_account', 'station_account', 'default_start_url']


def read_secrets(path):
    """Read KEY=value lines; create the file with a random admin password if it is missing."""
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        alphabet = string.ascii_letters + string.digits
        password = '-'.join(''.join(secrets.choice(alphabet) for _ in range(5)) for _ in range(4))
        path.write_text(
            '# Scoring stations secrets: never copy into a shared drive or into git.\n'
            f'ADMIN_PASSWORD={password}\n'
            '# Action1 agent install link (Action1 console > Deploy agent); empty during first tests\n'
            'ACTION1_URL=\n'
            '# Action1 installation token (INSTALLATION_TOKEN in the unattended install command)\n'
            'ACTION1_TOKEN=\n'
            '# Wi-Fi networks, one line each: WIFI=<ssid>|<key>  (venue, office, setup hotspot)\n'
            '#WIFI=Station-Setup|change-me\n', encoding='utf-8')
        path.chmod(0o600)
        print(f'Secrets file created: {path} (random administrator password)')
    values = {'WIFI': []}
    for line in path.read_text(encoding='utf-8').splitlines():
        if line.strip() and not line.lstrip().startswith('#') and '=' in line:
            k, v = line.split('=', 1)
            if k.strip() == 'WIFI':
                ssid, _, key = v.strip().partition('|')
                if len(key) < 8:
                    sys.exit(f'Wi-Fi "{ssid}": the key must have at least 8 characters (WIFI=<ssid>|<key>)')
                values['WIFI'].append({'ssid': ssid, 'key': key})
            else:
                values[k.strip()] = v.strip()
    if not values.get('ADMIN_PASSWORD'):
        sys.exit(f'ADMIN_PASSWORD missing in {path}')
    return values


def unattend_password(password):
    """Encoding expected by Windows Setup when PlainText is false."""
    return base64.b64encode((password + 'Password').encode('utf-16-le')).decode()


def cdata(text):
    if ']]>' in text:
        sys.exit('A file contains "]]>", which cannot be embedded in the answer file.')
    return f'<![CDATA[\n{text}]]>'


def read_profile_file(folder, shown, fname):
    """Text of a profile file; one line naming it and stopping if it cannot be read."""
    try:
        return (folder / fname).read_text(encoding='utf-8')
    except FileNotFoundError:
        sys.exit(f'{shown / fname} is missing')
    except (OSError, UnicodeDecodeError) as e:
        sys.exit(f'{shown / fname} cannot be read: {getattr(e, "strerror", None) or e}')


# The columns each list needs, as the station scripts read them (ConvertFrom-Csv -Delimiter ';').
COLUMNS = {'roles.csv': ['name', 'label', 'launch', 'wifi'], 'stations.csv': ['serial_number', 'name']}


def read_list(shown, fname, text, comments):
    """Rows of a profile list, as dicts keyed by lower-case column; one line naming it and stopping if
    its first line is not its header separated by semicolons. Excel's UTF-8 mark is ignored, and so are
    blank lines and, where the station scripts skip them (comments), lines starting with '#'.
    Below the header, such a list also leaves out a comment indented with spaces and a row with
    nothing in it (';', as a spreadsheet saves a cleared row): they match no laptop. Above it, an
    indented '#' line stays the first line, as the stations read it as their header."""
    lines = [(n, line) for n, line in enumerate(text.lstrip('\ufeff').splitlines(), 1)
             if line.strip() and not (comments and line.startswith('#'))]
    if comments and lines:
        lines[1:] = [(n, line) for n, line in lines[1:]
                     if not line.lstrip().startswith('#') and line.replace(';', '').strip()]
    expected = ';'.join(COLUMNS[fname])
    if not lines:
        sys.exit(f'{shown / fname}: its first line must be {expected} (separated by semicolons); the file is empty')
    rows = csv.reader([line for _, line in lines], delimiter=';')
    header = [h.strip().lower() for h in next(rows)]
    if any(c not in header for c in COLUMNS[fname]):
        sys.exit(f'{shown / fname}: its first line must be {expected} (separated by semicolons), '
                 f'not "{lines[0][1].strip()}"')
    # The name is kept as written: the station compares and renames with it, blanks included.
    return [(n, {h: v if h == 'name' else v.strip() for h, v in zip(header, row)})
            for (n, _), row in zip(lines[1:], rows)]


def blank_around_name(shown, fname, rows):
    """Stop on one line if a name has a blank (space, tab, non-breaking space...) before or after it:
    the station reads the name with it, no PC name holds one, so it would rename at every boot."""
    blanked = [(n, row.get('name') or '') for n, row in rows
               if (row.get('name') or '').strip() and (row.get('name') or '') != (row.get('name') or '').strip()]
    if blanked:
        listed = ', '.join(f'line {n} "{name}"' for n, name in blanked)
        sys.exit(f'{shown / fname}: names with a space, a tab or another blank before or after them '
                 f'(the station would rename itself at every boot): {listed}')


# A name Windows can give a PC: 1 to 15 letters, digits or hyphens, not digits only.
NAME_RULE = '1 to 15 letters, digits or hyphens, not digits only'
NAME_CHARS = set(string.ascii_letters + string.digits + '-')


def computer_name_ok(name):
    return 1 <= len(name) <= 15 and set(name) <= NAME_CHARS and not name.isdigit()


def check_lists(shown, profile_files):
    """Stop on one line if roles.csv or stations.csv is not written as the stations read it, if
    roles.csv names a station Windows cannot give a PC, or if stations.csv gives a laptop a name
    roles.csv lacks (names compared in any case, as Windows does)."""
    roles = read_list(shown, 'roles.csv', profile_files['roles.csv'], comments=False)
    blank_around_name(shown, 'roles.csv', roles)
    # A row a person cleared in a spreadsheet (';;;') names no station: it builds, as it did before
    # this check and as in stations.csv.
    wrong = [(n, row.get('name') or '') for n, row in roles
             if any(v.strip() for v in row.values() if v) and not computer_name_ok(row.get('name') or '')]
    if wrong:
        listed = ', '.join(f'line {n} "{name}"' for n, name in wrong)
        sys.exit(f'{shown / "roles.csv"}: names Windows cannot give a PC ({NAME_RULE}): {listed}')
    stations = read_list(shown, 'stations.csv', profile_files['stations.csv'], comments=True)
    blank_around_name(shown, 'stations.csv', stations)
    names = {row.get('name', '').lower() for _, row in roles}
    unknown = [(n, row.get('name') or '') for n, row in stations if (row.get('name') or '').lower() not in names]
    if unknown:
        listed = ', '.join(f'line {n} "{name}"' for n, name in unknown)
        sys.exit(f'{shown / "stations.csv"}: names absent from roles.csv: {listed}')
    return roles


def wifi_without_key(roles, wifi):
    """Wi-Fi networks roles.csv names that have no WIFI= line in the secrets, each once, in the order
    roles.csv first names them. Names are compared as windows/station-setup.ps1 does: the cell split
    on commas, spaces around trimmed, case ignored; '*' and an empty cell name no network."""
    keyed = {n['ssid'].lower() for n in wifi}
    missing = {}
    for _, row in roles:
        for net in (row.get('wifi') or '').split(','):
            net = net.strip()
            if net and net != '*' and net.lower() not in keyed:
                missing.setdefault(net.lower(), net)
    return list(missing.values())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--profile', type=Path, required=True, help='organization profile folder')
    ap.add_argument('--edition', choices=EDITION_KEYS, help='override the profile edition: auto (firmware licence, recommended), home or pro')
    ap.add_argument('--forced-name', help='force the computer name (tests) instead of stations.csv')
    ap.add_argument('--output', type=Path, help='default: $XDG_CACHE_HOME/smoothcomp-scoring-stations/<profile>/autounattend.xml')
    args = ap.parse_args()

    shown = args.profile.expanduser()
    profile_dir = shown.resolve()
    profile_text = read_profile_file(profile_dir, shown, 'profile.json')
    try:
        profile = json.loads(profile_text)
    except json.JSONDecodeError as e:
        sys.exit(f'{shown / "profile.json"}: line {e.lineno} column {e.colno}: {e.msg}')
    # Read before the secrets file is created, so a missing file stops the build with nothing written.
    profile_files = {f: read_profile_file(profile_dir, shown, f) for f in PROFILE_FILES}
    missing = [k for k in REQUIRED if not profile.get(k)]
    if missing:
        sys.exit(f'profile.json is missing: {", ".join(missing)}')
    # The profile's edition is taken in any case ("Pro" as pro), checked before anything is written.
    edition = args.edition or str(profile['edition']).strip().lower()
    if edition not in EDITION_KEYS:
        sys.exit(f'{shown / "profile.json"}: edition "{profile["edition"]}" is not one of: {", ".join(EDITION_KEYS)}')
    # The languages the stations have messages for: the top-level keys of windows/strings.json,
    # the value written exactly as the key.
    languages = list(json.loads((WINDOWS / 'strings.json').read_text(encoding='utf-8')))
    if profile['language'] not in languages:
        sys.exit(f'{shown / "profile.json"}: language "{profile["language"]}" is not one of: {", ".join(languages)}')
    roles = check_lists(shown, profile_files)
    if args.forced_name and not computer_name_ok(args.forced_name):
        sys.exit(f'--forced-name "{args.forced_name}": Windows cannot give a PC this name ({NAME_RULE})')
    name = profile_dir.name
    secrets_file = CONFIG_HOME / f'{name}.secrets.env'
    sec = read_secrets(secrets_file)
    output = args.output or CACHE_HOME / name / 'autounattend.xml'

    public = {k: profile[k] for k in ('organization', 'language', 'station_account', 'default_start_url')}
    public['smoothcomp_host'] = profile.get('smoothcomp_host', '')   # for the display stations
    config = dict(public, data_folder=profile['data_folder'], forced_name=args.forced_name or '',
                  action1_url=sec.get('ACTION1_URL', ''), action1_token=sec.get('ACTION1_TOKEN', ''),
                  wifi=sec['WIFI'], update_url=profile.get('update_url', ''))

    # Windows Setup turns every non-ASCII character into "?" when it copies the answer file to
    # C:\Windows\Panther: the embedded files are carried as base64 of their UTF-8 bytes.
    def embedded(fname, text):
        return f'    <File name="{fname}">{base64.b64encode(text.encode("utf-8")).decode()}</File>'

    blocks = [f'    <Extract>{cdata((WINDOWS / "extract.ps1").read_text(encoding="utf-8"))}</Extract>']
    for f in SCRIPTS:
        blocks.append(embedded(f, (WINDOWS / f).read_text(encoding='utf-8')))
    for f in PROFILE_FILES:
        blocks.append(embedded(f, profile_files[f]))
    # Optional organization logo, drawn on the station wallpaper.
    logo = profile_dir / 'logo.png'
    if logo.exists():
        data = logo.read_bytes()
        if len(data) > 200_000:
            sys.exit(f'{logo} is {len(data) // 1000} kB: keep it under 200 kB (about 600 px wide is plenty).')
        blocks.append(f'    <File name="logo.png" binary="1">{base64.b64encode(data).decode()}</File>')
    # Scripts version, compared with the latest published release by the station.
    try:
        version = subprocess.run(['git', 'describe', '--tags', '--always', '--dirty'], cwd=WINDOWS.parent,
                                 capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        version = 'unknown'
    blocks.append(embedded('version.txt', version + chr(10)))
    for fname, data in (('public.json', public), ('config.json', config)):
        blocks.append(embedded(fname, json.dumps(data, ensure_ascii=False, indent=2) + chr(10)))

    xml_text = (WINDOWS / 'autounattend.template.xml').read_text(encoding='utf-8')
    # The profile's values are text: each goes in its XML form ("&" as "&amp;", "<" as "&lt;"),
    # which Windows Setup reads back as written. The embedded files are XML already.
    fields = {key: escape(str(value)) for key, value in {
        '{{UI_LANGUAGE}}': profile['windows_ui_language'],
        '{{INPUT_LOCALE}}': profile['input_locale'],
        '{{TIMEZONE}}': profile['timezone'],
        '{{EDITION_KEY}}': EDITION_KEYS[edition],
        '{{ORGANIZATION}}': profile['organization'],
        '{{ADMIN_ACCOUNT}}': profile['admin_account'],
        '{{STATION_ACCOUNT}}': profile['station_account'],
        '{{ADMIN_PASSWORD_B64}}': unattend_password(sec['ADMIN_PASSWORD']),
        '{{EMPTY_PASSWORD_B64}}': unattend_password(''),
    }.items()}
    fields['{{EXTENSIONS}}'] = '\n'.join(blocks)
    for key, value in fields.items():
        xml_text = xml_text.replace(key, value)
    if '{{' in xml_text:
        sys.exit('A {{...}} field was left unfilled.')
    xml.dom.minidom.parseString(xml_text.encode('utf-8'))  # reject malformed XML

    output.parent.mkdir(parents=True, exist_ok=True)
    bad = sorted({c for c in xml_text if ord(c) > 127})
    if bad:
        sys.exit(f'Non-ASCII characters in the answer file ({"".join(bad)}): Windows Setup would turn them into "?". '
                 'Use plain ASCII in profile.json and in the template.')
    output.write_text(xml_text, encoding='utf-8')
    try:
        output.chmod(0o600)
    except PermissionError:
        pass  # FAT/exFAT USB keys have no permissions
    print(f'Answer file written: {output}')
    print(f'  profile {name} ({profile["organization"]}), Windows {profile["windows_ui_language"]} {edition}, '
          f'name {"forced to " + args.forced_name if args.forced_name else "from stations.csv"}, '
          f'Action1 {"configured" if config["action1_url"] else "not configured"}, '
          f'Wi-Fi {", ".join(n["ssid"] for n in config["wifi"]) or "none"}')
    # A warning, not a stop: a first test build has no Wi-Fi key yet. On site a station cannot join
    # a network of its role without its key, and nobody there can add one.
    unkeyed = wifi_without_key(roles, config['wifi'])
    if unkeyed:
        # stdout is block-buffered when piped: flush it so that the warning follows the summary
        # also when both outputs go to one file (2>&1 | tee log).
        sys.stdout.flush()
        print(f'Warning: roles.csv names Wi-Fi networks with no key in {secrets_file}: {", ".join(unkeyed)}',
              file=sys.stderr)


if __name__ == '__main__':
    main()
