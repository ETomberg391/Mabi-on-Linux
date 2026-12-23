/* smbscan.c -- what GetSystemFirmwareTable("RSMB") actually hands a Windows process.
 * Wine's answer is its own 8-byte prologue followed by the SMBIOS structures (no "_SM_" entry area):
 * prologue { BYTE calling_method, major, minor, revision; DWORD length; }, then structures whose
 * header is { BYTE type; BYTE length; WORD handle; } so the walk starts at 8 and length is byte 1.
 * Every counted string is printed, in order, since that is what a client hashes into a fingerprint.
 * Build: x86_64-w64-mingw32-gcc -O2 -s -Wno-multichar -o smbscan64.exe smbscan.c
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RSMB 0x52534D42 /* 'R','S','M','B' byte order: the provider value Wine's system.c matches on */

/* Wine emits a counted string only when its value is non-empty (ADD_STR), so the numbering a client
 * sees is over present strings; print them in order instead of assuming spec indexes. */
static void dump_strings(const BYTE *rec)
{
    const char *p = (const char *)rec + rec[1];
    int n = 0;
    while (*p)
    {
        printf("    str[%d]           %s\n", ++n, p);
        p += strlen(p) + 1;
    }
}

static void dump_uuid(const BYTE *rec)
{
    int i;
    if (rec[1] < 25) { printf("    (no UUID field: formatted len %u)\n", rec[1]); return; }
    printf("    UUID            ");
    for (i = 0; i < 16; i++) printf("%02x%s", rec[8 + i], i == 15 ? "\n" : ":");
}

int main(void)
{
    UINT tables, size, got;
    BYTE *buf, *p, *end;
    unsigned img;
    int i, id;

    tables = EnumSystemFirmwareTables(RSMB, NULL, 0);
    printf("EnumSystemFirmwareTables(RSMB): %u table(s)\n", tables);

    size = 1 << 20;
    if (!(buf = malloc(size))) return 1;
    for (id = 0; id < 3; id++)
    {
        if ((got = GetSystemFirmwareTable(RSMB, id, buf, size))) break;
        printf("GetSystemFirmwareTable(RSMB, %d) -> 0  lasterr %u\n", id, (unsigned)GetLastError());
    }
    if (id >= 3) { printf("no table for ids 0..2\n"); return 1; }
    if (got < 9) { printf("truncated\n"); return 1; }

    img = buf[4] | (buf[5] << 8) | (buf[6] << 16) | (buf[7] << 24);
    printf("GetSystemFirmwareTable(RSMB, %d) -> %u bytes: calling_method %u, SMBIOS v%u.%u rev %u, "
           "structure area %u B\n", id, got, buf[0], buf[1], buf[2], buf[3], img);

    p = buf + 8;
    end = buf + (8 + img <= got ? 8 + img : got);
    printf("--- structures ---\n");
    while (p + 4 < end && p[0] != 127)
    {
        int len = p[1];
        const char *type = "?";
        switch (p[0]) { case 0: type = "BIOS"; break; case 1: type = "SYSTEM"; break;
            case 2: type = "BOARD"; break; case 3: type = "CHASSIS"; break;
            case 4: type = "CPU"; break; case 32: type = "BOOT"; break;
            case 127: type = "END"; break; }
        printf("type %-3u %-7s handle %5u formatted len %3u\n", p[0], type, p[2] | (p[3] << 8), len);
        switch (p[0])
        {
        case 0: printf("    (string order: vendor, bios version, release date)\n"); break;
        case 1: printf("    (string order: manufacturer, product, version, serial, SKU, family)\n");
                dump_uuid(p); break;
        case 2: printf("    (string order: vendor, name, version, serial)\n"); break;
        case 3: printf("    (string order: vendor, version, serial, asset tag)\n"); break;
        case 4: printf("    (string order: socket, manufacturer, version)\n"); break;
        }
        dump_strings(p);
        p += len;
        while (p + 1 < end && !(p[0] == 0 && p[1] == 0)) p++;
        p += 2;
    }
    printf("stopped at type %u%s\n", p < end ? p[0] : 999, (p < end && p[0] == 127) ? " (END)" : "");
    printf("--- raw head ---\n");
    for (i = 0; i < 48 && i < (int)got; i++) printf("%02x ", buf[i]);
    printf("\n");
    return 0;
}
