/* dxvkcfg.c -- does an option set in DXVK_CONFIG actually reach the renderer, and does it recognise it?
 *
 * DXVK prints its own parsed view of the world at init:
 *   info:  Found config env: <the DXVK_CONFIG string it was handed>
 *   info:  Effective configuration:
 *   info:    <one line per key it knows, with the value>
 * A key its option table does not carry shows up in the first block and never in the second, so this
 * probe separates "I set it" from "the renderer used it" -- which is how a mistyped key in
 * `start_mabi.sh dxvk ...` would otherwise survive a whole play session unnoticed.
 *
 * Merely loading d3d9 makes DXVK parse the config and initialise the device it reports, so nothing is
 * drawn and no window is created. The adapter block is the answer the game (and NexonAnalytics'
 * hardware report) gets: description, vendor/device id, VRAM-independent desktop mode.
 *
 * Build: x86_64-w64-mingw32-gcc -O2 -s -o dxvkcfg64.exe dxvkcfg.c -ld3d9
 * Run  : MABI_NO_PIN=1 core/start_mabi.sh wine build/probe/dxvkcfg64.exe
 */
#include <windows.h>
#include <stdio.h>
#include <d3d9.h>

int main(void) {
    HMODULE h;
    IDirect3D9 *d9 = NULL;

    printf("DXVK_CONFIG given : %s\n", getenv("DXVK_CONFIG") ? getenv("DXVK_CONFIG") : "(unset)");
    printf("DISPLAY/WAYLAND   : %s | %s\n", getenv("DISPLAY") ? getenv("DISPLAY") : "(unset)",
           getenv("WAYLAND_DISPLAY") ? getenv("WAYLAND_DISPLAY") : "(unset)");

    h = LoadLibraryA("d3d9.dll");
    printf("d3d9.dll mapped   : %s\n", h ? "yes" : "NO");
    if (h) {
        FARPROC create = GetProcAddress(h, "Direct3DCreate9");
        FARPROC createex = GetProcAddress(h, "Direct3DCreate9Ex");
        printf("Direct3DCreate9   : %s   Direct3DCreate9Ex: %s\n", create ? "exported" : "absent",
               createex ? "exported" : "absent (client uses the plain path)");
        if (create) {
            IDirect3D9 *(WINAPI *fn)(UINT) = (IDirect3D9 *(*)(UINT))create;
            d9 = fn(D3D_SDK_VERSION);
            printf("IDirect3D9        : %s\n", d9 ? "created -- DXVK initialised and logged its config" : "FAILED");
        }
    }

    if (d9) {
        UINT n = d9->lpVtbl->GetAdapterCount(d9);
        printf("adapter count     : %u\n", n);
        for (UINT i = 0; i < n; i++) {
            D3DADAPTER_IDENTIFIER9 id;
            if (SUCCEEDED(d9->lpVtbl->GetAdapterIdentifier(d9, i, 0, &id)))
                printf("  adapter %u      : %s | vendor 0x%04x device 0x%04x | driver %lu.%u.%u.%u\n", i, id.Description,
                       id.VendorId, id.DeviceId, (unsigned long)(id.DriverVersion.QuadPart >> 48),
                       (unsigned)(id.DriverVersion.HighPart & 0xffffu), (unsigned)(id.DriverVersion.LowPart >> 16),
                       (unsigned)(id.DriverVersion.LowPart & 0xffffu));
            D3DDISPLAYMODE m;
            if (SUCCEEDED(d9->lpVtbl->GetAdapterDisplayMode(d9, i, &m)))
                printf("  desktop mode    : %ux%u refresh %u format %d\n", m.Width, m.Height, m.RefreshRate, m.Format);
        }
        d9->lpVtbl->Release(d9);
    }
    printf("now compare DXVK's two log blocks above: every key you set must appear in both\n");
    return 0;
}
