/* tlsprobe.c -- what a Windows box answers for the two capability surfaces Wine is weakest on.
 *
 * A machine that claims to be Windows has a working SSP/Schannel TLS stack (every HTTPS API in
 * Windows goes through it) and an answering WMI repository. Both are optional in Wine: the TLS side
 * of schannel/winhttp/wininet needs OpenSSL at build time, and WMI is not implemented at all. This
 * probe measures the answer per runner instead of trusting a configure log, because a runner built
 * without libssl answers "no TLS" to a launcher that expects "yes", and that is an anomaly a
 * fingerprint has available for free.
 *
 *   x86_64-w64-mingw32-gcc -O2 -o tlsprobe64.exe tlsprobe.c -lsecur32 -lwinhttp -lole32 -loleaut32 -lws2_32 -lwbemuuid
 *   i686-w64-mingw32-gcc   -O2 -o tlsprobe32.exe tlsprobe.c -lsecur32 -lwinhttp -lole32 -loleaut32 -lws2_32 -lwbemuuid
 *
 *  * The host is chosen to be one that always resolves, so a TLS failure is the runner, not the network. 
 * uses; a failure there is the blank-login shape, not a theoretical gap.
 */
#define WIN32_LEAN_AND_MEAN
#define SECURITY_WIN32
#include <windows.h>
#include <ole2.h>
#include <oleauto.h>
#include <sspi.h>
#include <winsock2.h>
#include <ws2tcpip.h>
#include <winhttp.h>
#include <stdio.h>
#include <stdlib.h>

/* WMI without wbemcli.h's C++ guards: the locator is IUnknown + ConnectServer, so slot 3. */
typedef struct { void *vtbl[8]; } MinimalLocator;
static const IID IID_IWbemLocator_local =
    {0xdc12a687, 0x737f, 0x11cf, {0xb8, 0x5d, 0x00, 0xaa, 0x00, 0x51, 0xeb, 0x39}};
static const CLSID CLSID_WbemLocator_local =
    {0xdc12a687, 0x737f, 0x11cf, {0xb8, 0x5d, 0x00, 0xaa, 0x00, 0x51, 0xeb, 0x39}};
typedef HRESULT (STDMETHODCALLTYPE *ConnectServerFn)(MinimalLocator *, const BSTR, const BSTR,
    const BSTR, const BSTR, long, const BSTR, void *, void **);

static void sspi_packages(void) {
    ULONG n = 0, i;
    SecPkgInfoW *pi = NULL;
    SECURITY_STATUS ss = EnumerateSecurityPackagesW(&n, &pi);
    printf("EnumerateSecurityPackagesW -> 0x%08lx, %lu package(s)\n", (unsigned long)ss, n);
    if (ss == SEC_E_OK && pi) {
        for (i = 0; i < n; i++) wprintf(L"  [%lu] %ls / %ls\n", i, pi[i].Name, pi[i].Comment);
        FreeContextBuffer(pi);
    }
    /* QuerySecurityPackageInfoW is left out: the real ABI passes SECURITY_STRING by value, while
     * mingw-w64's header declares a plain wide string, so a call here would measure the header, not
     * Wine. EnumerateSecurityPackagesW lists the same packages with an unambiguous signature, and the
     * winhttp request below is the end-to-end answer anyway. */
    printf("  TLS provider listed? ");
    {
        int found = 0;
        /* re-enumerate: `pi` was freed above, and the names are what matter */
        ULONG m = 0; SecPkgInfoW *pk = NULL;
        if (EnumerateSecurityPackagesW(&m, &pk) == SEC_E_OK) {
            for (ULONG k = 0; k < m; k++)
                if (pk[k].Name && wcsstr(pk[k].Name, L"Protocol Provider")) found = 1;
            if (pk) FreeContextBuffer(pk);
        }
        printf("%s\n", found ? "[yes]" : "[no - no Schannel TLS package]");
    }
}

/* Wine's winhttp does not have to use the same name path as ws2_32, so measure both: a Windows box
 * answers both, and a runner that answers one and not the other is a shape no Windows install makes. */
