/* d3d9info.c -- what the Direct3D 9 path tells the application about the display adapter.
 *
 * Client.exe is a 32-bit D3D9 process, so this - not DXGI - is the adapter description the game itself
 * reads, and DXVK's d3d9.hideNvidiaGpu / d3d9.hideIntelGpu switches act on that path separately from the
 * dxgi.* ones. It answers the question the GPU A/B raises: with the real card *not* hidden, does anything
 * Linux-shaped (a Mesa/Vulkan driver string, a synthetic INF name) reach the application?
 *
 * It deliberately does NOT trust one struct definition. mingw-w64 and Wine's d3d9types.h declare
 * D3DADAPTER_IDENTIFIER9 as Driver[512], Description[512], DeviceName[32], DriverVersion, then the four
 * id DWORDs, GUID DeviceIdentifier, WHQLLevel; the MS SDK also carries DriverLL/DriverLH before those
 * DWORDs, and a game built with MS headers reads at those offsets. d3d9.dll here is DXVK's own, so which
 * layout it writes is a fact to observe, not to assume: the buffer is filled through a large scratch
 * block, printable runs are dumped with their offsets, and the id DWORDs are located by searching for
 * the vendor id instead of assuming where it sits.
 *
 * Build: i686-w64-mingw32-gcc -O2 -static -o d3d9info32.exe d3d9info.c -ld3d9
 * Run:   WINEPREFIX=... DXVK_LOG_LEVEL=info wine d3d9info32.exe
 */
#include <windows.h>
#include <d3d9.h>
#include <stdio.h>
#include <string.h>

#ifndef D3D_SDK_VERSION
#define D3D_SDK_VERSION 32
#endif

#define SCRATCH 2048
/* Field map to inspect: Driver[512] @0, Description[512] @512, DeviceName[32] @1024, DriverVersion @1056,
 * then the id DWORDs at @1064 (mingw/Wine layout) or @1080 (MS SDK, which inserts DriverLL/DriverLH).
 * 1216 covers both, so nothing a check could read sits outside what is dumped. */
#define STRMAX  1216

static void dump_strings(const unsigned char *b, size_t n)
{
    size_t i = 0, start;
    while (i < n) {
        while (i < n && !(b[i] >= 0x20 && b[i] < 0x7f)) i++;
        start = i;
        while (i < n && b[i] >= 0x20 && b[i] < 0x7f) i++;
        if (i - start >= 4) printf("              @%-5u \"%.*s\"\n", (unsigned) start, (int)(i - start), (const char *) b + start);
    }
}

int main(void)
{
    IDirect3D9 *d = Direct3DCreate9(D3D_SDK_VERSION);
    UINT n, i;

    if (!d) { printf("Direct3DCreate9(%d) returned NULL\n", D3D_SDK_VERSION); return 1; }

    n = IDirect3D9_GetAdapterCount(d);
    printf("adapters reported by D3D9: %u   (D3D_SDK_VERSION %d, %s)\n", n, D3D_SDK_VERSION,
           sizeof(void *) == 8 ? "x86_64" : "i386");

    for (i = 0; i < n; i++) {
        static unsigned char buf[SCRATCH];
        D3DDISPLAYMODE mode;
        memset(buf, 0, sizeof buf);

        if (FAILED(IDirect3D9_GetAdapterIdentifier(d, i, 0, (D3DADAPTER_IDENTIFIER9 *) buf))) {
            printf("adapter %u: GetAdapterIdentifier failed\n", i);
            continue;
        }
        printf("adapter %u: what D3D9 was handed (%d of %d bytes inspected)\n", i, STRMAX, SCRATCH);
        dump_strings(buf, STRMAX);

        /* Locate the vendor DWORD rather than trusting an offset: a layout difference between the two
         * known D3DADAPTER_IDENTIFIER9 definitions moves the id block by 16 bytes. */
        for (size_t off = 0; off + 16 <= STRMAX; off += 4) {
            DWORD v;
            memcpy(&v, buf + off, 4);
            if (v == 0x10de || v == 0x1002 || v == 0x8086) {
                DWORD d2, s2, r2;
                memcpy(&d2, buf + off + 4, 4); memcpy(&s2, buf + off + 8, 4); memcpy(&r2, buf + off + 12, 4);
                printf("              @%-5u vendor 0x%04x device 0x%04x subsys 0x%08x revision 0x%08x\n",
                       (unsigned) off, (unsigned) v, (unsigned) d2, (unsigned) s2, (unsigned) r2);
            }
        }

        if (SUCCEEDED(IDirect3D9_GetAdapterDisplayMode(d, i, &mode)))
            printf("              desktop mode %ux%u refresh %u Hz  format %u\n",
                   mode.Width, mode.Height, mode.RefreshRate, (unsigned) mode.Format);
    }

    IDirect3D9_Release(d);
    return 0;
}
