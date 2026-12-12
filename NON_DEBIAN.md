# Mabinogi on Arch, Fedora and Bazzite — what the host has to supply

Written 2026-12-12 after a Bazzite user asked whether this project runs there. Until launcher **v1.0.19** the
answer was no: `core/install_mabi_debian.sh` read `/etc/os-release`, and anything that was not Debian-family
stopped with *"is not Debian-family; this script only handles apt systems"*. That line is gone. The game's own
requirements turned out to be four things any desktop already has, so the installer now judges a host by what it
*answers* and only then by what it calls it.

Everything below is measured on this box (Pop!_OS 24.04, the published `wine-12.0rc1-h4` runner) unless it says
otherwise. Where a claim comes from a package index or a distribution's docs, that is named.

## 1. What the host actually has to provide

`objdump -p` over every ELF file the published runner ships (`files/lib/wine/x86_64-unix/*.so`, `files/bin/*`)
gives the complete list of libraries wine asks the host for. That is the whole contract:

| what | how the installer checks it | why it is needed | package name (apt / dnf / pacman) |
|---|---|---|---|
| glibc ≥ 2.38 | `ldd --version` compared with 2.38 | the highest versioned symbol any shipped ELF imports is `GLIBC_2.38` — measured on `wine-12.0rc1-h3`, `-h4`, `GE-Proton11-16` and `dwproton-11.0-17`, all four the same | part of the base system |
| `libm`, `libgcc_s` | come with glibc / gcc runtime | same ELF set | base system |
| `libX11`, `libXext` | any desktop session has them | `winex11.so` DT_NEEDED — the runner ships no Wayland backend, so the session is X11 (through XWayland on a Wayland desktop) | base system |
| `libvulkan.so.1` | `ldconfig -p` for the soname | `winevulkan.so` / `win32u.so` dlopen it; DXVK renders through it | `libvulkan1` / `vulkan-loader` / `vulkan-icd-loader` |
| a registered Vulkan driver | any `*.json` in `/usr/share/vulkan/icd.d`, `/etc/vulkan/icd.d` or `/usr/local/share/vulkan/icd.d` | the ICD for the actual GPU: Mesa's or the NVIDIA driver's | `mesa-vulkan-drivers` / `mesa-vulkan-drivers` / `mesa` (+ `nvidia-utils`) |
| `curl`, `tar`, `xz`, `zstd` | `command -v` | the runner tarball and the launcher download | `curl tar xz-utils zstd` / `curl tar xz zstd` / `curl tar xz zstd` |
| `cabextract` | `command -v` | only the DirectX/VC++ fetch and `--vc-verbs`; the default prefix needs neither | `cabextract` / `cabextract` / `cabextract` |
| `vulkan-tools` | `command -v vulkaninfo` | diagnostics only (`install --check`, `status`) | `vulkan-tools` ×3 |
| `busybox` | `command -v` — and the payload bundles its own | the launcher page's httpd. The AppImage and the tarball carry a **statically linked** `usr/bin/busybox` (2 124 608 B) and put it first on `PATH`, so no distro package is needed at all | `busybox` if running from a checkout |
| `libpulse` / `libasound` | not required, and never installed by us | `winepulse.so` / `winealsa.so` are dlopened; every desktop image has one | `libpulse0` / `pulseaudio-libs` / `libpulse` |
| WebKitGTK | `ldconfig -p` for `libwebkit2gtk-4.1.so` — a note, never a failure | only the launcher's own window (`mabi-webview`); otherwise the page opens in the browser | `libwebkit2gtk-4.1-0` / `webkit2gtk4.1` / `webkit2gtk-4.1` |

Everything else the game needs is inside the download, not the distro: wine itself, DXVK and vkd3d-proton, the
VC++ runtime DLLs, the D3D compilers, `nvapi`, the ICU data, the Windows font files and the whole prefix layout.
That is why a read-only gaming image can run this game with **zero** packages layered on top.

`libpng`, `libxml2`, `gstreamer`, `gphoto2`, `sane`, `libpcap`, `libudev` appear in the ELF list too, each in one
nservice that wine loads on demand; none is on the path this game walks, and none has ever been the reason a
session failed here.

## 2. The 32-bit question — why Arch and Fedora no longer need multilib

