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
 * Loading d3d9 makes DXVK parse the config, but its shader state cache only opens with a *device*, so this also
 * creates a hidden window, a 64x64 windowed swap chain and one fixed-function triangle (the window is never
 * shown), and lists `%LOCALAPPDATA%\dxvk` before and after the draw loop. Measured: the game and the launcher each
 * hold their own `<hash>.dxvk.bin` open from the moment they start (client: 6 shaders / 22 931 B, launcher GPU
 * process: 64 shaders / 78 157 B, sizes unchanged across days = complete, nothing new to write), while a probe
 * device drawing 2000 frames over 60 s never creates a file of its own.
 *
 * The adapter block is the answer the game (and NexonAnalytics' hardware report) gets: description, vendor/device
 * id, VRAM-independent desktop mode.
 *
 * Build: x86_64-w64-mingw32-gcc -O2 -s -o dxvkcfg64.exe dxvkcfg.c -ld3d9
 * Run  : MABI_NO_PIN=1 core/start_mabi.sh wine build/probe/dxvkcfg64.exe
 */
#include <windows.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <d3d9.h>

int main(int argc, char **argv) {
    int frames = argc > 1 ? atoi(argv[1]) : 3;
    int nap = argc > 2 ? atoi(argv[2]) : 0;
    WIN32_FIND_DATAA fd;
    HANDLE hfind;
    char pattern[MAX_PATH];
    FILETIME wt;
    SYSTEMTIME st;
    int i;

    /* The cache dir DXVK itself names in its log, listed before the draw loop and again after it: this is the
     * direct answer to "does the shader work of a session get written back, and when". */
    snprintf(pattern, sizeof pattern, "%s\\dxvk\\*", getenv("LOCALAPPDATA") ? getenv("LOCALAPPDATA") : "C:\\none");
    hfind = FindFirstFileA(pattern, &fd);
    printf("cache dir         : %s\n", pattern);
    if (hfind == INVALID_HANDLE_VALUE)
        printf("   at start: (no such directory)\n");
    else {
        do
            if (fd.cFileName[0] != '.') {
                FileTimeToLocalFileTime(&fd.ftLastWriteTime, &wt);
                FileTimeToSystemTime(&wt, &st);
                printf("   at start: %10lu B  %04u-%02u-%02u %02u:%02u:%02u  %s\n", (unsigned long)fd.nFileSizeLow,
                       st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, fd.cFileName);
            }
        while (FindNextFileA(hfind, &fd));
        FindClose(hfind);
    }
    printf("draw frames       : %d at %d ms apart\n", frames, nap);
    HMODULE h;
    IDirect3D9 *d9 = NULL;
    HRESULT hr;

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

        /* A device is what opens the shader state cache. The window is created but never shown, so this
         * runs alongside a live game without anything appearing on screen. */
        printf("cache path env    : %s\n", getenv("DXVK_STATE_CACHE_PATH") ? getenv("DXVK_STATE_CACHE_PATH") : "(unset)");
        WNDCLASSA wc;
        memset(&wc, 0, sizeof wc);
        wc.lpfnWndProc = DefWindowProcA;
        wc.hInstance = GetModuleHandleA(NULL);
        wc.lpszClassName = "dxvkcfgprobe";
        RegisterClassA(&wc);
        HWND w = CreateWindowExA(0, "dxvkcfgprobe", "dxvkcfgprobe", 0, 0, 0, 64, 64, NULL, NULL, GetModuleHandleA(NULL), NULL);
        D3DPRESENT_PARAMETERS pp;
        memset(&pp, 0, sizeof pp);
        pp.BackBufferWidth = 64;
        pp.BackBufferHeight = 64;
        pp.BackBufferFormat = D3DFMT_UNKNOWN;
        pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
        pp.hDeviceWindow = w;
        pp.Windowed = TRUE;
        pp.EnableAutoDepthStencil = TRUE;
        pp.AutoDepthStencilFormat = D3DFMT_D24S8;
        pp.PresentationInterval = D3DPRESENT_INTERVAL_ONE;
        IDirect3DDevice9 *dev = NULL;
        hr = d9->lpVtbl->CreateDevice(d9, 0, D3DDEVTYPE_HAL, w, D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp, &dev);
        printf("device            : %s\n", SUCCEEDED(hr) ? "created -- cache open, presents done" : "FAILED");
        if (FAILED(hr))
            printf("  hr 0x%08lx\n", (unsigned long)hr);
        if (dev) {
            /* A fixed-function triangle. DXVK writes the state cache only when there is something in it, and a
             * Clear/Present loop compiles no shader at all, so the draw is what makes the cache-path question
             * answerable: after this run a cache file must appear in whichever directory DXVK actually used. */
            struct v { float x, y, z; float r, g, b, a; };
            static const struct v verts[3] = { { -0.5f, -0.5f, 0.5f, 1, 0, 0, 1 },
                                               { 0.5f, -0.5f, 0.5f, 0, 1, 0, 1 },
                                               { 0.0f, 0.5f, 0.5f, 0, 0, 1, 1 } };
            IDirect3DVertexBuffer9 *vb = NULL;
            hr = dev->lpVtbl->CreateVertexBuffer(dev, sizeof verts, D3DUSAGE_WRITEONLY, D3DFVF_XYZ | D3DFVF_DIFFUSE,
                                                 D3DPOOL_DEFAULT, &vb, NULL);
            printf("vertex buffer     : %s\n", SUCCEEDED(hr) && vb ? "created (FF shaders will compile)" : "FAILED");
            if (vb) {
                void *p = NULL;
                vb->lpVtbl->Lock(vb, 0, sizeof verts, &p, 0);
                memcpy(p, verts, sizeof verts);
                vb->lpVtbl->Unlock(vb);
                dev->lpVtbl->SetFVF(dev, D3DFVF_XYZ | D3DFVF_DIFFUSE);
                dev->lpVtbl->SetStreamSource(dev, 0, vb, 0, sizeof(struct v));
                dev->lpVtbl->SetVertexShader(dev, NULL);
                dev->lpVtbl->SetPixelShader(dev, NULL);
                dev->lpVtbl->SetRenderState(dev, D3DRS_CULLMODE, D3DCULL_NONE);
            }
            for (i = 0; i < frames; i++) {
                dev->lpVtbl->Clear(dev, 0, NULL, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, 0x7f007f00u, 1.0f, 0);
                dev->lpVtbl->DrawPrimitive(dev, D3DPT_TRIANGLELIST, 0, 1);
                dev->lpVtbl->Present(dev, NULL, NULL, NULL, NULL);
                if (nap)
                    Sleep(nap);
            }
            hfind = FindFirstFileA(pattern, &fd);
            if (hfind == INVALID_HANDLE_VALUE)
                printf("   after draws: (no such directory)\n");
            else {
                do
                    if (fd.cFileName[0] != '.') {
                        FileTimeToLocalFileTime(&fd.ftLastWriteTime, &wt);
                        FileTimeToSystemTime(&wt, &st);
                        printf("   after draws: %10lu B  %04u-%02u-%02u %02u:%02u:%02u  %s\n",
                               (unsigned long)fd.nFileSizeLow, st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute,
                               st.wSecond, fd.cFileName);
                    }
                while (FindNextFileA(hfind, &fd));
                FindClose(hfind);
            }
            if (vb)
                vb->lpVtbl->Release(vb);
            dev->lpVtbl->Release(dev);
        }
        DestroyWindow(w);
        printf("after exit: the cache file DXVK names in its log is the one that survives -- check both dirs\n");
        d9->lpVtbl->Release(d9);
    }
    printf("now compare DXVK's two log blocks above: every key you set must appear in both\n");
    return 0;
}
