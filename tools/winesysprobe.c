/*
 * winesysprobe.c -- what a Windows program is actually told about the machine.
 *
 * Every check here is a documented Windows query of the kind an anti-cheat or a VM detector makes, run
 * outside the protected game process so it can be measured on any prefix or Wine build. Read only: it changes
 * nothing. For each query it prints MISSING (entry point or component absent), a Windows status code, or the
 * real answer, so two builds can be diffed line by line.
 *
 *   x86_64-w64-mingw32-gcc -O2 -o winesysprobe64.exe winesysprobe.c -liphlpapi -ladvapi32
 *   i686-w64-mingw32-gcc   -O2 -o winesysprobe32.exe winesysprobe.c -liphlpapi -ladvapi32
 *   wine winesysprobe64.exe              # and the 32-bit one, which is the arch nexon_client.exe is
 */
#define _WIN32_WINNT 0x0A00
#define _WIN32_DCOM 1
#include <windows.h>
#include <winioctl.h>
#include <iphlpapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <d3d9.h>
#include <string.h>
#include <winternl.h>
#include <wchar.h>
#include <wbemidl.h>

#ifndef IOCTL_STORAGE_QUERY_PROPERTY
#define IOCTL_STORAGE_QUERY_PROPERTY 0x002D1400
#endif

typedef LONG NTSTATUS;
typedef NTSTATUS (WINAPI *NtQuerySystemInformation_t)(ULONG, PVOID, ULONG, PULONG);

static const char *st(NTSTATUS s)
{
    static char b[16];
    snprintf(b, sizeof b, "0x%08lX", (unsigned long)s);
    return b;
}

static void hdr(const char *t) { printf("\n== %s\n", t); }

/* --- firmware tables: the RSMB read --------------------------------------- */
static void firmware(void)
{
    static const char *prov[] = { "RSMB", "RSDS", "FACS", "ACPI" };
    hdr("GetSystemFirmwareTable (SMBIOS etc.)");
    for (unsigned i = 0; i < sizeof prov / sizeof *prov; i++) {
        /* The SDK spells these as multi-character constants: 'RSMB' == 0x52534D42, i.e. first byte in the
         * high octet. Copying the string over a DWORD gives the reversed value, which no provider matches. */
        DWORD sig = ((DWORD)(BYTE)prov[i][0] << 24) | ((DWORD)(BYTE)prov[i][1] << 16) |
                    ((DWORD)(BYTE)prov[i][2] << 8) | (BYTE)prov[i][3];
        DWORD n = GetSystemFirmwareTable(sig, 0, NULL, 0);
        if (!n) { printf("  %-5s -> 0 bytes (last error %lu)\n", prov[i], GetLastError()); continue; }
        char *buf = malloc(n);
        DWORD got = buf ? GetSystemFirmwareTable(sig, 0, buf, n) : 0;
        printf("  %-5s -> %lu bytes\n", prov[i], (unsigned long)got);
        if (got > 8 && sig == 0x52534D42)
        {
            /* The answer is Wine's own prologue plus structures, not the _SM_ entry point Windows returns,
             * so decoding it here as SMBIOS would be wrong. tools/smbios_dump.c is the tool that walks it. */
            printf("        first bytes:");
            for (unsigned b = 0; b < 16 && b < got; b++) printf(" %02x", (unsigned)(BYTE)buf[b]);
            printf("   (Wine prologue, not a Windows _SM_ entry point - see tools/smbios_dump.c)\n");
        }
        free(buf);
    }
}