`NexonLauncherSetup.exe`, `nexon_launcher.exe`, `nexon_client.exe` and `Mabinogi.exe` are all PE32 (only the newer
`Client.exe` is PE32+), so the installer used to require a 32-bit host: multiarch enabled, `libc6:i386`,
`libx11-6:i386`, ten more `:i386` packages, and the 32-bit side of the NVIDIA driver. On RPM systems that means
`glibc.i686`/`libX11.i686`, on Arch a `[multilib]` repository — the single ugliest dependency in the project, and
it is **not needed by the runner this project publishes**:

| build | `files/lib/wine/` layout | needs 32-bit host libs |
|---|---|---|
| `wine-12.0rc1-h3`, `-h4` (published) | `i386-windows` + `x86_64-unix`, **no `i386-unix`** | **no** — Wine's WoW64 layer runs the 32-bit PE images on the 64-bit unix host |
| `GE-Proton11-16-x86_64`, `dwproton-11.0-17-x86_64` | `i386-unix` **and** `i386-windows` | yes — `i386-unix/crypt32.so` → `/lib/i386-linux-gnu/libc.so.6` (measured with `ldd`) |

Proof it runs as claimed, in the verified prefix on the h3 build:

```
core/start_mabi.sh wine 'C:\windows\syswow64\reg.exe' query HKLM\Software\Wine\Drivers
    HKEY_LOCAL_MACHINE\Software\Wine\Drivers
        Audio    REG_SZ    winepulse.drv
```

That is a PE32 image answering through a 64-bit-only host. The installer now reads the build's own layout
(`multilib_check`) and says which case it is:

```
ok  no i386 unix libraries in wine-12.0rc1-h4: the 32-bit PE code runs on the 64-bit host (Wine's WoW64 layer), so this build needs no multilib
```

Point it at GE-Proton and the same stage prints the 32-bit block it always needed, in the words of that box's
family (Debian multiarch, `glibc.i686 libX11.i686`, or "uncomment `[multilib]` in `/etc/pacman.conf`").

## 3. rpm-ostree images: Bazzite, Aurora, Silverblue, Kosmik

Bazzite is not an Arch derivative — it is a **Fedora Atomic** image from Universal Blue: the OS lives in an
ostree deployment, `/usr` is read-only, packages are layered with `rpm-ostree` (its own docs warn that layering
can block updates), and the rest of the software is expected to arrive as Flatpak, AppImage or inside a
`distrobox` container.

The installer detects it with `/run/ostree-booted`, sets `PKG=rpm-ostree`, and **installs nothing**:

```
== 1/6  platform
  ok    Bazzite 42 (KDE Plasma 6; nvidia) x86_64 -- read-only system image, so this installer installs nothing
  ..      the kernel driver, the Vulkan loader and the GPU's Vulkan ICD are already in the image, which is all
  ..      the game needs from the host: the wine build carries its own wine, DXVK, VC++ and font files. Stage 2
  ..      checks the host instead of writing to it and prints the rpm-ostree line for anything genuinely absent.
```

If a check does fail, the printed line is the real command (`rpm-ostree install …`, reboot or `--apply-live`);
the decision to run it stays with the user. For the Bazzite nvidia images the driver, the Vulkan ICD, Mesa,
X11 and a modern glibc are all in the base image, so the expected output is a wall of `ok`.

Three image-specific notes, each one a known failure mode rather than a theory:

- **AppImage.** Bazzite's own docs treat AppImages as first-class (chmod +x and run, Gear Lever for integration).
  If the payload mount is ever refused — SELinux policy, a container, or a missing `fusermount3` — the signature is
  `fusermount: mount failed: Operation not permitted` with nothing written, and the answer is the **tarball next
  to the AppImage** or `APPIMAGE_EXTRACT_AND_RUN=1` / `--appimage-extract-and-run`. Both are the same launcher and
  neither mounts anything. Read a denial with `sudo ausearch -m avc -ts recent`.
- **SELinux is enforcing** on Fedora-family systems, this project's own checks say so and print the fallback above.
  Nothing it installs needs a policy change: the runner and the prefix are data under `$HOME`.
- **ntsync.** `/dev/ntsync` is optional here — every measured session in this project has also played on
  esync/fsync. The kernel driver landed in Linux 6.14, and Fedora 44's change page says the module is pulled in as
  a recommendation for Wine and Steam. On an image that has the module but not the autoload:
  `sudo modprobe ntsync`, then a one-line `/etc/modules-load.d/ntsync.conf`.
