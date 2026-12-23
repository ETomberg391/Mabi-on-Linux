/* font_enum.c -- time Windows font enumeration and per-face creation inside a prefix.
 *
 *     i686-w64-mingw32-gcc -o /tmp/font_enum32.exe tools/font_enum.c -lgdi32
 *     x86_64-w64-mingw32-gcc -o /tmp/font_enum64.exe tools/font_enum.c -lgdi32
 *     MABI_GAMEDIR=~/Games/mabi-e2e core/start_mabi.sh wine Z:/tmp/font_enum32.exe
 *
 * Why: the launcher's login view leaves its renderer parked with `loading=true` and an
 * unresponsive main thread, while the launcher's own local pages (`menu.html`, the tooltip)
 * paint. The one Windows subsystem only a *rendering* page touches is GDI font matching:
 * Skia asks Wine for the system font list (`EnumFontFamiliesExW`) and then for faces by
 * name, and that walks every file in `drive_c/windows/Fonts` on the 32-bit wow64 path the
 * coreapp uses. This program does the same calls, outside the protected game process, and
 * prints a timestamp before each face so a stall names the file it stalled on.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <string.h>

static LARGE_INTEGER t0;

static double ms_now(void)
{
    LARGE_INTEGER n, f;
    QueryPerformanceCounter(&n);
    QueryPerformanceFrequency(&f);
    return (double) (n.QuadPart - t0.QuadPart) * 1000.0 / (double) f.QuadPart;
}

static void w2u(const WCHAR *w, char *out, int n)
{
    WideCharToMultiByte(CP_UTF8, 0, w, -1, out, n, NULL, NULL);
}

static int faces;
static char last[132];

static int CALLBACK enum_cb(const LOGFONTW *lf, const TEXTMETRICW *tm, DWORD ftype, LPARAM lp)
{
    char face[132];
    (void) tm; (void) lp;
    w2u(lf->lfFaceName, face, sizeof face);
    faces++;
    memcpy(last, face, sizeof last);
    printf("  face %4d  +%9.1f ms  %-34s CharSet=%lu FontType=%lu\n",
           faces, ms_now(), face, (unsigned long) lf->lfCharSet, (unsigned long) ftype);
    fflush(stdout);
    return TRUE;
}

static int enum_families(const char *label, DWORD charset)
{
    ENUMLOGFONTEXW e;
    LOGFONTW lf;
    HDC dc = GetDC(NULL);
    TEXTMETRICW tm;

    memset(&lf, 0, sizeof lf);
    lf.lfCharSet = (BYTE) charset;
    lf.lfFaceName[0] = 0;
    faces = 0;
    printf("%s: EnumFontFamiliesExW CharSet=%lu\n", label, (unsigned long) charset);
    fflush(stdout);
    if (!EnumFontFamiliesExW(dc, &lf, (FONTENUMPROCW) enum_cb, 0, 0)) {
        printf("%s: EnumFontFamiliesExW failed, GLE=%lu, %d faces before that (last=%s)\n",
               label, GetLastError(), faces, last);
    } else {
        printf("%s: done, %d families in %.1f ms\n", label, faces, ms_now());
    }
    fflush(stdout);
    GetTextMetricsW(dc, &tm);
    ReleaseDC(NULL, dc);
    return faces;
}

/* Walk HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts the way Wine's font
 * backend does: name -> file, then create the face by name and time it. A stall here
 * names the exact font file, which the family enumeration alone does not. */
static void per_face(const char *label)
{
    HKEY key;
    WCHAR name[512], value[512];
    DWORD i, nlen, vlen, type;
    HDC dc = GetDC(NULL);
    long long created = 0;

    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE,
                      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts",
                      0, KEY_READ, &key) != ERROR_SUCCESS) {
        printf("%s: no Fonts registry key (Wine keeps its own list elsewhere); "
               "CreateFontW by name still tested\n", label);
    } else {
        for (i = 0;; i++) {
            nlen = sizeof name;
            vlen = sizeof value;
            if (RegEnumValueW(key, i, name, &nlen, NULL, &type, (BYTE *) value, &vlen) != ERROR_SUCCESS)
                break;
            w2u(name, last, sizeof last);
            printf("%s: CreateFontW %-34s <- %S\n", label, last, value);
            fflush(stdout);
            HFONT f = CreateFontW(0, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
                                  OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                                  DEFAULT_QUALITY, DEFAULT_PITCH | FF_DONTCARE, name);
            if (f) {
                HFONT old = SelectObject(dc, f);
                TEXTMETRICW tm;
                GetTextMetricsW(dc, &tm);
                created++;
                printf("%s:   ok +%.1f ms  height=%ld\n", label, ms_now(), (long) tm.tmHeight);
                SelectObject(dc, old);
                DeleteObject(f);
            } else {
                printf("%s:   FAILED +%.1f ms GLE=%lu\n", label, ms_now(), GetLastError());
            }
            fflush(stdout);
        }
        RegCloseKey(key);
    }
    printf("%s: %lld faces created in %.1f ms\n", label, created, ms_now());
    fflush(stdout);
    ReleaseDC(NULL, dc);
}

int main(void)
{
    OSVERSIONINFOW ov;
    char arch[16] = "x86_64";
#ifdef _WIN32
#if defined(_M_IX86)
    memcpy(arch, "i386", 5);
#endif
#endif
    memset(&t0, 0, sizeof t0);
    ov.dwOSVersionInfoSize = sizeof ov;
    GetVersionExW(&ov);
    printf("font_enum (%s) on %lu.%lu build %lu\n", arch, ov.dwMajorVersion,
           ov.dwMinorVersion, ov.dwBuildNumber);
    fflush(stdout);

    enum_families("DEFAULT_CHARSET", DEFAULT_CHARSET);
    enum_families("ANSI_CHARSET", ANSI_CHARSET);
    per_face("per-face");
    printf("total %.1f ms\n", ms_now());
    return 0;
}
