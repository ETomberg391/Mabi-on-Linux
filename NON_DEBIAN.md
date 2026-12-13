# Arch, Fedora and Bazzite

The installer reads `/etc/os-release`, picks a package family (`apt`, `dnf`, `pacman`, `rpm-ostree`) and judges a
host by what it answers before it judges it by what it is called. An rpm-ostree image gets no package
transaction at all: the checks print the command instead.

| family | host packages | status |
|---|---|---|
| Debian / Ubuntu / Pop!_OS | `sudo apt-get install -y curl tar xz-utils zstd libvulkan1 vulkan-tools mesa-vulkan-drivers` | tested: Pop!_OS 24.04, Ubuntu 24.04, Ubuntu 26.04 |
| Arch / EndeavourOS / CachyOS / Garuda / Manjaro | `sudo pacman -S --needed curl tar xz zstd vulkan-icd-loader vulkan-tools mesa` | untested on real hardware; `--check` branches verified |
| Fedora Workstation / Kinoite | `sudo dnf install curl tar xz zstd vulkan-loader vulkan-tools mesa-vulkan-drivers` | untested on real hardware; `--check` branches verified |
| Bazzite / Aurora / Silverblue | normally nothing. If `--check` names something: `rpm-ostree install <package>`, then reboot or `--apply-live` | install and play reported working on Bazzite; Aurora / Silverblue untested |

NVIDIA on Arch: `sudo pacman -S nvidia-open`, which registers its own Vulkan ICD. On Fedora: RPM Fusion and
`akmod-nvidia`, or a Bazzite nvidia image, which already carries the driver, the ICD, Mesa, X11 and a modern glibc.

`--check` names the exact set for the box in that family's package names; the installer's minimum is
`curl ca-certs tar xz zstd cabextract` plus the Vulkan loader, the GPU's Vulkan driver and `vulkan-tools`.

## The three facts

- **i386.** The published `wine-12.0rc1-h4` ships `i386-windows` and `x86_64-unix` and no `i386-unix`, so Wine's
  WoW64 layer runs the PE32 client on a 64-bit-only host: no `[multilib]`, no `glibc.i686`. `GE-Proton11-16` and
  other vendor Proton builds do ship `i386-unix`, which links the system 32-bit `libc`, and need them.
  The installer reads the build's own layout and prints that family's words for the missing part.
- **Vulkan.** The host supplies the loader (`libvulkan1` / `vulkan-loader` / `vulkan-icd-loader`) and the ICD for
  the actual GPU (`mesa-vulkan-drivers`, `mesa`, plus `nvidia-utils` on NVIDIA). Everything else — wine, DXVK,
  vkd3d-proton, `nvapi`, ICU, the VC++ dlls, the font files, the prefix layout — is inside the runner download.
- **The runner download is the same everywhere.** `wine-12.0rc1-h4` (134 MB) from the `runner-wine-12.0rc1-h4`
  release into `~/Games/runners`, checked against the published `sha512sum`. The host also needs glibc 2.38+
  (the highest versioned symbol any shipped ELF imports) and X11: the runner ships `winex11.so` only, so a
  Wayland desktop runs the game through XWayland.

Then the same two routes as the main README: `chmod +x Mabinogi-Launcher-x86_64.AppImage` and run it, or
`./Mabinogi-Launcher-x86_64.AppImage cli deps` and `cli install --dir ~/Games/mabinogi`.

## Known walls

- **arm64.** Every published build is x86_64. A Box64/FEX session draws the launcher's frame and never the page;
  the architecture check says so before a ~340 MB download.
- **glibc below 2.38** — Debian 12 (2.36), Ubuntu 22.04 (2.35), Fedora 38 and older. No build is published
  against an older glibc; `build/wine12-h1.sh` is the recipe for one.
- **A driver older than DXVK 3.x's own minimum** (NVIDIA 575.51.02; Kepler cards belong on DXVK 1.10.3), or a box
  whose only Vulkan device is `llvmpipe`. The symptom is a launcher window, a DXVK HUD at 0.2 fps and no login
  page, which looks like a prefix problem and is not one.
- **AppImage mount refused** — SELinux policy, a container, a missing `fusermount3`. The signature is
  `fusermount: mount failed: Operation not permitted` with nothing written. Use the release tarball or
  `APPIMAGE_EXTRACT_AND_RUN=1`; read a denial with `sudo ausearch -m avc -ts recent`.
- **SELinux is enforcing** on Fedora-family systems. Nothing installed here needs a policy change: the runner and
  the prefix are data under `$HOME`.
- **`/dev/ntsync` is optional** — every measured session has also played on esync/fsync. Where the module exists
  but does not load: `sudo modprobe ntsync`, then one line in `/etc/modules-load.d/ntsync.conf`.
- **AMD and Intel GPUs are untested project-wide**, as is any Wayland-only session.

The family branches were exercised on a Debian box with `MABI_PKG=apt|dnf|pacman|rpm-ostree`,
`MABI_OS_RELEASE=<file>` and `MABI_OSTREE_MARK=<file>`, `--check` only. Bazzite now has one real install-and-play
report: the runner and prefix installed, the patcher logged in and the game ran. Arch and Fedora are still the
missing data points — which lines printed `FAIL`, and what the launcher drew. `notes/` holds the measurements
behind the requirement list.
