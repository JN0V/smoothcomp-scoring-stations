#!/usr/bin/env python3
"""Build the setup guide (PDF): prepare the USB key, install a station.

Usage: tools/volunteer_guide.py --profile <dir> [--output guide.pdf]

The illustrations are drawn here, from the station's own strings and the organization's roles
and logo: they show what the volunteer will see, without screenshots to keep up to date.
Needs Pillow and WeasyPrint. Reads the secrets file only for the setup Wi-Fi's name, never a key.
"""
import argparse, base64, csv, html, io, json, os, sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from weasyprint import HTML

ROOT = Path(__file__).resolve().parent.parent
CONFIG_HOME = Path(os.environ.get('XDG_CONFIG_HOME', Path.home() / '.config')) / 'smoothcomp-scoring-stations'
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
FONT_BOLD = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
W, H = 1280, 720
ORANGE, GREEN, RED, NAVY, BLUE = (255, 140, 0), (34, 139, 34), (178, 34, 34), (18, 32, 64), (0, 95, 184)

TEXT = {
    'fr': {
        'title': "Préparer une clé USB et installer un poste de scoring",
        'intro': "Fiche pour la personne de {org} qui prépare les PC. Un quart d'heure environ pour la clé, selon la connexion, puis un quart d'heure par PC, "
                 "surtout de l'attente. Aucune connaissance technique n'est nécessaire.",
        'need': "Il vous faut",
        'need_items': [
            "un PC sous Windows pour préparer la clé ;",
            "une clé USB de 16 Go ou plus, qui sera entièrement effacée ;",
            "le fichier <b>autounattend.xml</b>, à télécharger avec le lien Proton Drive qu'on vous a "
            "donné. Reprenez-le à ce lien à chaque nouvelle clé : c'est toujours la dernière version. "
            "Il contient des mots de passe : ne le transférez pas et ne le laissez pas dans un dossier partagé.",
        ],
        'warning': "La clé terminée efface le PC sur lequel on la démarre, sans rien demander. "
                   "Collez-lui une étiquette « Préparation PC », ne la laissez jamais branchée sur un PC "
                   "en service, et rangez-la avec le matériel.",
        'part1': "1. Préparer la clé (une seule fois)",
        'steps1': [
            ("Téléchargez l'outil de Microsoft", "Sur le PC Windows, ouvrez "
             "<b>microsoft.com/fr-fr/software-download/windows11</b>. Dans « Créer un support "
             "d'installation de Windows 11 », cliquez sur <b>Télécharger</b>, puis lancez l'outil.", 'mct1'),
            ("Laissez les choix proposés", "Acceptez les conditions. Laissez <b>Français</b> et "
             "<b>Windows 11</b>, puis <b>Suivant</b>.", None),
            ("Choisissez la clé USB", "Choisissez <b>Disque mémoire flash USB</b>, sélectionnez votre "
             "clé, puis <b>Suivant</b>. Attendez la fin : une dizaine de minutes, selon la connexion.", 'mct2'),
            ("Ajoutez le fichier d'installation", "Ouvrez la clé dans l'explorateur. Copiez-y "
             "<b>autounattend.xml</b>, <b>à la racine</b>, à côté de <b>setup.exe</b>. Ne le renommez "
             "pas. Éjectez la clé.", 'root'),
        ],
        'keep': "Les PC se mettent ensuite à jour tout seuls : une clé prête reste bonne, sauf si "
                "on vous prévient qu'un mot de passe ou la liste des postes a changé.",
        'part2': "2. Installer un PC",
        'steps2': [
            ("Branchez le chargeur et Internet", "Câble réseau, ou partage de connexion d'un "
             "téléphone nommé <b>{prep}</b>, avec le mot de passe qu'on vous a communiqué : le PC s'y "
             "connecte seul. L'installation télécharge plusieurs centaines de Mo : préférez un forfait "
             "généreux.", None),
            ("Démarrez sur la clé", "Clé branchée, allumez le PC en appuyant plusieurs fois sur "
             "<b>Échap</b>, puis sur <b>F9</b> (PC HP). Choisissez la clé USB.", 'keys'),
            ("Ne touchez plus à rien", "Environ un quart d'heure, plusieurs redémarrages, aucune question. "
             "Un écran orange indique que la préparation continue.", 'orange'),
            ("Pas d'Internet ?", "Si l'écran orange affiche « Pas d'Internet », touchez le bouton bleu "
             "<b>Choisir un réseau Wi-Fi</b> et connectez-vous au réseau du lieu.", 'wifi'),
            ("Choisissez le poste", "Si le PC n'est pas encore connu, l'écran demande « Quel poste est "
             "ce PC ? ». Touchez le poste prévu et confirmez : le PC redémarre avec ce rôle. Collez son "
             "étiquette s'il n'en a pas.", 'chooser'),
            ("Écran vert : c'est fini", "« Poste prêt » et le nom du poste : retirez la clé.", 'green'),
            ("Écran rouge : un problème", "Lisez le problème affiché, vérifiez le câble ou le Wi-Fi, et "
             "redémarrez le PC. S'il reste rouge, prenez l'écran en photo et appelez {contact}.", 'red'),
        ],
        'illustration': "Illustration",
        'mct_title': "Programme d'installation de Windows 11",
        'mct1_text': "Créer un support d'installation de Windows 11",
        'download': "Télécharger",
        'mct2_q': "Choisir le support à utiliser",
        'usb': "Disque mémoire flash USB", 'iso': "Fichier ISO",
        'next': "Suivant",
        'root_files': ['boot', 'efi', 'sources', 'support', 'autorun.inf', 'bootmgr', 'setup.exe', 'autounattend.xml'],
        'keys_then': "puis",
        'esc': "Échap",
        'red_example': "• Accès à Internet : no Internet access",
    },
    'en': {
        'title': "Prepare a USB key and install a scoring station",
        'intro': "Guide for the {org} person who prepares the PCs. About a quarter of an hour for the key, depending on the connection, then a quarter of an hour per PC, "
                 "mostly waiting. No technical knowledge needed.",
        'need': "You need",
        'need_items': [
            "a Windows PC to prepare the key;",
            "a USB key of 16 GB or more, which will be wiped;",
            "the file <b>autounattend.xml</b>, from the private download link you were given. Take it "
            "from that link for every new key: it is always the latest version. It holds passwords: do "
            "not forward it or leave it in a shared folder.",
        ],
        'warning': "The finished key wipes the PC it starts, without asking. Label it \"PC setup\", never "
                   "leave it in a PC in use, and keep it with the equipment.",
        'part1': "1. Prepare the key (once)",
        'steps1': [
            ("Download Microsoft's tool", "On the Windows PC, open "
             "<b>microsoft.com/software-download/windows11</b>. Under \"Create Windows 11 Installation "
             "Media\", click <b>Download</b>, then run the tool.", 'mct1'),
            ("Keep the proposed choices", "Accept the terms. Keep the language and <b>Windows 11</b>, then "
             "<b>Next</b>.", None),
            ("Choose the USB key", "Choose <b>USB flash drive</b>, select your key, then <b>Next</b>. "
             "Wait for the end: about ten minutes, depending on the connection.", 'mct2'),
            ("Add the setup file", "Open the key in File Explorer. Copy <b>autounattend.xml</b> "
             "<b>at its root</b>, next to <b>setup.exe</b>. Do not rename it. Eject the key.", 'root'),
        ],
        'keep': "The PCs then update themselves: a ready key stays good, unless you are told that a "
                "password or the list of stations has changed.",
        'part2': "2. Install a PC",
        'steps2': [
            ("Plug in the charger and Internet", "Network cable, or a phone hotspot named <b>{prep}</b> "
             "with the password you were given: the PC joins it by itself. Setup downloads several hundred "
             "MB: prefer a generous data plan.", None),
            ("Start from the key", "With the key in, switch the PC on while pressing <b>Esc</b> several "
             "times, then <b>F9</b> (HP PCs). Choose the USB key.", 'keys'),
            ("Touch nothing", "About a quarter of an hour, several restarts, no question. An orange screen shows "
             "that setup goes on.", 'orange'),
            ("No Internet?", "If the orange screen says \"No Internet\", touch the blue button <b>Choose a "
             "Wi-Fi network</b> and join the venue's network.", 'wifi'),
            ("Pick the station", "If the PC is not known yet, the screen asks \"Which station is this "
             "PC?\". Touch the planned station and confirm: the PC restarts with that role. Label it if "
             "it has no label.", 'chooser'),
            ("Green screen: done", "\"Station ready\" and the station's name: remove the key.", 'green'),
            ("Red screen: a problem", "Read the problem shown, check the cable or the Wi-Fi, and restart "
             "the PC. If it stays red, take a photo of the screen and call {contact}.", 'red'),
        ],
        'illustration': "Illustration",
        'mct_title': "Windows 11 Setup",
        'mct1_text': "Create Windows 11 Installation Media",
        'download': "Download",
        'mct2_q': "Choose which media to use",
        'usb': "USB flash drive", 'iso': "ISO file",
        'next': "Next",
        'root_files': ['boot', 'efi', 'sources', 'support', 'autorun.inf', 'bootmgr', 'setup.exe', 'autounattend.xml'],
        'keys_then': "then",
        'esc': "Esc",
        'red_example': "• Internet access: no Internet access",
    },
}


