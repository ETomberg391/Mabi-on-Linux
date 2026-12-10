# Machine profiles - what a prefix answers for "what computer is this".
#
# One file per machine, same KEY=VALUE form as identity.env, and identity_write consumes exactly the
# SMBIOS_* names identity_gen already writes. The per-unit half (UUID, system/chassis serial, hostname,
# disk serial, volume serial, MACs, the Windows version lines) is generated per prefix and is NOT in
# these files: two prefixes sharing a profile must not answer with the same UUID.
#
# Rules a profile has to keep, all of them measured, see STATUS.md and core/README.md:
#   - MATCH_CPU is a regex matched against the prefix's CentralProcessor string. A 2019 Intel laptop
#     board next to a Ryzen CPU is a louder tell than Wine's own default table, so `identity use`
#     refuses a profile that disagrees with the CPU unless MABI_IDENTITY_FORCE=1 is set.
#   - The board, the BIOS vendor and the BIOS date have to be one machine. The patched wineboot writes
#     SMBIOS_SystemBiosDate/SMBIOS_SystemBiosVersion into HARDWARE\DESCRIPTION\System as well, which is
#     where the epoch date used to sit next to a 2019 board.
#   - Model names are never invented. A model is shared by every unit that shipped with it; an invented
#     combination is a tell by itself. The BIOS version strings below are plausible for the model rather
#     than verified against a real unit - that is the one thing in these files that is not true.
#
# `identity list` shows these; `identity use NAME` applies one; `identity new NAME` copies the identity
# this prefix currently answers with into $GAMEDIR/identities/NAME.env, where you can edit it.
