/* smbios_dump.c -- what a process actually sees in the raw SMBIOS table.
 *
 * GetSystemFirmwareTable('RSMB') hands out the firmware table without going through any registry
 * consumer, so it is the one place the identity work has to stand on its own terms. This prints the
 * prologue, then every structure with its strings, so the table can be compared with what a real
 * machine of the claimed model reports.
 *
 *   i686-w64-mingw32-gcc -O2 -static smbios_dump.c -o smbios_dump.exe
 *   WINEPREFIX=... wine C:\\windows\\tmp\\smbios_dump.exe
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#define RSMB 0x52534D42   /* 'RSMB' as the SDK spells it: first character in the high octet */

/* Print the text area that follows a structure's formatted area. */
static void strings( const BYTE *s, unsigned formatted, unsigned avail )
{
    for (unsigned i = formatted; i < avail;)
    {
        if (!s[i])
        {
            if (i + 1 >= avail || !s[i + 1]) return;
            i++;
            continue;
        }
        printf( "        str: %s\n", (const char *)s + i );
        i += (unsigned) strlen( (const char *)s + i ) + 1;
    }
}

int main(void)
{
    const BYTE *p;
    unsigned seen = 0;
    DWORD n = GetSystemFirmwareTable( RSMB, 0, NULL, 0 );

    printf( "GetSystemFirmwareTable('RSMB') size query -> %lu bytes\n", (unsigned long)n );
    if (!n) { printf( "  nothing handed out (last error %lu)\n", GetLastError() ); return 1; }
    BYTE *buf = malloc( n );
    DWORD got = buf ? GetSystemFirmwareTable( RSMB, 0, buf, n ) : 0;
    if (!got) { printf( "  read failed (last error %lu)\n", GetLastError() ); return 1; }

    if (got > 31 && !memcmp( buf, "_SM_", 4 ))
    {
        /* A Windows answer: the 31-byte entry point area, then (32-bit mode) the 15-byte intermediate
         * anchor, then the structures. */
        printf( "entry point _SM_: SMBIOS %u.%u, structures %u, structured area %u bytes\n",
                buf[5], buf[6], buf[26] | (buf[27] << 8), buf[28] | (buf[29] << 8) | (buf[30] << 16) );
        p = buf + 32;
        if (got > 47 && !memcmp( p, "_DMI_", 5 ))
        {
            printf( "intermediate anchor _DMI_ at +32\n" );
            p += 15;
        }
    }
    else if (got > 8 && buf[1] >= 2 && buf[1] <= 3)
    {
        /* Wine's answer: an 8-byte prologue (calling method, major, minor, revision, DWORD length) and then
         * the structures. No _SM_ entry point, no _DMI_ anchor - not the shape Windows hands back. */
        printf( "prologue (Wine layout): SMBIOS %u.%u revision %u, calling method %u, structured area %u bytes;"
                " no _SM_ entry point\n", buf[1], buf[2], buf[3], buf[0],
                buf[4] | (buf[5] << 8) | (buf[6] << 16) );
        p = buf + 8;
    }
    else
    {
        printf( "unrecognised layout, first 16 bytes:" );
        for (unsigned i = 0; i < 16 && i < got; i++) printf( " %02x", buf[i] );
        printf( "\n" );
        return 1;
    }

    while (p + 4 <= buf + got)
    {
        unsigned t = p[0], len = p[1];
        if (!len) break;
        unsigned text = len;
        while (text + 1 < (unsigned)(buf + got - p) && (p[text] || p[text + 1])) text++;
        printf( "  type %-2u handle %04x  %2u B formatted, %u B text\n", t, p[2] | (p[3] << 8), len, text - len );
        if (t == 0 && len >= 0x0a)
            printf( "        bios: vendor str%u version str%u release-date str%u rom %u KB\n",
                    p[4], p[5], p[8], p[9] );
        if (t == 1 && len >= 0x09)
        {
            printf( "        system: manufacturer str%u product str%u version str%u serial str%u",
                    p[4], p[5], p[6], p[7] );
            if (len >= 0x0b) printf( ", sku str%u family str%u", p[10], p[11] );
            printf( "\n        UUID:" );
            for (unsigned i = 0; i < 16 && 8 + i < len; i++) printf( " %02x", p[8 + i] );
            printf( "\n" );
        }
        if (t == 2 && len >= 0x08)
            printf( "        baseboard: manufacturer str%u product str%u version str%u serial str%u\n",
                    p[4], p[5], p[6], p[7] );
        if (t == 3 && len >= 0x09)
            printf( "        chassis: type %u version str%u serial str%u\n", p[5], p[8], len >= 0x07 ? p[7] : 0 );
        if (t == 4 && len >= 0x16)
            printf( "        processor: socket str%u type %u cores %u speed %u MHz\n",
                    p[5], p[12], len >= 0x28 ? p[0x28] : 0, p[0x14] | (p[0x15] << 8) );
        if (t == 16 && len >= 0x17)
            printf( "        memory device: type %u size %u MB\n", p[0x12], p[0x0c] | (p[0x0d] << 8) );
        strings( p, len, (unsigned)(buf + got - p) );
        p += text + 2;
        seen++;
    }
    printf( "decoded %u structures from a %lu byte answer\n", seen, (unsigned long)got );
    free( buf );
    return 0;
}
