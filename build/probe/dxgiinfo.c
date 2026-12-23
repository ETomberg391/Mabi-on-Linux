/*
 * dxgiinfo.c - print what DXGI answers about the GPU, before any game starts.
 *
 * Built for both bitnesses (build/build-probes.sh). The 32-bit copy matters: Client.exe is a 32-bit
 * process, so it is dxgi.dll's syswow64 side that answers it, and d3d9.hideNvidiaGpu and
 * dxgi.hideNvidiaGpu are separate switches.
 *
 * Why it exists: `gpucheck` used to answer the adapter question by running xalia.exe and reading the DXVK
 * header out of its stderr, which needs a wine build that ships xalia - the published wine-12.0rc1-h3/h4
 * builds do not - and it only ever showed the vendor/device pair. A DXGI query also shows the memory figures,
 * and those are the numbers that decide allocation on a 2 GiB card: on 2026-12-11 a third box (GTX 860M,
 * 2 GiB, `pageableDeviceLocalMemory : 0`) hung in `Xid 13 ... Class 0000b097` with DXVK answering
 * VK_ERROR_DEVICE_LOST, and one of the things that stopped it was turning off DXVK's NVIDIA-identity switch.
 * Whether that switch also makes the game plan for a bigger card than the hardware has is answered by the two
 * memory lines below, not by guessing what the fake does to DXGI_ADAPTER_DESC.
 *
 * Read it together with logs/gpucheck.log: the `Found device:` / `Hiding actual GPU` lines there are DXVK's
 * own view; what this program prints is the answer the application gets.
 *
 * Called through the vtbl on purpose: mingw-w64's dxgi.h gives the CINTERFACE structs and the IIDs, but not
 * the IDXGIxxx_Foo helper macros that the Windows headers generate.
 */
#define CINTERFACE
#include <initguid.h>
#include <dxgi.h>
#include <stdio.h>

static void show_adapter(IDXGIAdapter1 *ad, unsigned i)
{
    DXGI_ADAPTER_DESC1 d;
    if (FAILED(ad->lpVtbl->GetDesc1(ad, &d))) {
        printf("adapter %u: GetDesc1 failed\n", i);
        return;
    }
    printf("adapter %u: %S\n", i, d.Description);
    printf("            vendor 0x%04x  device 0x%04x  subsys 0x%04x  revision 0x%08x\n",
           d.VendorId, d.DeviceId, d.SubSysId, d.Revision);
    printf("            dedicated video %llu MiB   dedicated system %llu MiB   shared system %llu MiB\n",
           (unsigned long long) d.DedicatedVideoMemory / 1048576ULL,
           (unsigned long long) d.DedicatedSystemMemory / 1048576ULL,
           (unsigned long long) d.SharedSystemMemory / 1048576ULL);
    printf("            flags 0x%x (0x20 = built in)\n", d.Flags);
}

int main(void)
{
    IDXGIFactory1 *fac = NULL;
    IDXGIAdapter1 *ad = NULL;
    unsigned i;
    HRESULT hr = CreateDXGIFactory1(&IID_IDXGIFactory1, (void **) &fac);
    if (FAILED(hr)) {
        printf("CreateDXGIFactory1 failed: 0x%08lx\n", (unsigned long) hr);
        printf("  (no DXGI answer: DXVK's dxgi.dll is not being loaded into this process)\n");
        return 1;
    }
    for (i = 0; SUCCEEDED(fac->lpVtbl->EnumAdapters1(fac, i, &ad)); i++) {
        show_adapter(ad, i);
        ad->lpVtbl->Release(ad);
        ad = NULL;
    }
    if (i == 0)
        printf("no adapter enumerated - dxgi.dll answered with an empty list\n");
    fac->lpVtbl->Release(fac);
    return 0;
}
