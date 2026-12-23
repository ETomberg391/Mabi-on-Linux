/* envdump.c -- print the environment exactly as a Windows process is handed it.
 *
 * The hardening question this answers: does the compatibility layer's own namespace reach the
 * application? GetEnvironmentStringsW is the whole block, so this shows what an anti-cheat client
 * sees without guessing which names it happens to ask for. Build it with the runner's winegcc:
 *
 *   <runner>/files/bin/winegcc -m32 -o envdump tools/envdump.c
 *   core/start_mabi.sh wine 'C:\windows\tmp\envdump.exe'
 *
 * Compare two runners (or WINE_HIDE_ENV=0 against the default) and the diff is the tell list.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>
#include <stdlib.h>

static int cmp(const void *a, const void *b)
{
    return _stricmp(*(const char *const *)a, *(const char *const *)b);
}

int main(void)
{
    WCHAR *block = GetEnvironmentStringsW();
    WCHAR *p = block;
    char **lines = NULL;
    int count = 0, i, cap = 0;

    if (!block) { printf("GetEnvironmentStringsW returned NULL\n"); return 1; }

    while (*p)
    {
        char line[4096];
        int len = WideCharToMultiByte(CP_UTF8, 0, p, -1, line, sizeof(line), NULL, NULL);
        if (len > 0 && line[0] != '=')               /* skip the hidden =:drive markers */
        {
            if (count == cap) { cap = cap ? cap * 2 : 64; lines = realloc(lines, cap * sizeof(*lines)); }
            lines[count++] = strdup(line);
        }
        p += wcslen(p) + 1;
    }
    FreeEnvironmentStringsW(block);

    qsort(lines, count, sizeof(*lines), (int (*)(const void *, const void *))cmp);
    for (i = 0; i < count; i++) { printf("%s\n", lines[i]); free(lines[i]); }
    printf("# %d variables\n", count);
    return 0;
}