/* --- NT system information ------------------------------------------------- */
static void ntsysinfo(void)
{
    hdr("NtQuerySystemInformation");
    NtQuerySystemInformation_t q =
        (NtQuerySystemInformation_t)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtQuerySystemInformation");
    if (!q) { printf("  entry point MISSING\n"); return; }
    static const struct { ULONG cls; const char *name; } t[] = {
        { 2,   "SystemPerformanceInformation" },
        { 7,   "SystemCodePageInformation" },
        { 63,  "SystemLogicalProcessorInformation" },
        { 78,  "SystemFirmwareInformation" },
        { 103, "SystemHostEnvironmentInformation" },
        { 104, "SystemNUMAInformation" },
    };
    static char buf[65536];
    /* class 0 is only answered for the exact structure length, here as on Windows: find that length. */
    for (unsigned L = 8; L <= 128; L += 4) {
        char b[128];
        memset(b, 0, sizeof b);
        ULONG r = 0;
        NTSTATUS s = q(0, b, L, &r);
        if (s == (NTSTATUS)0xC0000004) continue;
        printf("  %-40s -> %s", "SystemBasicInformation", st(s));
        if (s == 0) { DWORD pg = 0; memcpy(&pg, b + 8, sizeof pg);
                      printf(" (length %u accepted; pagesize field=%lu)", L, (unsigned long)pg); }
        printf("\n");
        break;
    }
    for (unsigned i = 0; i < sizeof t / sizeof *t; i++) {
        ULONG ret = 0;
        NTSTATUS s = q(t[i].cls, buf, sizeof buf, &ret);
        printf("  %-40s -> %s", t[i].name, st(s));
        if (s == 0) printf(" (%lu bytes)", (unsigned long)ret);
        printf("\n");
    }
}

/* --- storage devices ------------------------------------------------------- */
static void storage(void)
{
    static const char *devs[] = { "\\\\.\\C:", "\\\\.\\PhysicalDrive0", "\\\\.\\PhysicalDrive1" };
    hdr("storage device properties (IOCTL_STORAGE_QUERY_PROPERTY)");
    for (unsigned i = 0; i < sizeof devs / sizeof *devs; i++) {
        HANDLE h = CreateFileA(devs[i], GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                               OPEN_EXISTING, 0, NULL);
        if (h == INVALID_HANDLE_VALUE) {
            printf("  %-22s open -> FAIL %lu\n", devs[i], GetLastError());
            continue;
        }
        printf("  %-22s open -> ok\n", devs[i]);
        char buf[1024];
        DWORD got = 0;
        STORAGE_PROPERTY_QUERY pq;
        memset(&pq, 0, sizeof pq);
        pq.PropertyId = StorageDeviceProperty;      /* asks for a STORAGE_DEVICE_DESCRIPTOR */
        pq.QueryType = PropertyStandardQuery;
        if (!DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &pq, sizeof pq, buf, sizeof buf, &got, NULL))
            printf("      IOCTL_STORAGE_QUERY_PROPERTY -> FAIL %lu\n", GetLastError());
        else if (got >= 40) {
            STORAGE_DEVICE_DESCRIPTOR *d = (STORAGE_DEVICE_DESCRIPTOR *)buf;
            printf("      vendor=[%s] product=[%s] revision=[%s] serial=[%s] bus=%u\n",
                   d->VendorIdOffset && d->VendorIdOffset < got ? buf + d->VendorIdOffset : "",
                   d->ProductIdOffset && d->ProductIdOffset < got ? buf + d->ProductIdOffset : "",
                   d->ProductRevisionOffset && d->ProductRevisionOffset < got ? buf + d->ProductRevisionOffset : "",
                   d->SerialNumberOffset && d->SerialNumberOffset < got ? buf + d->SerialNumberOffset : "",
                   (unsigned)d->BusType);
        } else printf("      IOCTL_STORAGE_QUERY_PROPERTY -> ok but %lu bytes\n", (unsigned long)got);
        DISK_GEOMETRY_EX g;
        if (DeviceIoControl(h, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, NULL, 0, &g, sizeof g, &got, NULL))
            printf("      geometry -> size=%llu bytes\n", (unsigned long long)g.DiskSize.QuadPart);
        else printf("      IOCTL_DISK_GET_DRIVE_GEOMETRY_EX -> FAIL %lu\n", GetLastError());
        CloseHandle(h);
    }
    hdr("file systems and drive mappings");
    char fs[261], vol[261];
    DWORD sn = 0, mc = 0, fl = 0;
    if (GetVolumeInformationA("C:\\", vol, sizeof vol, &sn, &mc, &fl, fs, sizeof fs))
        printf("  C:\\ serial=0x%08lX fs=[%s] label=[%s] flags=0x%lX\n",
               (unsigned long)sn, fs, vol, (unsigned long)fl);
    else printf("  GetVolumeInformation(C:\\) -> FAIL %lu\n", GetLastError());
    char names[1024] = { 0 };
    DWORD n = QueryDosDeviceA("PhysicalDrive0", names, sizeof names);
    printf("  QueryDosDevice(PhysicalDrive0) -> %s%s\n", n ? names : "(no mapping)", n ? "" : " (FAILED)");
}

