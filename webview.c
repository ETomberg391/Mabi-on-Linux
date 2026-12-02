/*
 * mabi-webview -- the launcher's window: a WebKit view pointed at the local interface, with nothing
 * else around it. This is the piece that makes the interface look and behave like an application
 * instead of a browser tab.
 *
 *   mabi-webview [--title T] [--class C] [--icon F] [--size WxH] URL
 *   mabi-webview --check            # loads the libraries and says whether a window is possible
 *
 * GTK and WebKitGTK are dlopen()ed at run time, never linked, so this binary needs nothing but glibc
 * and libdl: the same file runs on any x86_64 box, and where WebKitGTK is not installed --check fails
 * and the launcher falls back to WebKit's own MiniBrowser or the user's browser. (Longshot's launcher
 * does the same trick one level further up: one static-pie binary, GTK/winit opened at run time.)
 *
 * Build (no development packages needed, only a compiler and libc's headers):
 *   gcc -O2 -o mabi-webview webview.c -ldl
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/prctl.h>

typedef struct { double red, green, blue, alpha; } RGBA;

typedef void    (*fn_init)(int *, char ***);
typedef void   *(*fn_new)(void);
typedef void   *(*fn_window_new)(int);
typedef void    (*fn_set_title)(void *, const char *);
typedef void    (*fn_set_default_size)(void *, int, int);
typedef void    (*fn_set_wmclass)(void *, const char *, const char *);
typedef int     (*fn_set_icon_from_file)(void *, const char *, void **);
typedef void    (*fn_container_add)(void *, void *);
typedef void    (*fn_show_all)(void *);
typedef void    (*fn_load_uri)(void *, const char *);
typedef void    (*fn_set_bg)(void *, const RGBA *);
typedef void   *(*fn_get_settings)(void *);
typedef unsigned long (*fn_signal_connect)(void *, const char *, void *, void *, void *, int);
typedef void    (*fn_main)(void);
typedef void    (*fn_main_quit)(void);
typedef void    (*fn_object_set)(void *, const char *, ...);

static fn_init              gtk_init;
static fn_new               webkit_web_view_new;
static fn_window_new        gtk_window_new;
static fn_set_title         gtk_window_set_title;
static fn_set_default_size  gtk_window_set_default_size;
static fn_set_wmclass       gtk_window_set_wmclass;
static fn_set_icon_from_file gtk_window_set_icon_from_file;
static fn_container_add     gtk_container_add;
static fn_show_all          gtk_widget_show_all;
static fn_load_uri          webkit_web_view_load_uri;
static fn_set_bg            webkit_web_view_set_background_color;
static fn_get_settings      webkit_web_view_get_settings;
static fn_signal_connect    g_signal_connect_data;
static fn_main              gtk_main;
static fn_main_quit         gtk_main_quit;
static fn_object_set        g_object_set;

static void *lib_gtk, *lib_webkit;

/* The one library name pair that works wins. 4.1 is what Ubuntu 24.04 and Debian 12/13 ship; 4.0 is
 * older installs. Both are the same API for the handful of calls used here. */
