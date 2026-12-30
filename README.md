<!-- workline
sources: [build.py, release.py, windows/station-setup.ps1, windows/session-start.ps1, windows/role-agent.ps1, profiles/example/profile.json, windows/set-event.ps1, tools/volunteer_guide.py]
checked: 2e42e76
judged-in-parts: 0a289e7
-->
# smoothcomp-scoring-stations

Turn a pile of unknown Windows laptops into identical, labelled scoring stations for
[Smoothcomp](https://smoothcomp.com) competitions — with a USB key and no technical skill on
site — and keep them up to date remotely afterwards.

Built for a national federation whose laptops are reinstalled and set up by volunteers who are
not IT people, while the person who prepares everything is not on site.

## How it works

```
USB key (official Windows 11 + autounattend.xml)
  └─ Windows Setup, no questions asked: wipes disk 0, installs, creates two local accounts
       └─ extract.ps1 (during setup): writes the station files to C:\ProgramData\<data_folder>
            └─ station-setup.ps1 (every boot, SYSTEM): name, cleanup, power, Firefox, Wi-Fi,
               Action1 agent, automatic sign-in, summary in state.json
                 └─ session-start.ps1 (every sign-in): role wallpaper, Scoreboard install,
                    green / orange / red screen, launches the role's tool
```

After that, [Action1](https://www.action1.com) (free up to 200 endpoints) is the central tool:
inventory, Windows and app updates, remote scripts, remote desktop. `set-event.ps1` is pushed
before each competition to open Firefox on that competition's page.

## Layout

| Path | Role |
|---|---|
| `build.py` | Builds `autounattend.xml` from the template, the scripts, a profile and the secrets |
| `windows/autounattend.template.xml` | Answer file template |
| `windows/extract.ps1` | Runs during Windows Setup, extracts the embedded files |
| `windows/station-setup.ps1` | Machine setup, at every boot, idempotent |
| `windows/session-start.ps1` | Station account sign-in |
| `windows/set-event.ps1` | Sets the current competition (pushed with Action1) |
| `windows/strings.json` | On-screen messages, `en` and `fr` |
| `profiles/example/` | Example organization profile |
| `docs/prepare-usb-key.md` | Preparing an installation key (Windows or Linux) |

## Setup guide

`tools/volunteer_guide.py --profile <dir> --contact <name>` builds an illustrated PDF in the
profile's language: preparing the USB key with Microsoft's tool, then installing a station. The
illustrations are drawn from the station's own strings and roles, so they follow the
project without screenshots to retake. Needs Pillow and WeasyPrint.

## Organization profile

A profile is a folder, kept **outside** this repository (it is the organization's data):

- `profile.json` — organization name, language of the on-screen messages, Windows UI
  language, keyboard, time zone, Windows edition, account names, default start page;
  `language` is `en` or `fr`, in lower case (a language of `windows/strings.json`): `build.py`
  stops, writing nothing, on any other value, `fr-FR` or `FR` included;
- `roles.csv` — `name;label;launch;wifi`: one line per station. The computer name *is* the role
  (`SANDA1-H`, `TAOLU2-H`, `DISPLAY-1`…), so it is 1 to 15 letters, digits or hyphens, not digits
  only: `build.py` stops, writing nothing, on a name Windows cannot give a PC (in `roles.csv` or
  `--forced-name`; a cleared row, `;;;`, names none), or on a space, a tab or another blank before
  or after a name in `roles.csv` or `stations.csv` (the station reads it as written). `launch` is `scoreboard` (Smoothcomp Scoreboard; the sound goes to the TV at full volume), `browser`
  (Firefox), `display` (today's "current matches" TV view, full screen) or `none`.
  `wifi` lists the role's Wi-Fi networks (SSIDs separated by commas, `*` for all, e.g. spares):
  at a competition each area and the displays have their own network. Keys are in the secrets
  file; a network no role names (setup hotspot, office) goes on every station;
- `stations.csv` — `serial_number;name`: which laptop gets which name. A laptop that is not listed
  (new, borrowed) shows a role chooser at its first sign-in: the volunteer touches the station it
  becomes, the PC restarts with that name. `build.py` stops, writing nothing, if either list is
  not separated by semicolons with its header first, or if `stations.csv` names a station
  `roles.csv` lacks (a cleared row, `;`, or a `#` comment, indented or not, below the header
  names none);
- `logo.png` (optional, under 200 kB) — drawn on the station wallpaper.

Every station gets the same software (Firefox, Smoothcomp Scoreboard, Action1): any laptop can
replace any other by changing its name. Only the tool opened at sign-in depends on the role.

Secrets live in `$XDG_CONFIG_HOME/smoothcomp-scoring-stations/<profile>.secrets.env`
(administrator password, Action1 install link, Wi-Fi). `build.py` creates the file with a
random administrator password on first use. It still builds when a Wi-Fi network named in
`roles.csv` has no `WIFI=` line there (compared in any case), but ends with a `Warning:` line,
on the error output, listing those networks: on site, a station does not join them by itself;
only a person who knows the key can pick one on the setup screen.

```bash
./build.py --profile ~/path/to/profile --forced-name SPARE-1                  # test PC
./build.py --profile ~/path/to/profile                                         # fleet
```

## Design decisions

Why the stations are built the way they are is in [Design decisions](README-design-decisions.md).
Two commands are told there. `./release.py --notes "..."` publishes the station scripts as a
release that stations pick up at their next boot: test a change on one PC before publishing it,
since every station of every organization using this repository's releases follows.
`set-event.ps1 -EventUrl` gives display stations the competition whose matches they show.

## To verify on the first real install

- [ ] key boots with Secure Boot on; setup asks nothing;
- [ ] edition activated from the firmware licence;
- [ ] files extracted, scheduled task created, `log.txt` readable;
- [ ] rename, reboot, automatic sign-in;
- [ ] green screen, role wallpaper, Firefox on the start page;
- [ ] Scoreboard silent install;
- [ ] preinstalled apps removed, BitLocker off.