/* --- network --------------------------------------------------------------- */
static void network(void)
{
    hdr("network adapters (MAC OUI, adapter description)");
    ULONG len = 0;
    GetAdaptersInfo(NULL, &len);
    IP_ADAPTER_INFO *a = malloc(len ? len : 1);
    if (!a || GetAdaptersInfo(a, &len) != ERROR_SUCCESS) { printf("  GetAdaptersInfo -> FAIL\n"); return; }
    for (; a; a = a->Next)
        printf("  [%s] type=%u mac=%02X:%02X:%02X:%02X:%02X:%02X desc=[%s]\n",
               a->AdapterName, a->Type, a->Address[0], a->Address[1], a->Address[2],
               a->Address[3], a->Address[4], a->Address[5], a->Description);
}

/* --- components, environment, OS identity, registry ------------------------ */
static void components(void)
{
    static const char *dlls[] = { "wbemdisp.dll", "wbemcore.dll", "fastprox.dll", "wbemsvc.dll",
                                  "wmiprvse.exe", "ntoskrnl.exe", "hal.dll", "winevulkan.dll",
                                  "winepulse.drv", "winex11.drv", "winebus.sys", "wineusb.sys" };
    hdr("components an AC can look for");
    for (unsigned i = 0; i < sizeof dlls / sizeof *dlls; i++) {
        HMODULE h = LoadLibraryExA(dlls[i], NULL, LOAD_LIBRARY_AS_DATAFILE);
        char path[MAX_PATH] = "";
        if (h) GetModuleFileNameA(h, path, sizeof path);
        printf("  %-16s %-8s %s\n", dlls[i], h ? "present" : "absent", path);
        if (h) FreeLibrary(h);
    }
    static const char *vars[] = { "WINEPREFIX", "WINELOADER", "WINESERVER", "WINEDEBUG", "DISPLAY",
                                  "PULSE_SERVER", "DXVK_CONFIG", "VK_LOADER_DRIVERS_SELECT",
                                  "DXVK_FILTER_DEVICE_NAME", "__NV_PRIME_RENDER_OFFLOAD", "MESA_GL_VERSION_OVERRIDE" };
    hdr("environment the client process is handed");
    for (unsigned i = 0; i < sizeof vars / sizeof *vars; i++) {
        char v[512] = "";
        DWORD n = GetEnvironmentVariableA(vars[i], v, sizeof v);
        printf("  %-30s %s\n", vars[i], n ? v : "(unset)");
    }
    /* The list above only covers what we thought to ask for. This is the whole block, and it is what
     * the environment-hiding patch gets measured against: every name in here is a name a client can
     * ask for by hand. Do NOT FreeEnvironmentStringsW this pointer - under Wine it is not our heap
     * allocation, and freeing it faults (measured: the first attempt died on a read of address 0). */
    hdr("the whole environment block, as the process received it");
    {
        WCHAR *blk = GetEnvironmentStringsW(), *p = blk;
        int n = 0;
        while (p && *p)
        {
            char line[1024];
            if (WideCharToMultiByte(CP_UTF8, 0, p, -1, line, sizeof line, NULL, NULL) > 0)
                { printf("  %s\n", line); n++; }
            p += wcslen(p) + 1;
        }
        printf("  (%d variables)\n", n);
    }
    hdr("OS identity as the process sees it");
    OSVERSIONINFOEXW ov;
    memset(&ov, 0, sizeof ov);
    ov.dwOSVersionInfoSize = sizeof ov;
    /* RtlGetVersion takes one parameter; a two-arg stdcall call corrupts ESP on i386. */
    typedef BOOL (WINAPI *GVW_t)(OSVERSIONINFOEXW *);
    GVW_t gw = (GVW_t)GetProcAddress(GetModuleHandleA("ntdll.dll"), "RtlGetVersion");
    if (gw && gw(&ov) == 0)
        printf("  RtlGetVersion -> %lu.%lu build %lu sp%u.%u  producttype=%u\n",
               (unsigned long)ov.dwMajorVersion, (unsigned long)ov.dwMinorVersion,
               (unsigned long)ov.dwBuildNumber, (unsigned)ov.wServicePackMajor,
               (unsigned)ov.wServicePackMinor, (unsigned)ov.wProductType);
    else printf("  RtlGetVersion MISSING or failed\n");
    char comp[MAX_COMPUTERNAME_LENGTH + 1] = "", dom[MAX_PATH] = "";
    DWORD c = sizeof comp, d = sizeof dom;
    GetComputerNameA(comp, &c);
    BOOL god = GetComputerNameExA((COMPUTER_NAME_FORMAT)2, dom, &d);
    printf("  computer=[%s] dnsdomain=[%s] (%s)\n", comp, god ? dom : "", god ? "ok" : "none");
    SYSTEM_INFO si;
    GetNativeSystemInfo(&si);
    printf("  native: arch=%u pagesize=%lu cores=%u\n",
           (unsigned)si.wProcessorArchitecture, (unsigned long)si.dwPageSize,
           (unsigned)si.dwNumberOfProcessors);
    hdr("registry values an AC reads");
    static const char *keys[] = {
        "HKLM\\HARDWARE\\DESCRIPTION\\System\\BIOS",
        "HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
        "HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\OEMInformation",
        "HKLM\\SOFTWARE\\Wine", "HKCU\\SOFTWARE\\Wine",
        "HKLM\\HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
        "HKLM\\SYSTEM\\CurrentControlSet\\Control\\SystemInformation",
    };
    for (unsigned i = 0; i < sizeof keys / sizeof *keys; i++) {
        HKEY root = strncmp(keys[i], "HKCU", 4) == 0 ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE;
        printf("  %s\n", keys[i]);
        HKEY h;
        LSTATUS s = RegOpenKeyExA(root, keys[i] + 5, 0, KEY_READ | KEY_WOW64_64KEY, &h);
        if (s) { printf("    RegOpenKeyEx -> %ld\n", (long)s); continue; }
        char kn[256];
        DWORD k = 0, klen;
        for (;;) {
            klen = sizeof kn;
            s = RegEnumKeyExA(h, k++, kn, &klen, NULL, NULL, NULL, NULL);
            if (s) break;
            printf("    (subkey) %s\n", kn);
        }
        DWORD vals = 0, subs = 0;
        RegQueryInfoKeyA(h, NULL, NULL, NULL, &subs, NULL, NULL, &vals, NULL, NULL, NULL, NULL);
        for (DWORD v = 0; v < vals; v++) {
            char vn[256];
            BYTE data[512];
            DWORD vlen = sizeof vn, dlen = sizeof data, type = 0;
            if (RegEnumValueA(h, v, vn, &vlen, NULL, &type, data, &dlen)) continue;
            if (type == REG_SZ || type == REG_EXPAND_SZ)
                printf("    %-26s REG_SZ      [%s]\n", vn, (char *)data);
            else if (type == REG_DWORD && dlen == 4)
                { DWORD dv = 0; memcpy(&dv, data, 4);
                  printf("    %-26s REG_DWORD   0x%08lX\n", vn, (unsigned long)dv); }
            else if (type == REG_BINARY) {
                printf("    %-26s REG_BINARY  %lu bytes:", vn, (unsigned long)dlen);
                for (DWORD b = 0; b < dlen && b < 32; b++) printf(" %02X", data[b]);
                printf("\n");
            } else printf("    %-26s type %lu, %lu bytes\n", vn, (unsigned long)type, (unsigned long)dlen);
        }
        RegCloseKey(h);
    }
}

