<!-- workline
sources: [build.py, release.py, windows/station-setup.ps1, windows/session-start.ps1, windows/role-agent.ps1, profiles/example/profile.json, windows/set-event.ps1, tools/volunteer_guide.py]
checked: 2e42e76
judged-in-parts: 5166996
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
- `roles.csv` — `name;label;launch;wifi`: one line per station. The computer name *is* the role
  (`SANDA1-H`, `TAOLU2-H`, `DISPLAY-1`…). `launch` is `scoreboard` (Smoothcomp Scoreboard; the sound goes to the TV at full volume), `browser`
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
random administrator password on first use.

```bash
./build.py --profile ~/path/to/profile --forced-name SPARE-1                  # test PC
./build.py --profile ~/path/to/profile                                         # fleet
```

## Design decisions

- **Official Windows media + answer file, no disk image.** Images are tied to a hardware model
  and age with every update; the fleet is mixed and grows. Drivers come from Windows Update.
- **Edition from the firmware licence (`auto`).** With a blank product key, Setup installs the
  edition of the licence stored in the laptop's firmware, Home or Pro, and activation follows: a
  mixed fleet needs no audit. `home` or `pro` force the edition with Microsoft's public generic
  key; activation then only works if it matches the firmware licence.
- **BitLocker device encryption disabled.** Windows 11 24H2+ enables it on clean installs;
  with local accounts the recovery key is easily lost and the laptop becomes unusable.
- **Scripts are embedded in the answer file** (`<Extensions>`, a namespace Windows Setup
  ignores) and extracted from `C:\Windows\Panther\unattend.xml` during the specialize pass.
  One file to copy, no `$OEM$` folder, works with any key-making tool including Ventoy.
- **Everything is idempotent and runs at every boot.** "Restart the PC" is the only fix asked
  of a volunteer; anything missing is redone, anything done is left alone.
- **Never reboot during OOBE**: `station-setup.ps1` waits for `IMAGE_STATE_COMPLETE`.
- **SIDs, not group names**, in `icacls`: group names are localized. In the answer file,
  English group names are fine — Windows Setup maps them.
- **The computer name is the role**, fixed per laptop. Windows limits it to 15 characters
  without spaces; the full label is on the wallpaper.
- **Station account without password, automatic sign-in.** Physical access already means
  access; a password stored for auto sign-in would sit in the registry in clear text.
- **Smoothcomp sessions are kept.** Stations are signed in with generic judge accounts (staff
  of the federation) by default; a judge may use a personal account and signs out afterwards.
- **Scoreboard installed per user** (electron-builder one-click installer, `/S`), checked
  against the SHA-512 published in `latest.yml`.
- **Wi-Fi first.** Stations are often set up without a cable: Wi-Fi profiles (several allowed — venue, office, a phone hotspot with a fixed name used for setup) are added before waiting for Internet. Any other network is picked at the first sign-in: while the setup waits for Internet, the orange screen offers the Windows network list (OOBE itself stays silent). A Wi-Fi card whose driver is not in Windows needs a cable or a USB-Ethernet adapter for the first boot; the red screen says so.
- **Updates through Action1, not during setup.** Setup stays short (a phone hotspot cannot take gigabytes). Windows never restarts with the station account signed in, active hours run 7:00-23:00, update notifications are hidden, and feature updates wait 180 days (Pro). Action1 installs updates at maintenance time; refreshing the Windows ISO two or three times a year keeps new installs close to current.
- **Firefox, not Chrome.** Chrome ignores start page, home page and search engine policies on a PC that is neither domain-joined nor enrolled in Chrome Browser Cloud Management, and Europe's search engine choice screen cannot be skipped. Firefox ESR applies `policies.json` on any PC: start page, Google as search engine, Smoothcomp bookmarks, no account, no telemetry. Chromium is ruled out: no automatic updates on Windows. Edge is uninstalled (allowed in the EEA); WebView2 stays.
- **Scripts update themselves from published releases.** At every boot a station compares its
  scripts version with the latest GitHub release of this repository (`update_url` in the profile)
  and, if it differs, downloads the five files, checks each against the SHA-256 in the
  release manifest, and uses them from the next restart. Only a deliberate release counts, not
  every commit: `./release.py --notes "..."` once a change has been tested on one PC. The answer
  file therefore only changes with its secrets or the organization's roles and stations; the
  repository is public, and holds no secret.
- **Display stations find today's TV view by themselves.** The address of Smoothcomp's TV view
  holds the event number and a day number (`catid`) that change every time. `role-agent.ps1` reads
  the days listed on the event's public page, takes today's, and among several sessions on the
  same day (Saturday, then Saturday evening's gala) the first with matches left; it checks every
  5 minutes and moves on by itself. The event comes from `set-event.ps1 -EventUrl`, or else from
  the organization's upcoming events on Smoothcomp (`smoothcomp_host` in the profile). Firefox
  runs in kiosk mode. No organizer account is needed.
- **Screens and lid follow the TV.** When a TV is plugged in, display stations put everything on
  the TV only (laptop screen off, TV at its own resolution, no window to move) and head judges
  extend the desktop to it, then the agent picks Window > Create Spectator View in the Scoreboard's
  menu (UI Automation, no mouse; only after 20 s without keyboard or mouse use, so it never gets in
  the way of a judge typing). On display stations, closing the lid does nothing while a TV is
  plugged in and shuts the PC down when none is, so a laptop closed at the end of the day does not
  stay on. On head judges, which use both screens, closing the lid puts the PC to sleep.
- **Head judge sound on the TV.** On `scoreboard` stations, the same agent makes the HDMI output
  the default sound device as soon as a TV is plugged in, and keeps the volume at maximum and
  unmuted, so the end-of-round signals are heard.
- **Secrets never in git.** `config.json` on the station is readable by SYSTEM and
  administrators only; the station account reads `public.json`.

## To verify on the first real install

- [ ] key boots with Secure Boot on; setup asks nothing;
- [ ] edition activated from the firmware licence;
- [ ] files extracted, scheduled task created, `log.txt` readable;
- [ ] rename, reboot, automatic sign-in;
- [ ] green screen, role wallpaper, Firefox on the start page;
- [ ] Scoreboard silent install;
- [ ] preinstalled apps removed, BitLocker off.
