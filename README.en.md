# KNUP wireless controller (knup-controle-sem-fio)

[Português](README.md) | **English**

Turns an ordinary USB Wi-Fi adapter with the **MediaTek MT7612U** chip (for example the **KNUP**, USB `0e8d:7612`) into a **wireless Xbox controller receiver** on Windows, instead of Microsoft's official adapter.

Games see a regular Xbox 360 controller. Rumble works. A headset plugged into the controller works too: PC audio goes to the headset and its microphone goes to Windows.

> **Experimental project**, but working: tested with a KNUP adapter and an Xbox One controller (model 1708), one controller at a time. Other MT7612U adapters should work but have not been tested. The program and installer messages are in Portuguese.

## Tested adapter

| | |
|---|---|
| Model | **KNUP** dual-band 802.11ac (AC1200) USB Wi-Fi adapter |
| Chip | MediaTek **MT7612U** (ASIC revision 76120044) |
| USB ID | `0e8d:7612` (rev. 0100) |
| Name in Windows | "802.11ac Wireless LAN Card" (USB reports "802.11ac WLAN") |
| Standards | 802.11a/b/g/n/ac, 2.4 GHz and 5 GHz |
| Interface | USB 3.0. This project sets it to **USB 2.0** on Windows, because in USB 3.0 mode it keeps dropping off |
| Windows Wi-Fi driver | MediaTek `netr28ux` 5.1.26.0 (2016) |
| As an Xbox receiver | official adapter firmware, model 02fe (Microsoft, 2017), loaded only into the chip's memory |
| Tested controller | Xbox One wireless, model 1708 |

Other adapters with the same chip (`0e8d:7612`) should work unchanged. For other chips see [CONTRIBUTING.md](CONTRIBUTING.md): the project is open to adaptations.

## Install

Open **PowerShell** and paste:

```powershell
irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/instalar.ps1 | iex
```

The installer asks for administrator rights and does everything on its own. It takes 10 to 30 minutes depending on your connection and needs about 6 GB of free space.

First run:
1. Open **KNUP Controle** on the Desktop and wait for **"Linux pronto"** (Linux ready).
2. Press **P** in the window and hold the controller's pair button (the small one near the USB port) until the Xbox light blinks fast.
3. Done. Next time, just turn the controller on with the Xbox button.

To quit, close the window. The adapter goes back to being a Windows Wi-Fi adapter. If it doesn't reconnect, unplug it and plug it back in.

## Uninstall

From the Start menu (**Desinstalar KNUP Controle**), from **Settings > Apps**, or from PowerShell:

```powershell
irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/desinstalar.ps1 | iex
```

It removes the VM, the program and the shortcuts, and restores the adapter's original settings. VirtualBox, ViGEmBus and VB-Cable are only removed if this project installed them, and VirtualBox is never removed while it has other VMs.

## How it works

Windows has no driver that uses a Wi-Fi chip as an Xbox controller receiver. Linux does: the [xone/xonedo](https://github.com/jeanbottein/xonedo) driver. So the program does this:

```
Xbox controller ))) MT7612U adapter ──USB──> Linux VM (VirtualBox, headless)
                                               xone driver + Xbox adapter firmware
                                               ponte_xbox.py / ponte_audio.py
                                                    │ UDP (VM's internal network)
                                                    ▼
                                             KnupControle.exe on Windows
                                               ViGEmBus → virtual Xbox 360 controller for games
                                               PC audio → headset / microphone → VB-Cable
```

- When it opens, the program starts the VM and hands the adapter over to it. Meanwhile the adapter **does not work as Wi-Fi**.
- Inside the VM, the xone driver loads the official Xbox adapter firmware (model 02fe) onto the chip. The firmware is **downloaded straight from Microsoft** (Windows Update) during installation. It is not in this repository.
- When it closes, the program wipes the firmware from the chip's memory, gives the adapter back to Windows and saves the VM.

### What the installer changes on your PC

| What | Why |
|---|---|
| [VirtualBox](https://www.virtualbox.org/) (if missing) | Runs Linux with the xone driver |
| [ViGEmBus](https://github.com/nefarius/ViGEmBus) (if missing) | Creates the virtual controller games see |
| [VB-Cable](https://vb-audio.com/Cable/) (if missing) | Brings the headset microphone to Windows; use `CABLE Output` as the microphone. Skip it with `-SemVBCable` |
| VM `knup-controle` (~3 GB) in `%LOCALAPPDATA%\KnupControle` | Official Ubuntu 26.04 cloud image, no password, access only through a local SSH key |
| MT7612U Wi-Fi driver: **Max USB Speed = USB 2.0** and **Selective Suspend off** | In USB 3.0 mode the adapter drops off USB and comes back every few seconds, even as Wi-Fi |

Everything is recorded in `estado.json` so the uninstaller can undo it.

## Requirements

- 64-bit Windows 10 or 11, with an administrator account
- Virtualization enabled in the BIOS (VT-x/AMD-V). Works alongside Hyper-V/WSL, just a little slower
- USB adapter with an MT7612U chip (`0e8d:7612`)
- **Wireless** Xbox One or Xbox Series controller

## Troubleshooting

- **"o adaptador KNUP não foi encontrado"** (adapter not found): is it plugged in? Replug it and open the program again.
- **The controller doesn't connect**: press P and pair it again. Controllers paired with a console or another adapter must be paired again here.
- **Headset audio crackles**: close heavy programs; the VM needs some free CPU.
- **Wi-Fi doesn't come back after closing**: replug the adapter. When wired internet (or phone USB tethering) is active, Windows won't reconnect Wi-Fi on its own; click the network.
- Install log: `%LOCALAPPDATA%\KnupControle\instalacao.log`.

## For developers

| Folder | Contents |
|---|---|
| `windows/` | Windows program (`knup_controle.py`) |
| `vm/` | Bridges that run in the VM and the VM setup script (`provisionar.sh`) |
| `driver/` | [xonedo](https://github.com/jeanbottein/xonedo) driver (commit `cf543d9`) plus one line: the `0e8d:7612` ID in `xone_dongle` |
| `ferramentas/` | `gerar_exe.ps1` (PyInstaller) and `empacotar.ps1` (Releases zip) |

To install from a local copy: `.\instalar.ps1 -Pacote path\knup-controle-sem-fio.zip`.

## Credits and license

- xone driver: [medusalix/xone](https://github.com/medusalix/xone), [dlundqvist/xone](https://github.com/dlundqvist/xone) and [jeanbottein/xonedo](https://github.com/jeanbottein/xonedo), GPL-2.0.
- [ViGEmBus](https://github.com/nefarius/ViGEmBus) and [vgamepad](https://github.com/yannbouteiller/vgamepad); [PyAudioWPatch](https://github.com/s0d3s/PyAudioWPatch); [VB-Cable](https://vb-audio.com/Cable/) (VB-Audio donationware).
- The Xbox adapter firmware belongs to Microsoft and is subject to its [terms of use](https://www.microsoft.com/en-us/legal/terms-of-use). It is not distributed here.

This project is licensed under **GPL-2.0** (see [LICENSE](LICENSE)). It is not affiliated with Microsoft, Xbox, MediaTek or KNUP. "Xbox" is a Microsoft trademark, mentioned only to describe compatibility.