/* --- what the graphics stack reports to a D3D9 client (Mabinogi is D3D9) -- */
static void gpuident(void)
{
    hdr("D3D9 adapter identity (d3d9.dll -> GetAdapterIdentifier)");
    HMODULE d3d9 = LoadLibraryA("d3d9.dll");
    if (!d3d9) { printf("  d3d9.dll MISSING\n"); return; }
    typedef IDirect3D9 *(WINAPI *Create9_t)(UINT);
    Create9_t c9 = (Create9_t)GetProcAddress(d3d9, "Direct3DCreate9");
    IDirect3D9 *d3d = c9 ? c9(D3D_SDK_VERSION) : NULL;
    if (!d3d) { printf("  Direct3DCreate9 -> NULL\n"); return; }
    UINT n = d3d->lpVtbl->GetAdapterCount(d3d);
    printf("  adapters: %u\n", n);
    for (UINT i = 0; i < n; i++) {
        D3DADAPTER_IDENTIFIER9 id;
        memset(&id, 0, sizeof id);
        if (SUCCEEDED(d3d->lpVtbl->GetAdapterIdentifier(d3d, i, 0, &id)))
            printf("  adapter %u: [%s] vendor=0x%04X device=0x%04X subsys=0x%08X rev=0x%04X driver=[%s]\n",
                   i, id.Description, (unsigned)id.VendorId, (unsigned)id.DeviceId,
                   (unsigned)id.SubSysId, (unsigned)id.Revision, id.Driver);
        else printf("  adapter %u: GetAdapterIdentifier -> FAIL %lu\n", i, GetLastError());
        DISPLAY_DEVICEW dd;
        memset(&dd, 0, sizeof dd);
        dd.cb = sizeof dd;
        if (EnumDisplayDevicesW(NULL, i, &dd, 0))
            printf("          monitor %u: [%S] / [%S]\n", i, dd.DeviceName, dd.DeviceString);
        else printf("          EnumDisplayDevices(%u) -> FAIL %lu\n", i, GetLastError());
    }
    d3d->lpVtbl->Release(d3d);
}

