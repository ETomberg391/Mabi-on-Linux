# **Mabinogi on Linux Guide**

One solution, one download. The [Mabi-on-Linux](https://github.com/ETomberg391/Mabi-on-Linux) launcher installs a
patched Wine build and a prefix that answers as one consistent Windows machine, then starts the game through Nexon's own
launcher. Click Install, log in to the patcher, download the client, click Run.

**Why only this method now:** every other route — Lutris, Heroic, Bottles, Steam/Proton, umu, your system's Wine —
runs an unpatched Wine, and those sessions are cut by Nexon Game Security, usually within 5–25 minutes. The builds
those launchers pick (wine-GE, sys-wine, Proton-GE, UMU) carry none of the identity, SMBIOS or environment patches
this project's runner carries, so they are listed here as history only.

## What you need

| | |
|---|---|
| OS | x86_64 Linux with glibc 2.38 or newer: Ubuntu 24.04+, Ubuntu 26.04, Pop!_OS 24.04, Debian 13+, Fedora 39+, Arch and images (Bazzite, Aurora, Silverblue) |
| CPU arch | x86_64 only. No arm64 build (Box64/FEX does not work) |
| Graphics | a Vulkan driver for your GPU. DXVK 3.x is inside the runner, whose NVIDIA minimum is driver 575.51.02 |
| Display | X11, or Wayland through XWayland |
| Disk | ~16 GB game client + ~1.5 GB runner; keep 40 GB free |
| RAM | 16 GB on every box measured here |

Tested install-and-play: Pop!_OS 24.04, Ubuntu 24.04, Ubuntu 26.04 (all NVIDIA), and one Bazzite report. AMD and
Intel GPUs have not been tested by us yet.

## Install

1. Download `Mabinogi-Launcher-x86_64.AppImage` from the
   [releases page](https://github.com/ETomberg391/Mabi-on-Linux/releases).
2. Right-click it → Permissions → allow executing, or in a terminal:
   `chmod +x Mabinogi-Launcher-x86_64.AppImage`
3. Run it, press **Install**. It fetches the runner archive (sha512-checked), builds the prefix, adds the Microsoft
   font faces the login page needs, installs Nexon's launcher and asks one question: where the game folder goes
   (default `~/Games/mabinogi`).
4. Press **Run the game**. Log in to the patcher, set the install path it offers, let it download ~16 GB, then
   click Play. Nothing else to configure.

The installer touches no system Wine, needs no Lutris/Heroic/Bottles, no Python, and no 32-bit system libraries.
Nexon's launcher and the game client are downloaded from Nexon's own CDN on your machine, and NGS runs inside your
prefix exactly as it does on Windows. We are not affiliated with Nexon.

### On a non-Debian system

The installer reads `/etc/os-release` and uses your family's package manager (`apt`, `dnf`, `pacman`, `rpm-ostree`).
On rpm-ostree images (Bazzite, Aurora, Silverblue) it normally installs nothing at all — the system already carries
the Vulkan driver and X11 — and where something is missing it prints the `rpm-ostree install …` line for you.
Details: [NON_DEBIAN.md](https://github.com/ETomberg391/Mabi-on-Linux/blob/main/NON_DEBIAN.md).

## Worth knowing in the launcher

- **Settings → frame cap** defaults to your panel's refresh rate. On a small GPU card, cap at 60.
- **Settings → FPS overlay** gives a DXVK fps counter in game; no MangoHud needed. If the numbers go haywire, that
  is the patcher window repainting — close the patcher after the game starts and the overlay is steady.
- **Health tab** shows wine build, DXVK, GPU reporting, cap, and the panel mode/refresh it detected.
- **Diagnostics** has the read-only tools: Diagnose, Kick report, Make report bundle. The bundle is one tar.gz with
  the logs and versions; it is what to attach when asking for help.
- **Machine identity** picks which real machine the prefix answers as. The install already drew one for you (it prints
  which at the end), and the default rotates one per game folder; if Nexon ever starts blocking an identity, pick
  another and re-launch.

## Potential issues

### Blank or frozen login page

Almost always fonts, not graphics: the page asks for `Arial`, `Times New Roman`, `Courier New` and `Georgia` by
name, and a prefix that cannot answer them paints nothing you can click. Press **Diagnose**, then
`core/install_mabi_debian.sh --fonts` and `core/start_mabi.sh registry` if it names them. Renaming Liberation or
Noto font files does not help — the name inside the file is what is matched. A box whose only Vulkan device is
`llvmpipe`, or whose NVIDIA driver is older than 575.51.02, gives the same blank page with a HUD at 0.2 fps; the
Health tab names that.

### Freezes, or the game dies when entering the world

On smaller cards this is a GPU fault (`Xid 13`), not Nexon. `core/start_mabi.sh status` and the Health pill say so,
and `core/start_mabi.sh options lowgpu` trims the draw distance and the special-effect entities that trigger it.

### Kicked by Nexon Game Security

The session ends with NGS's own dialog, game and chat sockets cut within a few seconds. The patched runner answers the
Windows device and firmware surfaces upstream Wine leaves unimplemented, and our longest sessions have moved from
minutes to hours on it — but nothing
here claims the kick is solved, and no timeline can be promised. If you are cut, open **Diagnostics → Kick report**
and **Make report bundle**, and send the file.

### The launcher offers to install DirectX or VC++

After the client download, `Play` normally runs the launcher's own DirectX and VC++ 2010 installers. Those cannot
finish under Wine, so the window just sits there. The install seals the registry keys that tell the launcher those
prerequisites are present (`start_mabi.sh prereq` reports and re-seals them, and the install does it on a fresh
prefix), so with a current launcher and prefix you should never see that window. If it appears anyway, press
**Cancel**, run `core/start_mabi.sh prereq` and `core/start_mabi.sh directx --check` in a terminal, and start again.

### Frame rate drops when new objects appear

One shader compile per new effect. It settles after the first few minutes in an area; the compiled cache is kept in
the prefix (`C:\users\<user>\AppData\Local\dxvk`) and survives a restart, so the second visit to an area is
smooth. A cap set to your panel refresh keeps the spikes smaller.

### Camera goes wild when right-click dragging

Seen on the old wine-GE builds other launchers use. Not reproduced on `wine-12.0rc1-h5`; if it happens on it,
report it with the diagnostics bundle.

### Running inside a virtual machine

Not tested and not recommended. This prefix answers with a retail machine's BIOS, board and storage values; a VM's
virtualised hardware and missing GPU are a different question, and NGS has never been reported as happy
with VMs.

### MangoHud / Gamescope

Not needed and not used here: the fps overlay and the frame cap come from DXVK inside the runner. MangoHud layered
on top is what caused the immediate crashes on Lutris, and none of our measurements use it.

### Kernel, fsync, ntsync

No patched kernel and no TKG/Sentry kernel is required. `/dev/ntsync` is used when the kernel provides it (
`sudo modprobe ntsync`), and every measured session has also played fine on esync/fsync without it.

## The old methods (kept for reference)

These are what the guide recommended before, and all of them now end in NGS cuts because they run stock Wine
builds: Lutris (wine-GE / UMU), Heroic Launcher (UMU / Proton), Bottles (sys-wine / wine-GE), Steam with Proton
directly, and Nexon's launcher installed under your `~/.wine` system prefix. Do not use a system prefix for this
game: our installer keeps everything inside `~/Games/mabinogi/pfx`, so nothing is shared with anything else and
`Stop` tears the whole session down.

*Old videos and the community compatibility sheet, still useful for hardware coverage (which cards, which distros),
just not for the method:*

* [Linux Mabinogi List (community sheet)](https://docs.google.com/spreadsheets/d/1N1pmebaN5QRPctpX7txTq7X4RONYF2ux337Y6-sQL2k)
* [Mabinogi on Linux Guide (PopOS 24.04, Lutris)](https://youtu.be/ioEpTjb0m3o)
* [Mabinogi - Mabi on Linux test (Bottles app, PopOS 22.04)](https://youtu.be/_FphEg1Uz8I)

## Choosing a distro

The launcher works on all of these, so pick for your hardware and taste, not for Mabinogi:

| | |
|---|---|
| Ubuntu / Kubuntu 24.04, 26.04 | the default beginner choice, tested here |
| Pop!_OS 24.04 | tested here; NVIDIA images ship the driver and the Vulkan ICD |
| Bazzite / Aurora / Silverblue | read-only system, automatic updates, NVIDIA images carry everything; rpm-ostree only for extra packages |
| Debian 13, Linux Mint | lighter and stable; Debian 12 is too old (glibc 2.36) |
| Arch, EndeavourOS, CachyOS | rolling, newest drivers; installs via `pacman`, not yet run on real hardware by us |
| Fedora Workstation | RPM Fusion for the NVIDIA driver; not yet run on real hardware by us |
| Any distro on Wayland | runs through XWayland |

Older GPU or low RAM: cap the frame rate at 60 and use the `lowgpu` preset. Anything with glibc under 2.38
(Debian 12, Ubuntu 22.04, Fedora 38 and older) cannot run the published runner.

## Contributing

Report on [GitHub issues](https://github.com/ETomberg391/Mabi-on-Linux/issues) or to me on Discord (Dundell2). For
anything that broke, attach the file from **Diagnostics → Make report bundle**; for a kick, say how long the session
lasted. Please include OS and version, GPU and driver version, and your username (or stay anonymous) — that is the
same information the old compatibility sheet asked for. Results go in the Linux Mabinogi List sheet
([docs on Google](https://docs.google.com/spreadsheets/d/1N1pmebaN5QRPctpX7txTq7X4RONYF2ux337Y6-sQL2k)); a
plain-text copy of it is `docs/linux-list.csv`.

**Author:** Dundell2 — **Additional credit:** jinwk00
