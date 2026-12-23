# Arch, Fedora and Bazzite

The installer reads `/etc/os-release`, picks a package family (`apt`, `dnf`, `pacman`, `rpm-ostree`) and judges a
host by what it answers before it judges it by what it is called. An rpm-ostree image gets no package
transaction at all: the checks print the command instead.

| family | host packages | status |
|---|---|---|
| Debian / Ubuntu / Pop!_OS | `sudo apt-get install -y curl tar xz-utils zstd libvulkan1 vulkan-tools mesa-vulkan-drivers` | tested: Pop!_OS 24.04, Ubuntu 24.04, Ubuntu 26.04 |
| Arch / EndeavourOS / CachyOS / Garuda / Manjaro | `sudo pacman -S --needed curl tar xz zstd vulkan-icd-loader vulkan-tools mesa` | SteamOS 3.9.5 (Steam Deck LCD, Arch-based, AMD VanGogh/RADV): install, prefix, fonts, DXVK 32/64-bit, Nexon launcher and 16 GiB game client verified with AppImage 1.0.30.1r1; an 84-minute in-world session was monitored (no GPU faults/kicks, no issue-#1 collapse; linear RSS/GTT growth noted, ended on SteamOS auto-suspend). Plain Arch package branches verified with `--check` |
| Fedora Workstation / Kinoite | `sudo dnf install curl tar xz zstd vulkan-loader vulkan-tools mesa-vulkan-drivers` | untested on real hardware; `--check` branches verified |
| Bazzite / Aurora / Silverblue | normally nothing. If `--check` names something: `rpm-ostree install <package>`, then reboot or `--apply-live` | install and play reported working on Bazzite; Aurora / Silverblue untested |

NVIDIA on Arch: `sudo pacman -S nvidia-open`, which registers its own Vulkan ICD. On Fedora: RPM Fusion and
`akmod-nvidia`, or a Bazzite nvidia image, which already carries the driver, the ICD, Mesa, X11 and a modern glibc.

`--check` names the exact set for the box in that family's package names; the installer's minimum is
`curl ca-certs tar xz zstd cabextract` plus the Vulkan loader, the GPU's Vulkan driver and `vulkan-tools`.

## The three facts

- **i386.** The published `wine-12.0rc1-h5` ships `i386-windows` and `x86_64-unix` and no `i386-unix`, so Wine's
  WoW64 layer runs the PE32 client on a 64-bit-only host: no `[multilib]`, no `glibc.i686`. `GE-Proton11-17` and
  other vendor Proton builds do ship `i386-unix`, which links the system 32-bit `libc`, and need them.
  The installer reads the build's own layout and prints that family's words for the missing part.
- **Vulkan.** The host supplies the loader (`libvulkan1` / `vulkan-loader` / `vulkan-icd-loader`) and the ICD for
  the actual GPU (`mesa-vulkan-drivers`, `mesa`, plus `nvidia-utils` on NVIDIA). Everything else — wine, DXVK,
  vkd3d-proton, `nvapi`, ICU, the VC++ dlls, the font files, the prefix layout — is inside the runner download.
- **The runner download is the same everywhere.** `wine-12.0rc1-h5` (123 MB) from the `runner-wine-12.0rc1-h5`
  release into `~/Games/runners`, checked against the published `sha512sum`. The host also needs glibc 2.38+
  (the highest versioned symbol any shipped ELF imports) and X11: the runner ships `winex11.so` only, so a
  Wayland desktop runs the game through XWayland.

Then the same two routes as the main README: `chmod +x Mabinogi-Launcher-x86_64.AppImage` and run it, or
`./Mabinogi-Launcher-x86_64.AppImage cli deps` and `cli install --dir ~/Games/mabinogi`.

## SteamOS / Steam Deck notes (1.0.30.1r1)

- **Read-only root.** SteamOS ships `/usr` read-only (`steamos-readonly enabled`) with its pacman DB under
  `/usr/lib/holo/pacmandb`. The installer now detects that, installs nothing automatically, and prints
  `sudo steamos-readonly disable && sudo pacman -S --noconfirm --needed <pkg>` (then `steamos-readonly enable`).
  Valve image updates reset `/usr`, so a package installed that way can need reinstalling after an update.
  None of that is required for the AppImage path: the AppImage bundles static `busybox` (httpd), and
  `cabextract` is resolved from Steam's compatibility tools (GE-Proton10+ carries one) or a `bsdtar` shim.
  SteamOS ships neither `busybox` nor `cabextract` nor the `webkit` package. The WebKitGTK package on both
  Arch and SteamOS is `webkit2gtk-4.1` (the pre-1.0.30.1r1 fix line printed `webkit`, which does not exist).
- **AppImage window fallback.** `mabi-webview` dlopens GTK3 + WebKitGTK from the host; SteamOS does not
  ship it by default, so without `webkit2gtk-4.1` the launcher falls back to a browser. It now prefers a
  Chromium/Flatpak-Chrome `--app=` standalone window (1120x780, no tabs/address bar), then `xdg-open`, then
  Firefox. For the real dedicated WebKit window install `sudo pacman -S --noconfirm --needed webkit2gtk-4.1`
  (after `sudo steamos-readonly disable`, re-enable afterwards; 36 MiB download / 133 MiB installed on this
  image). The UI header shows the build (`v1.0.30.1r2`).
- **Unified memory is not a 2 GiB card.** Steam Deck sysfs reports a 1024 MiB VRAM carveout
  (`mem_info_vram_total`) while the GPU shares the 16 GiB LPDDR5 (GTT 8 GiB). The installer recognises the
  Deck/APU case and no longer queues the small-card `options lowgpu` preset (it did before 1.0.30.1r1 because
  1024 MiB <= 2048). `status` now reports VRAM/GTT, clocks, temperature and power via amdgpu sysfs instead
  of "nvidia-smi absent".
- **Rotated panel.** Xwayland on the Deck reports `eDP-1 1280x800+0+0 right` with mode name `800x1280 59.93*`.
  `display`/`panel_px` now use the CRTC geometry, so the seeded game size, `options native` and `low_mode`
  are landscape 1280x800 (not 800x1280), and the installer defaults the frame cap to 60 Hz (LCD) or 90 Hz
  (OLED, `Galileo`) even when xrandr is unavailable.
- **Performance probe columns.** `core/start_mabi.sh watch` now appends `client_rss_mb`, `client_swap_mb`,
  `mem_avail_mb`, `zram_mb`, `gpu_vram_mb`, `gpu_gtt_mb`, `gpu_temp_c`, `cpu_ghz`, `psi_mem_some` to its
  CSV, and `gpu_mhz`/`gpu_util` are populated from sysfs on AMD. `bundle` includes DMI, Vulkan driver,
  memory/PSI snapshot and pacman package versions.
- **First live session (84 min, 2026-12-19).** FPS stayed scene-dependent (33–48, capped at the user's 48);
  the client main thread sat at ~99% of one core with no thermal throttle (CPU ~3.5 GHz/70–82 °C). Client RSS
  grew 2958 → 3750 MB and GTT 521 → 773 MiB over ~81 min with only 32 MB swap/6 MB zram and PSI `0.00`; memory
  steps coincided with area loads (major-fault bursts, swapchain/asset activity). No `VK_ERROR_DEVICE_LOST`,
  page faults, reset failures or kicks; `ResetSwapChain` was 42 all at/soon after startup, none later. The
  Steam Deck auto-suspended (S3) at 20:06 and resumed at 20:15; `Client.exe`/BlackCipher exited after wake
  (no runtime error logged) while the launcher survived. Disable auto-suspend for long runs or use
  `systemd-inhibit` if a session must survive idle.
- **Fresh-install D3DX9.** On a fresh folder `play` starts Nexon's launcher before the ~16 GiB client is
  downloaded, so `appdata/D3DX9_43.dll` did not exist yet and the launcher-spawned `Client.exe` loaded Wine's
  builtin `d3dx9_43` — which drags `wined3d`, `opengl32`, `d3dxof` and `d3dcompiler_43` into the same process
  as DXVK's `d3d9` (observed live on the Deck: `/proc/<pid>/maps` showed all of them, 2026-12-19).
  `dll_overrides` now emits `d3dx9_43=native,builtin` until a native copy is in `system32`, and the game's own
  `appdata/D3DX9_43.dll` (2 401 112 B) is preferred the moment it lands. For the already-running session the
  native file was staged into `system32` and `HKCU\Software\Wine\DllOverrides` set to `native,builtin`; the
  next `Client.exe` launch picks it up without another `play`.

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
