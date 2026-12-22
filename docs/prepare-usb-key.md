<!-- workline
sources: [build.py, windows/autounattend.template.xml, windows/session-start.ps1]
checked: 3869cff
-->
# Preparing an installation USB key

You need a USB key of **16 GB or more** (it will be erased) and the `autounattend.xml` built
for your organization. That file contains secrets: receive it through a private channel and
keep the key with the equipment.

> **The finished key erases the internal disk of any PC that boots from it, without asking.**
> Label it clearly (for example a red sticker "ERASES THE PC").

## On Windows (recommended for volunteers)

1. Download Microsoft's **Media Creation Tool** for Windows 11:
   <https://www.microsoft.com/software-download/windows11> → "Create Windows 11 Installation Media".
2. Run it, accept, choose the language (the one in your profile, e.g. French or English),
   edition *Windows 11*, *64-bit*, then **USB flash drive** and select your key. Wait for the end.
3. Copy `autounattend.xml` to the **root** of the key (next to `setup.exe`). Keep that exact name.
4. Safely eject the key.

## On Linux, with Ventoy (for the technical lead's own key)

Ventoy keeps several ISO files on one key and attaches the answer file to the Windows ISO
through its `auto_install` plugin.

1. Copy the official Windows 11 ISO to the Ventoy partition.
2. Copy `autounattend.xml` to `/ventoy/script/autounattend.xml` on the key.
3. Add an `auto_install` entry to `/ventoy/ventoy.json` (keep the existing entries):

   ```json
   "auto_install": [
     { "image": "/Windows11_Client_x64_fr-fr_xxxxx.iso", "template": "/ventoy/script/autounattend.xml" }
   ]
   ```

   Without `autosel`, Ventoy asks at boot whether to use the template: an accidental boot of
   the Windows ISO does not wipe a PC.
4. On the first boot of each PC with Secure Boot on, enroll the Ventoy key once (blue
   MokManager screen: *Enroll key from disk* → `VTOYEFI` → `ENROLL_THIS_KEY_IN_MOKMANAGER.cer`).
   Linux ISOs that loop back to that screen boot in *grub2 mode*.

## Using the key

1. Plug in the network cable and the power supply.
2. Switch the PC on and open the boot menu (HP: `F9`; Dell: `F12`; Lenovo: `F12`).
3. Choose the USB key. Then wait: about a quarter of an hour, several restarts, nothing to answer.
4. The end screen is **green** (ready), or **red** with the list of problems: check the network
   cable, restart the PC, and call the technical lead if it stays red.