/* --- the images every process of this build starts with: the build's own fingerprint */

typedef struct {
    LIST_ENTRY InLoadOrderLinks, InMemoryOrderLinks, InInitializationOrderLinks;
    PVOID DllBase, EntryPoint;
    ULONG SizeOfImage;
    UNICODE_STRING FullDllName, BaseDllName;
} MY_LDR_ENTRY;
static void modules(void)
{
    static char names[512][64], paths[512][200];
    int n = 0;
    hdr("loaded modules from the PEB loader list (name <= path the process sees)");
    PPEB peb = NtCurrentTeb()->ProcessEnvironmentBlock;
    if (!peb || !peb->Ldr) { printf("  PEB.Ldr MISSING\n"); return; }
    LIST_ENTRY *head = &peb->Ldr->InMemoryOrderModuleList;
    for (LIST_ENTRY *e = head->Flink; e != head && n < 512; e = e->Flink) {
        MY_LDR_ENTRY *m = CONTAINING_RECORD(e, MY_LDR_ENTRY, InMemoryOrderLinks);
        if (!m->BaseDllName.Buffer) continue;
        names[n][0] = 0;
        paths[n][0] = 0;
        WideCharToMultiByte(CP_UTF8, 0, m->BaseDllName.Buffer, m->BaseDllName.Length / 2,
                            names[n], sizeof names[n], NULL, NULL);
        if (m->FullDllName.Buffer)
            WideCharToMultiByte(CP_UTF8, 0, m->FullDllName.Buffer, m->FullDllName.Length / 2,
                                paths[n], sizeof paths[n], NULL, NULL);
        n++;
    }
    for (int i = 0; i < n; i++)
        for (int j = i + 1; j < n; j++)
            if (strcmp(names[j], names[i]) < 0) {
                char t64[64], t200[200];
                memcpy(t64, names[i], 64); memcpy(names[i], names[j], 64); memcpy(names[j], t64, 64);
                memcpy(t200, paths[i], 200); memcpy(paths[i], paths[j], 200); memcpy(paths[j], t200, 200);
            }
    for (int i = 0; i < n; i++) printf("  %-26s <= %s\n", names[i], paths[i]);
    printf("  total: %d\n", n);
}

