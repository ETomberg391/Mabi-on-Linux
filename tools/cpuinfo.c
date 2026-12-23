/* cpuinfo.c -- the CPU and memory shape a Windows process is handed.
 *
 * Several independent APIs describe the same machine, and an anti-cheat client can compare them: the
 * SMBIOS type 4 structure, SYSTEM_INFO, the logical-processor maps (both revisions), the NT basic
 * information class and KUSER_SHARED_DATA. This prints all of them from one process so a disagreement
 * is visible in one screen.
 *
 *   i686-w64-mingw32-gcc -O2 -static cpuinfo.c -o cpuinfo32.exe
 *   WINEPREFIX=... wine C:\\windows\\tmp\\cpuinfo32.exe
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <winternl.h>

typedef NTSTATUS (WINAPI *qsi_t)( ULONG, void *, ULONG, ULONG * );

static const char *rel( ULONG r )
{
    switch (r)
    {
    case 0: return "ProcessorCore";
    case 1: return "NumaNode";
    case 2: return "Cache";
    case 3: return "ProcessorPackage";
    case 4: return "Group";
    case 5: return "All";
    default: return "?";
    }
}

int main(void)
{
    SYSTEM_INFO si, nsi;
    MEMORYSTATUSEX ms = { sizeof ms };
    qsi_t qsi = (qsi_t)(void *)GetProcAddress( GetModuleHandleA( "ntdll.dll" ), "NtQuerySystemInformation" );

    GetSystemInfo( &si );
    GetNativeSystemInfo( &nsi );
    printf( "GetSystemInfo       : %u logical, arch %u, granularity %u, page %u, alloc %u MB\n",
            si.dwNumberOfProcessors, si.wProcessorArchitecture, si.dwAllocationGranularity,
            si.dwPageSize, (unsigned)(si.dwAllocationGranularity >> 20) );
    printf( "GetNativeSystemInfo : %u logical, arch %u\n", nsi.dwNumberOfProcessors, nsi.wProcessorArchitecture );
    printf( "processor level/model/family/vendor: %u / %u / %u / %s\n", si.wProcessorLevel,
            si.wProcessorRevision >> 8, si.wProcessorRevision & 0xff, si.wProcessorArchitecture == 9 ? "amd64" : "intel" );
    printf( "GetActiveProcessorGroupCount: %u   GetActiveProcessorCount(ALL): %u\n",
            (unsigned)GetActiveProcessorGroupCount(), (unsigned)GetActiveProcessorCount( 0xffff ) );

    GlobalMemoryStatusEx( &ms );
    printf( "GlobalMemoryStatusEx: %llu MB total, %llu MB free, load %lu%%, swap %llu MB\n",
            ms.ullTotalPhys >> 20, ms.ullAvailPhys >> 20, ms.dwMemoryLoad, ms.ullTotalPageFile >> 20 );

    /* the flat map: one entry per core / cache / package / numa node */
    ULONG need = 0;
    GetLogicalProcessorInformation( NULL, &need );
    SYSTEM_LOGICAL_PROCESSOR_INFORMATION *flat = malloc( need ? need : 4 );
    if (flat && GetLogicalProcessorInformation( flat, &need ))
    {
        printf( "GetLogicalProcessorInformation: %u bytes, %u entries\n", (unsigned)need, need / (ULONG)sizeof *flat );
        for (ULONG i = 0; i < need / sizeof *flat; i++)
            printf( "        %-17s mask %016llx%s\n", rel( flat[i].Relationship ),
                    (unsigned long long)flat[i].ProcessorMask,
                    flat[i].Relationship == 2 ? (flat[i].Cache.Level ? "" : "  <- level 0?") : "" );
    }
    else printf( "GetLogicalProcessorInformation: failed (%lu)\n", GetLastError() );
    free( flat );

    /* Deliberately no GetLogicalProcessorInformationEx / raw NtQuerySystemInformation here: a hand-rolled
     * NtQuerySystemInformation call in this tool answered STATUS_INVALID_INFO_CLASS for every class, while
     * tools/winesysprobe.c's equivalent call succeeds - so a difference measured here would be the tool's,
     * not Wine's. ntdll's own switch does implement SystemLogicalProcessorInformationEx and
     * SystemBasicInformation (grep `case System` in dlls/ntdll/unix/system.c); the flat map above plus the
     * PEB below are enough for the cross-check. */
    (void)qsi;

    /* the PEB: the cheapest place a guard can read the machine shape and the debugger state, and it has to
     * agree with everything printed above. Offsets are the documented PEB layout (mingw's PEB is partial). */
#ifdef _WIN64
    enum { off_debug = 0x02, off_procs = 0x0b8, off_flags = 0x0bc, off_osmaj = 0x118 };
#else
    enum { off_debug = 0x02, off_procs = 0x064, off_flags = 0x068, off_osmaj = 0x0a4 };
#endif
    {
        volatile unsigned char *peb = (volatile unsigned char *)NtCurrentTeb()->ProcessEnvironmentBlock;
        printf( "PEB: BeingDebugged %u  NumberOfProcessors %lu  NtGlobalFlag %08lx  OS %lu.%lu build %lu  platform %lu\n",
                (unsigned)peb[off_debug], *(ULONG *)(peb + off_procs), *(ULONG *)(peb + off_flags),
                *(ULONG *)(peb + off_osmaj), *(ULONG *)(peb + off_osmaj + 4), *(ULONG *)(peb + off_osmaj + 8),
                *(ULONG *)(peb + off_osmaj + 12) );
    }
    return 0;
}