- **Wayland.** The runner ships `winex11.so` only, so on a KDE/GNOME Wayland session the game runs through
  XWayland. Every session measured in this project has been on an X11 session or under XWayland on a laptop
  desktop; nobody has logged a Wayland-only session on Bazzite yet.

## 4. Copy-paste per family

Everything below is the host requirement list from §1; the launcher download then does the rest.

```bash
# Arch / EndeavourOS / CachyOS
sudo pacman -S --needed curl tar xz zstd vulkan-icd-loader vulkan-tools mesa
# NVIDIA: sudo pacman -S nvidia-open (the driver registers its own Vulkan ICD)

# Fedora Workstation / Kinoite
sudo dnf install curl tar xz zstd vulkan-loader vulkan-tools mesa-vulkan-drivers
# NVIDIA: enable RPM Fusion, then akmod-nvidia (or use Bazzite's nvidia image, which already has it)

# Bazzite / Aurora / Silverblue: normally nothing at all. If --check names something:
rpm-ostree install <package>      # then reboot, or add --apply-live
```

Then, either route:

```bash
chmod +x Mabinogi-Launcher-x86_64.AppImage && ./Mabinogi-Launcher-x86_64.AppImage   # the page
./Mabinogi-Launcher-x86_64.AppImage cli deps                                        # what is missing, in words
./Mabinogi-Launcher-x86_64.AppImage cli install --dir ~/Games/mabinogi               # the same install, no page
```

`cli deps` runs the checks above; `cli install` is stage 1-6 of the installer with the same checks and the same
sudo prompt (it asks for the password in a window when started from the desktop, or in the terminal when started
from one).

## 5. What no amount of packaging fixes

- **arm64 hosts.** Every build we publish is x86_64. A Box64/FEX session draws the launcher's frame and never the
  page; the stage-1 architecture check says so instead of letting someone discover it after a 340 MB download.
- **glibc below 2.38** — Debian 12 (2.36), Ubuntu 22.04 (2.35), Fedora 38 and older. 2.38 or newer means
  Ubuntu 23.10+, Debian 13+, Fedora 39+, any Arch install from 2024 on. We publish no build compiled against an
  older glibc; `build/wine12-h1.sh` is the recipe for one.
- **A GPU driver older than DXVK 3.x's own minimum** (NVIDIA 575.51.02; Kepler cards belong on DXVK 1.10.3) or a
  box whose only Vulkan device is a software one (`llvmpipe`): the installer names both, because the symptom is a
  launcher window, a DXVK HUD at 0.2 fps and no login page — which looks like a prefix problem and is not one.
- **AMD/Intel GPUs are untested project-wide.** Every session measured here has been on NVIDIA. The code applies
  no vendor filter on a non-NVIDIA box, and the *low-GPU* preset (`options lowgpu`) is what carried the 2 GiB
  Maxwell card through character select — but nobody has played Mabinogi to completion on Radeon or Arc.

## 6. Overrides, and how these branches were tested without the hardware

```
MABI_PKG=apt|dnf|pacman|rpm-ostree    judge this box by that family's names (and the way the map is tested)
MABI_OS_RELEASE=/path/to/os-release   read that file instead of /etc/os-release
MABI_OSTREE_MARK=/path                treat that file's presence as "this is an rpm-ostree image"
```

Tested on the Debian box with those hooks (`--check` only, nothing mutated): the apt path re-verified against a
pre-change capture — same verdicts, plus the new glibc line, and the three i386 lines replaced by the WoW64 line.
A Fedora 43 `os-release` prints the dnf wording and the same `ok` set; a Bazzite `os-release` with the ostree mark
prints the read-only-image branch; an Arch `os-release` with `MABI_PKG=pacman` prints the pacman wording, and with
`MABI_RUNNER=GE-Proton11-16-x86_64` it stops at exactly one named problem, *"a build with an i386 unix side needs
the [multilib] repository"*, exit 1.

**Not yet tested: a real install-and-play on Arch, Fedora or Bazzite hardware.** The branches are exercised, the
requirement list is derived from the shipped binaries rather than guessed, and the i386 conclusion is proven in a
prefix that plays today — but the first Fedora/Arch/Bazzite session is still the missing data point, and a report
from one (which lines printed `FAIL`, and what the launcher drew) is the most useful thing anyone reading this can
send back.