def font(size, bold=True):
    return ImageFont.truetype(FONT_BOLD if bold else FONT, size)


def centered(d, text, y, size, fill='white', bold=True, width=W):
    f = font(size, bold)
    lines = []
    for para in text.split('\n'):   # wrap to the screen width, like the station's labels do
        words, cur = para.split(' '), ''
        for word in words:
            if cur and d.textlength(cur + ' ' + word, font=f) > width - 100:
                lines.append(cur); cur = word
            else:
                cur = (cur + ' ' + word).strip()
        lines.append(cur)
    for line in lines:
        w = d.textlength(line, font=f)
        d.text(((width - w) / 2, y), line, font=f, fill=fill)
        y += int(size * 1.3)
    return y


def png(img):
    buf = io.BytesIO()
    img.save(buf, 'PNG')
    return 'data:image/png;base64,' + base64.b64encode(buf.getvalue()).decode()


def screen(color):
    img = Image.new('RGB', (W, H), color)
    return img, ImageDraw.Draw(img)


def draw(kind, t, s, roles):
    """One illustration, as a PNG data URL."""
    if kind in ('mct1', 'mct2'):
        img, d = screen((230, 233, 238))
        d.rectangle([140, 80, W - 140, H - 80], fill='white', outline=(160, 160, 160), width=3)
        d.rectangle([140, 80, W - 140, 140], fill=(243, 243, 243))
        d.text((170, 95), t['mct_title'], font=font(26, False), fill='black')
        if kind == 'mct1':
            d.text((200, 220), t['mct1_text'], font=font(30), fill='black')
            d.rounded_rectangle([200, 330, 470, 400], 8, fill=(0, 103, 192))
            d.text((235, 345), t['download'], font=font(30), fill='white')
        else:
            d.text((200, 190), t['mct2_q'], font=font(36), fill='black')
            for i, (label, on) in enumerate(((t['usb'], True), (t['iso'], False))):
                y = 290 + i * 80
                d.ellipse([200, y, 236, y + 36], outline='black', width=3)
                if on:
                    d.ellipse([209, y + 9, 227, y + 27], fill='black')
                    d.rectangle([190, y - 12, 760, y + 48], outline=(220, 60, 60), width=4)
                d.text((260, y - 2), label, font=font(32, on), fill='black')
            d.rounded_rectangle([W - 400, H - 190, W - 190, H - 120], 8, fill=(0, 103, 192))
            d.text((W - 360, H - 175), t['next'], font=font(30), fill='white')
    elif kind == 'root':
        img, d = screen('white')
        d.text((80, 50), 'USB (D:)', font=font(36), fill='black')
        for i, name in enumerate(t['root_files']):
            y = 130 + i * 68
            new = name == 'autounattend.xml'
            if new:
                d.rectangle([60, y - 8, 760, y + 52], fill=(255, 236, 200), outline=ORANGE, width=4)
            box = (240, 200, 120) if '.' not in name else (200, 200, 200)
            d.rectangle([90, y, 130, y + 40], fill=box)
            d.text((160, y), name, font=font(34, new), fill='black')
    elif kind == 'keys':
        img, d = screen((40, 44, 52))
        for x, label in ((260, t['esc']), (780, 'F9')):
            d.rounded_rectangle([x, 230, x + 240, 470], 24, fill=(235, 235, 235), outline='white', width=6)
            f = font(60)
            w = d.textlength(label, font=f)
            d.text((x + 120 - w / 2, 305), label, font=f, fill='black')
        centered(d, t['keys_then'], 320, 44, fill='white', bold=False)
        centered(d, '× 5', 500, 40, fill=(200, 200, 200), bold=False, width=1020)
    elif kind in ('orange', 'wifi'):
        img, d = screen(ORANGE)
        text = s['setup_running'] + ('\n\n' + s['no_internet_hint'] if kind == 'wifi' else '')
        centered(d, text, 60 if kind == 'wifi' else 270, 46 if kind == 'wifi' else 52)
        if kind == 'wifi':
            d.rectangle([W / 2 - 380, H - 160, W / 2 + 380, H - 50], fill=BLUE, outline='white', width=6)
            centered(d, '▶  ' + s['choose_wifi'], H - 132, 40)
    elif kind == 'chooser':
        img, d = screen(NAVY)
        centered(d, s['choose_role'], 40, 50)
        for i, r in enumerate(roles[:10]):
            x = 60 + (i % 2) * 590
            y = 140 + (i // 2) * 112
            d.rectangle([x, y, x + 560, y + 92], fill='white')
            label = r['label'] if len(r['label']) < 34 else r['label'][:32] + '…'
            d.text((x + 20, y + 28), label, font=font(28, False), fill='black')
    elif kind == 'green':
        img, d = screen(GREEN)
        label = next((r['label'] for r in roles if r.get('launch') == 'browser'), roles[0]['label'] if roles else '')
        name = next((r['name'] for r in roles if r['label'] == label), '')
        centered(d, f"{s['ready']}\n\n{label}\n({name})", 150, 54)
        d.rectangle([0, H - 90, W, H], fill='white')
        centered(d, 'OK', H - 75, 44, fill='black')
    elif kind == 'red':
        img, d = screen(RED)
        y = centered(d, s['problem'].format('SANDA1-S1'), 110, 38)
        y = centered(d, t['red_example'], y + 50, 34)
        centered(d, s['try_first'], y + 50, 30)
        d.rectangle([0, H - 90, W, H], fill='white')
        centered(d, 'OK', H - 75, 44, fill='black')
    else:
        raise ValueError(kind)
    # Mark drawings that stand for someone else's screen.
    if kind in ('mct1', 'mct2', 'root'):
        d.text((W - 220, H - 50), t['illustration'], font=font(24, False), fill=(120, 120, 120))
    return png(img)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--profile', type=Path, required=True)
    ap.add_argument('--contact', default='', help='who to call when the screen stays red')
    ap.add_argument('--output', type=Path)
    args = ap.parse_args()
    prof_dir = args.profile.expanduser().resolve()
    profile = json.loads((prof_dir / 'profile.json').read_text(encoding='utf-8'))
    lang = profile['language'] if profile['language'] in TEXT else 'en'
    t = TEXT[lang]
    s = json.loads((ROOT / 'windows' / 'strings.json').read_text(encoding='utf-8'))[lang]
    with open(prof_dir / 'roles.csv', encoding='utf-8') as f:
        roles = list(csv.DictReader(f, delimiter=';'))
    # Setup Wi-Fi: a network that no role names. Only its name is read.
    named = {n.strip() for r in roles for n in (r.get('wifi') or '').split(',')}
    prep = ''
    secrets_file = CONFIG_HOME / f'{prof_dir.name}.secrets.env'
    if secrets_file.exists():
        for line in secrets_file.read_text(encoding='utf-8').splitlines():
            if line.startswith('WIFI='):
                ssid = line[5:].split('|', 1)[0].strip()
                if ssid not in named:
                    prep = ssid
                    break
    org = profile['organization']
    contact = args.contact or ('le responsable technique' if lang == 'fr' else 'the technical lead')
    logo = prof_dir / 'logo.png'
    logo_tag = f'<img class="logo" src="{png(Image.open(logo))}">' if logo.exists() else ''

    def steps(items, start):
        out = []
        for i, (title, body, pic) in enumerate(items, start):
            body = body.format(org=html.escape(org), prep=html.escape(prep or '…'), contact=html.escape(contact))
            img = f'<img src="{draw(pic, t, s, roles)}">' if pic else ''
            out.append(f'<div class="step"><div class="num">{i}</div><div class="body"><h3>{html.escape(title)}</h3>'
                       f'<p>{body}</p>{img}</div></div>')
        return '\n'.join(out)

    need = ''.join(f'<li>{x.format(org=html.escape(org))}</li>' for x in t['need_items'])
    doc = f'''<!DOCTYPE html><html lang="{lang}"><head><meta charset="utf-8"><style>
@page {{ size: A4; margin: 16mm 15mm; @bottom-right {{ content: counter(page) " / " counter(pages); font: 9pt DejaVu Sans; color: #777; }} }}
body {{ font: 11pt/1.45 "DejaVu Sans", sans-serif; color: #1a2233; }}
.logo {{ float: right; height: 26mm; margin-left: 6mm; }}
h1 {{ font-size: 20pt; color: #122040; margin: 0 0 3mm; }}
h2 {{ font-size: 15pt; color: #122040; border-bottom: 2px solid #122040; padding-bottom: 1mm; margin-top: 8mm; }}
h3 {{ margin: 0 0 1mm; font-size: 12.5pt; }}
.warn {{ background: #fff1e0; border-left: 5px solid #ff8c00; padding: 3mm 4mm; margin: 4mm 0; font-weight: bold; }}
.note {{ background: #eef3fa; border-left: 5px solid #005fb8; padding: 3mm 4mm; margin: 4mm 0; }}
.step {{ display: flex; gap: 4mm; margin: 4mm 0; page-break-inside: avoid; }}
.num {{ flex: none; width: 9mm; height: 9mm; border-radius: 50%; background: #122040; color: white;
        font-weight: bold; text-align: center; line-height: 9mm; }}
.body {{ flex: 1; }}
.body p {{ margin: 0 0 2mm; }}
.body img {{ width: 95mm; border: 1px solid #ccd; border-radius: 2mm; }}
ul {{ margin-top: 1mm; }}
</style></head><body>
{logo_tag}<h1>{html.escape(t['title'])}</h1>
<p>{t['intro'].format(org=html.escape(org))}</p>
<h3>{html.escape(t['need'])}</h3><ul>{need}</ul>
<div class="warn">{html.escape(t['warning'])}</div>
<h2>{html.escape(t['part1'])}</h2>
{steps(t['steps1'], 1)}
<div class="note">{html.escape(t['keep'])}</div>
<h2>{html.escape(t['part2'])}</h2>
{steps(t['steps2'], 1)}
</body></html>'''
    output = args.output or prof_dir.parent / f'{"Guide-installation-postes" if lang == "fr" else "Station-setup-guide"}-{prof_dir.name}.pdf'
    HTML(string=doc).write_pdf(output)
    print(f'Guide written: {output}')


if __name__ == '__main__':
    main()
