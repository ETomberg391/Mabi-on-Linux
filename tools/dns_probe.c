/* dns_probe.c -- time name resolution inside a prefix.
 *
 *     i686-w64-mingw32-gcc -o /tmp/dns_probe.exe tools/dns_probe.c -lws2_32
 *     WINEPREFIX=~/Games/mabi-e2e/pfx wine 'C:\temp\dns_probe.exe'
 *
 * Why: Chromium's network service resolves names itself, on its own thread, before it
 * opens any socket. A launcher session whose network service holds no outbound connection
 * at all -- requests logged as started but never completed, cookie store queries never
 * answering -- is waiting inside name resolution, not inside TLS. This does the same call
 * the network service makes and times it.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ws2tcpip.h>
#include <stdio.h>
#include <string.h>

static LARGE_INTEGER t0;
static double ms(void)
{
    LARGE_INTEGER n, f;
    QueryPerformanceCounter(&n);
    QueryPerformanceFrequency(&f);
    return (double) (n.QuadPart - t0.QuadPart) * 1000.0 / (double) f.QuadPart;
}

int main(void)
{
    const char *names[] = { "nxl.nxfs.nexon.com", "nxl.log.nexon.io", "www.google.com", "localhost" };
    WSADATA w;
    int i;

    QueryPerformanceCounter(&t0);
    WSAStartup(MAKEWORD(2, 2), &w);
    for (i = 0; i < 4; i++) {
        struct addrinfo hints, *res = NULL;
        char ip[128] = "?";
        double a, b;
        int rc;

        memset(&hints, 0, sizeof hints);
        hints.ai_family = AF_UNSPEC;
        hints.ai_socktype = SOCK_STREAM;
        a = ms();
        rc = getaddrinfo(names[i], "443", &hints, &res);
        b = ms();
        if (rc == 0 && res) {
            if (res->ai_family == AF_INET)
                inet_ntop(AF_INET, &((struct sockaddr_in *) res->ai_addr)->sin_addr, ip, sizeof ip);
            else if (res->ai_family == AF_INET6)
                inet_ntop(AF_INET6, &((struct sockaddr_in6 *) res->ai_addr)->sin6_addr, ip, sizeof ip);
            printf("%-22s ok   %8.1f ms  %s\n", names[i], b - a, ip);
            freeaddrinfo(res);
        } else {
            printf("%-22s FAIL %8.1f ms  rc=%d (%s) WSAerr=%lu\n",
                   names[i], b - a, rc, gai_strerrorA(rc), WSAGetLastError());
        }
        fflush(stdout);
    }
    return 0;
}
