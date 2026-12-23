# Machine profiles - what a prefix answers for "what computer is this".
#
# One file per machine, same KEY=VALUE form as identity.env, and identity_write consumes exactly the
# SMBIOS_* names identity_gen already writes. The per-unit half (UUID, system/chassis serial, hostname,
# disk serial, volume serial, MACs, the Windows version lines) is generated per prefix and is NOT in
# these files: two prefixes sharing a profile must not answer with the same UUID.
#
# Rules a profile has to keep, all of them measured, see notes/STATUS.md and core/README.md:
#   - MATCH_CPU is a regex matched against the prefix's CentralProcessor string. A 2019 Intel laptop
#     board next to a Ryzen CPU is a louder mismatch than Wine's own default table, so `identity use`
#     refuses a profile that disagrees with the CPU unless MABI_IDENTITY_FORCE=1 is set.
#   - The board, the BIOS vendor and the BIOS date have to be one machine. The patched wineboot writes
#     SMBIOS_SystemBiosDate/SMBIOS_SystemBiosVersion into HARDWARE\DESCRIPTION\System as well, which is
#     where the epoch date used to sit next to a 2019 board.
#   - Model names are never invented. A model is shared by every unit that shipped with it; an invented
#     combination is inconsistent by itself. The BIOS version strings below are plausible for the model rather
#     than verified against a real unit - that is the one thing in these files that is not true.
#
# `identity list` shows these; `identity use NAME` applies one; `identity new NAME` copies the identity
# this prefix currently answers with into $GAMEDIR/identities/NAME.env, where you can edit it.
#
# Which profile a first run draws (since 2026-12-11): the shipped one whose MATCH_CPU agrees with the CPU this
# prefix reports. Before that the default was one fixed machine, so a 2014-era Haswell laptop answered with a
# 2019 GIGABYTE AERO 15 BIOS next to a `Family 6 Model 60` identifier - the exact contradiction `identity use`
# refuses when a person picks it. aero15-2019 stays the fallback, so a CPU nothing matches still gets a complete
# table from a real model rather than none. `MABI_IDENTITY=NAME` overrides the choice, and a prefix whose
# identity.env already has a PROFILE line keeps it: this only decides what a first run draws.
#
#   Intel64 Family 6 Model 60  (Haswell mobile: i7-4x00HQ/MQ, i7-4675T, i7-4785T)  -> dell-precision-m4800
#   Intel64 Family 6 Model 158 (Coffee Lake-H: i7-8750H, i7-9750H)                 -> aero15-2019
#   Family 23 Model 3x         (Zen+ / Zen2 mobile: Ryzen 4600H, 4800H)            -> asus-tuf-a15-zen2
#   Family 25 Model 3x         (Zen3 desktop: Ryzen 5600, 5800X)                   -> asrock-b550m-zen3