static void resolve_test(const char *host) {
    struct addrinfo hints, *ai = NULL;
    WSADATA wsa;
    int rc;
    WSAStartup(MAKEWORD(2, 2), &wsa);
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    rc = getaddrinfo(host, "443", &hints, &ai);
    printf("getaddrinfo(%s, 443) -> %d (%s) %s\n", host, rc, gai_strerrorA(rc),
           rc == 0 ? "[Wine DNS answers]" : "");
    if (rc == 0 && ai) freeaddrinfo(ai);
}

static void winhttps(const wchar_t *host, DWORD access) {
    HINTERNET hSession = NULL, hConnect = NULL, hRequest = NULL;
    DWORD err, status = 0, size = sizeof status;

    hSession = WinHttpOpen(L"Mozilla/5.0 (Windows NT 10.0; Win64; x64)", access,
                           WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!hSession) { printf("winhttp https://%ls: WinHttpOpen failed, err %lu\n", host, GetLastError()); return; }
    hConnect = WinHttpConnect(hSession, host, INTERNET_DEFAULT_HTTPS_PORT, 0);
    if (!hConnect) { printf("winhttp https://%ls: WinHttpConnect failed, err %lu\n", host, GetLastError()); goto out; }
    hRequest = WinHttpOpenRequest(hConnect, L"GET", L"/", NULL, WINHTTP_NO_REFERER,
                                  WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
    if (!hRequest) {
        err = GetLastError();
        printf("winhttp https://%ls: WinHttpOpenRequest failed, err %lu %s\n", host, err,
               err == ERROR_WINHTTP_INVALID_SERVER_RESPONSE ? "[no TLS behind winhttp]" : "");
        goto out;
    }
    if (!WinHttpSendRequest(hRequest, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)) {
        err = GetLastError();
        printf("winhttp https://%ls: send failed, err %lu (12007 name-not-resolved, 12175 handshake, 12200 cert)\n", host, err);
        goto out;
    }
    if (!WinHttpReceiveResponse(hRequest, NULL)) {
        printf("winhttp https://%ls: receive failed, err %lu\n", host, GetLastError()); goto out;
    }
    if (WinHttpQueryHeaders(hRequest, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                            WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX))
        printf("winhttp https://%ls -> HTTP %lu  [TLS works end to end]\n", host, status);
    else
        printf("winhttp https://%ls: connected, no status header, err %lu\n", host, GetLastError());
out:
    if (hRequest) WinHttpCloseHandle(hRequest);
    if (hConnect) WinHttpCloseHandle(hConnect);
    if (hSession) WinHttpCloseHandle(hSession);
}

static void wmi(void) {
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) { printf("CoInitializeEx -> 0x%08lx\n", hr); return; }
    MinimalLocator *loc = NULL;
    hr = CoCreateInstance(&CLSID_WbemLocator_local, NULL, CLSCTX_INPROC_SERVER,
                          &IID_IWbemLocator_local, (void **)&loc);
    printf("CoCreateInstance(WbemLocator) -> 0x%08lx %s\n", hr, FAILED(hr) ? "[no WMI]" : "");
    if (SUCCEEDED(hr) && loc) {
        void *services = NULL;
        ConnectServerFn connect = (ConnectServerFn)loc->vtbl[3];
        hr = connect(loc, SysAllocString(L"ROOT\\CIMV2"), NULL, NULL, NULL, 0, NULL, NULL, &services);
        printf("IWbemLocator::ConnectServer(ROOT\\CIMV2) -> 0x%08lx %s\n", hr,
               SUCCEEDED(hr) ? "[WMI answers]" : "");
    }
    CoUninitialize();
}

int main(void) {
    sspi_packages();
    resolve_test("example.com");
    puts("--- winhttp, default proxy ---");
    winhttps(L"example.com", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY);
    puts("--- winhttp, no proxy ---");
    winhttps(L"example.com", WINHTTP_ACCESS_TYPE_NO_PROXY);
    wmi();
    fflush(stdout);
    return 0;
}