/* --- WMI: the repository most Windows software (and anti-cheat) reads hardware from */
static char wbuf[4096];
static const char *w2a(const wchar_t *w)
{
    wbuf[0] = 0;
    if (w) WideCharToMultiByte(CP_UTF8, 0, w, -1, wbuf, sizeof wbuf, NULL, NULL);
    return wbuf;
}

static void wmi(void)
{
    static const GUID cls_locator = { 0x4590f811, 0x1d3a, 0x11d0, {0x89,0x1f,0x00,0xaa,0x00,0x4b,0x2e,0x24} };
    static const GUID iid_locator = { 0xdc12a687, 0x737f, 0x11cf, {0x88,0x4d,0x00,0xaa,0x00,0x4b,0x2e,0x24} };
    hdr("WMI (IWbemLocator -> root\\cimv2 -> Win32_OperatingSystem)");
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    IWbemLocator *loc = NULL;
    HRESULT hr = CoCreateInstance(&cls_locator, NULL, CLSCTX_INPROC_SERVER, &iid_locator, (void **)&loc);
    if (FAILED(hr) || !loc) { printf("  CoCreateInstance(CLSID_WbemLocator) -> 0x%08lX\n", (unsigned long)hr); return; }
    printf("  CoCreateInstance -> ok\n");
    IWbemServices *svc = NULL;
    hr = loc->lpVtbl->ConnectServer(loc, (BSTR)L"root\\cimv2", NULL, NULL, NULL, 0, NULL, NULL, &svc);
    if (FAILED(hr) || !svc) { printf("  ConnectServer(root\\cimv2) -> 0x%08lX\n", (unsigned long)hr); return; }
    printf("  ConnectServer -> ok\n");
    IEnumWbemClassObject *en = NULL;
    hr = svc->lpVtbl->ExecQuery(svc, (BSTR)L"WQL", (BSTR)L"SELECT * FROM Win32_OperatingSystem",
                                WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, NULL, &en);
    if (FAILED(hr) || !en) { printf("  ExecQuery(Win32_OperatingSystem) -> 0x%08lX\n", (unsigned long)hr); return; }
    IWbemClassObject *o = NULL;
    ULONG got = 0;
    hr = en->lpVtbl->Next(en, WBEM_INFINITE, 1, &o, &got);
    printf("  Next() -> 0x%08lX, %lu object(s)\n", (unsigned long)hr, (unsigned long)got);
    if (got && o) {
        static const wchar_t *props[] = { L"Caption", L"Version", L"BuildNumber", L"Manufacturer", L"SerialNumber" };
        for (unsigned i = 0; i < sizeof props / sizeof *props; i++) {
            VARIANT v;
            VariantInit(&v);
            if (SUCCEEDED(o->lpVtbl->Get(o, props[i], 0, &v, NULL, NULL)) && v.vt == VT_BSTR)
                printf("    %-14s [%s]\n", w2a(props[i]), w2a(v.bstrVal));
            else printf("    %-14s -> none (vt=%d)\n", w2a(props[i]), (int)v.vt);
            VariantClear(&v);
        }
        o->lpVtbl->Release(o);
    }
    en->lpVtbl->Release(en);
    svc->lpVtbl->Release(svc);
    loc->lpVtbl->Release(loc);
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    printf("winesysprobe -- %s-bit\n", sizeof(void *) == 8 ? "64" : "32");
    firmware();
    ntsysinfo();
    storage();
    network();
    gpuident();
    components();
#ifndef SKIP_MODULES
    printf("+ modules\n");
    modules();
#endif
#ifndef SKIP_WMI
    printf("+ wmi\n");
    wmi();
#endif
    return 0;
}