static int open_libraries(void)
{
    static const char *const gtk_names[] = {"libgtk-3.so.0", NULL};
    static const char *const wk_names[]  = {"libwebkit2gtk-4.1.so.0", "libwebkit2gtk-4.0.so.0", NULL};
    int i;

    for (i = 0; gtk_names[i]; i++)
        if ((lib_gtk = dlopen(gtk_names[i], RTLD_NOW | RTLD_GLOBAL))) break;
    if (!lib_gtk) { fprintf(stderr, "mabi-webview: no GTK 3 (%s)\n", dlerror()); return 0; }

    for (i = 0; wk_names[i]; i++)
        if ((lib_webkit = dlopen(wk_names[i], RTLD_NOW | RTLD_GLOBAL))) break;
    if (!lib_webkit) { fprintf(stderr, "mabi-webview: no WebKitGTK (%s)\n", dlerror()); return 0; }

#define SYM(var, lib, name)                                                     \
    if (!(var = dlsym(lib, name))) {                                            \
        fprintf(stderr, "mabi-webview: %s is missing %s\n", #lib, name);        \
        return 0;                                                               \
    }
    SYM(gtk_init,               lib_gtk,     "gtk_init")
    SYM(gtk_window_new,         lib_gtk,     "gtk_window_new")
    SYM(gtk_window_set_title,   lib_gtk,     "gtk_window_set_title")
    SYM(gtk_window_set_default_size, lib_gtk, "gtk_window_set_default_size")
    SYM(gtk_window_set_wmclass, lib_gtk,     "gtk_window_set_wmclass")
    SYM(gtk_window_set_icon_from_file, lib_gtk, "gtk_window_set_icon_from_file")
    SYM(gtk_container_add,      lib_gtk,     "gtk_container_add")
    SYM(gtk_widget_show_all,    lib_gtk,     "gtk_widget_show_all")
    SYM(gtk_main,               lib_gtk,     "gtk_main")
    SYM(gtk_main_quit,          lib_gtk,     "gtk_main_quit")
    SYM(g_signal_connect_data,  lib_gtk,     "g_signal_connect_data")
    SYM(g_object_set,           lib_gtk,     "g_object_set")
    SYM(webkit_web_view_new,    lib_webkit,  "webkit_web_view_new")
    SYM(webkit_web_view_load_uri, lib_webkit, "webkit_web_view_load_uri")
    SYM(webkit_web_view_set_background_color, lib_webkit, "webkit_web_view_set_background_color")
    SYM(webkit_web_view_get_settings, lib_webkit, "webkit_web_view_get_settings")
#undef SYM
    return 1;
}

static void on_destroy(void *widget, void *data)
{
    (void) widget; (void) data;
    gtk_main_quit();
}

int main(int argc, char **argv)
{
    const char *title = "Mabinogi Launcher", *wmclass = "mabinogi-launcher", *icon = NULL, *url = NULL;
    int width = 1120, height = 780, i, check = 0;

    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--check"))            check = 1;
        else if (!strcmp(argv[i], "--title") && i + 1 < argc) title = argv[++i];
        else if (!strcmp(argv[i], "--class") && i + 1 < argc) wmclass = argv[++i];
        else if (!strcmp(argv[i], "--icon") && i + 1 < argc)  icon = argv[++i];
        else if (!strcmp(argv[i], "--size") && i + 1 < argc)  sscanf(argv[++i], "%dx%d", &width, &height);
        else if (argv[i][0] != '-')                  url = argv[i];
    }

    if (!open_libraries()) return 2;
    if (check) { puts("mabi-webview: GTK 3 and WebKitGTK loaded"); return 0; }
    if (!url) { fprintf(stderr, "mabi-webview: no URL given (mabi-webview http://127.0.0.1:PORT/)\n"); return 2; }

    gtk_init(NULL, NULL);

    void *win = gtk_window_new(0);                       /* GTK_WINDOW_TOPLEVEL */
    gtk_window_set_title(win, title);
    gtk_window_set_default_size(win, width, height);
    /* The DE groups windows, and looks up the taskbar icon, by this class. */
    gtk_window_set_wmclass(win, wmclass, title);
    if (icon) gtk_window_set_icon_from_file(win, icon, NULL);

    void *view = webkit_web_view_new();
    RGBA bg = {0.078, 0.086, 0.102, 1.0};                /* #14161A: painted before the page arrives,
                                                            so the window never flashes white */
    webkit_web_view_set_background_color(view, &bg);
    void *settings = webkit_web_view_get_settings(view);
    g_object_set(settings, "enable-developer-extras", 0, "enable-write-console-messages-to-stdout", 0, (char *) NULL);

    g_signal_connect_data(view, "destroy", (void (*) (void)) on_destroy, NULL, NULL, 0);
    gtk_container_add(win, view);
    gtk_widget_show_all(win);

    /* Closing or killing the launcher takes the window with it, rather than leaving a page that can no
     * longer reach its CGI behind. */
    prctl(PR_SET_PDEATHSIG, SIGTERM);

    webkit_web_view_load_uri(view, url);
    gtk_main();
    return 0;
}
