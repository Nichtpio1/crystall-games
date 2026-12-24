// SPDX-License-Identifier: GPL-3.0-only
// Crystall Games: stands in for Steam's gameoverlayrenderer64.dll in the Minecraft games.
//
// Minecraft Legends signs in to Microsoft in the browser of Steam's overlay. It checks that the overlay is on, calls
// ISteamFriends::ActivateGameOverlayToWebPage with the sign-in address and waits for OverlayBrowserProtocolNavigation_t, the
// address the page ends on. The Dock runs Valve's client without its window, so there is no overlay: "Link accounts" loaded for ever.
//
// steam_api64.dll loads this file into the game from Steam's folder, where the app puts it before the start (CrystallSignIn.swift). It
// answers those three calls: the overlay is on, a page is left for the app in C:\ProgramData\Crystall\SignIn\<name>.ask, and the address the
// app writes to <name>.answer goes to the game as the callback Steam would have sent. Everything else stays with Valve's client.
// Only pointers are exchanged (the interface objects' tables and steam_api64.dll's two callback functions), no code is changed.
// The addresses hold sign-in codes: the log never shows them, and both files are deleted as soon as they are read.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include "core.h"

#define PARENT "C:\\ProgramData\\Crystall"
#define FOLDER PARENT "\\SignIn"
#define TABLE 256                                        /* slots copied of an interface's table */

enum { OVERLAY_ACTIVATED = 331, PROTOCOL_NAVIGATION = 349 };

typedef struct { int user, id; unsigned char *param; int size; } CallbackMsg;
typedef struct { unsigned char active, by_user, pad[2]; unsigned int app, pid; } Activated;
typedef struct { char uri[1024]; } Navigation;
typedef struct { int id, size; union { Activated activated; Navigation navigation; } u; } Event;

typedef int (*GetHandleFn)(void);
typedef void *(*InterfaceFn)(void);
typedef char (*GetCallbackFn)(int pipe, CallbackMsg *msg);
typedef void (*FreeCallbackFn)(int pipe);
typedef char (*ProtocolFn)(void *self, const char *protocol);

static CRITICAL_SECTION g_lock;
static Event g_queue[8];
static int g_count, g_delivering, g_pipe, g_user;
static char g_protocol[128], g_wait[MAX_PATH];
static GetCallbackFn g_get;
static FreeCallbackFn g_free;
static GetHandleFn g_get_user, g_get_pipe;
static ProtocolFn g_register;

static void say(const char *text)
{
    DWORD wrote;
    HANDLE h = GetStdHandle(STD_ERROR_HANDLE);
    OutputDebugStringA(text);
    if (h && h != INVALID_HANDLE_VALUE) WriteFile(h, text, (DWORD)strlen(text), &wrote, NULL);
}

static void push(const Event *e)
{
    EnterCriticalSection(&g_lock);
    if (g_count < (int)(sizeof g_queue / sizeof *g_queue)) g_queue[g_count++] = *e;
    LeaveCriticalSection(&g_lock);
}

static void push_active(int on)
{
    Event e;
    char id[16] = "";
    memset(&e, 0, sizeof e);
    GetEnvironmentVariableA("SteamAppId", id, sizeof id);
    e.id = OVERLAY_ACTIVATED; e.size = sizeof e.u.activated;
    e.u.activated.active = on != 0;
    e.u.activated.app = strtoul(id, NULL, 10);
    e.u.activated.pid = GetCurrentProcessId();
    push(&e);
}

static int readable(const void *p, size_t n, int write)
{
    MEMORY_BASIC_INFORMATION m;
    DWORD ok = PAGE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY;
    if (!write) ok |= PAGE_READONLY | PAGE_EXECUTE_READ;
    if (!p || !VirtualQuery(p, &m, sizeof m) || m.State != MEM_COMMIT || !(m.Protect & ok) || (m.Protect & PAGE_GUARD)) return 0;
    return (const char *)p + n <= (const char *)m.BaseAddress + m.RegionSize;
}

/* ---- the callbacks steam_api64.dll fetches: ours first, then Valve's ---- */

static char WINAPI get_callback(int pipe, CallbackMsg *msg)
{
    int ours = 0;
    if (pipe == g_pipe) {
        EnterCriticalSection(&g_lock);
        if (g_count && !g_delivering) {
            msg->user = g_user; msg->id = g_queue[0].id; msg->size = g_queue[0].size;
            msg->param = (unsigned char *)&g_queue[0].u;
            g_delivering = ours = 1;
        }
        LeaveCriticalSection(&g_lock);
    }
    return ours ? 1 : g_get(pipe, msg);
}

static void WINAPI free_callback(int pipe)
{
    int ours = 0;
    if (pipe == g_pipe) {
        EnterCriticalSection(&g_lock);
        if (g_delivering) {
            g_count--;
            memmove(g_queue, g_queue + 1, (size_t)g_count * sizeof *g_queue);
            memset(g_queue + g_count, 0, sizeof *g_queue);
            g_delivering = 0; ours = 1;
        }
        LeaveCriticalSection(&g_lock);
    }
    if (!ours) g_free(pipe);
}

/* A game may have named its protocol before this file was ready: Microsoft's library uses "ms-xal-" and the game's number, which the
 * game's program holds as text. */
static void find_protocol(char *out)
{
    static const char want[] = "ms-xal-";
    char *base = (char *)GetModuleHandleA(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
    int i, k;
    for (i = 0; i < nt->FileHeader.NumberOfSections; i++) {
        const char *p = base + s[i].VirtualAddress, *end = p + s[i].Misc.VirtualSize;
        if ((s[i].Characteristics & IMAGE_SCN_MEM_EXECUTE) || !(s[i].Characteristics & IMAGE_SCN_CNT_INITIALIZED_DATA) || !readable(p, 1, 0)) continue;
        while (end - p > 40 && (p = memchr(p, 'm', (size_t)(end - p) - 40))) {
            if (!memcmp(p, want, 7)) {
                for (k = 7; k < 39 && ((p[k] >= '0' && p[k] <= '9') || (p[k] >= 'a' && p[k] <= 'f')); k++) {}
                if (k >= 15) { memcpy(out, p, (size_t)k); out[k] = 0; return; }
            }
            p++;
        }
    }
}

/* ---- the interface functions ---- */

static char WINAPI overlay_enabled(void *self) { (void)self; return 1; }

static char WINAPI register_protocol(void *self, const char *protocol)
{
    if (co_is_protocol(protocol)) {
        EnterCriticalSection(&g_lock);
        lstrcpynA(g_protocol, protocol, sizeof g_protocol);
        LeaveCriticalSection(&g_lock);
        say("[crystall-overlay] the game asked to get its sign-in address back\n");
    }
    if (g_register) g_register(self, protocol);
    return 1;
}

static void WINAPI open_page(void *self, const char *url, int mode)
{
    static LONG counter;
    char name[64], part[MAX_PATH], done[MAX_PATH], text[256], protocol[128];
    HANDLE h;
    DWORD wrote;
    BOOL ok;
    (void)self; (void)mode;

    if (!co_is_page(url)) return;                        /* the game's own "you can close this" page: the sheet is closed already */
    EnterCriticalSection(&g_lock);
    lstrcpyA(protocol, g_protocol);
    LeaveCriticalSection(&g_lock);
    if (!protocol[0]) find_protocol(protocol);
    if (!protocol[0]) lstrcpyA(protocol, "-");
    CreateDirectoryA(PARENT, NULL);
    CreateDirectoryA(FOLDER, NULL);
    snprintf(name, sizeof name, "%020llu-%lu-%ld", (unsigned long long)GetTickCount64(), GetCurrentProcessId(), InterlockedIncrement(&counter));
    snprintf(part, sizeof part, "%s\\%s.part", FOLDER, name);
    snprintf(done, sizeof done, "%s\\%s.ask", FOLDER, name);
    h = CreateFileA(part, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    ok = h != INVALID_HANDLE_VALUE;
    if (ok) {
        ok = WriteFile(h, protocol, (DWORD)strlen(protocol), &wrote, NULL) && WriteFile(h, "\n", 1, &wrote, NULL) &&
             WriteFile(h, url, (DWORD)strlen(url), &wrote, NULL) && WriteFile(h, "\n", 1, &wrote, NULL);
        CloseHandle(h);
        ok = ok && MoveFileExA(part, done, MOVEFILE_REPLACE_EXISTING);
        if (!ok) DeleteFileA(part);
    }
    if (!ok) {
        snprintf(text, sizeof text, "[crystall-overlay] could not leave the page for the app (error %lu)\n", GetLastError());
        say(text);
        push_active(1); push_active(0);                  /* as if the player closed it: the game stops waiting */
        return;
    }
    EnterCriticalSection(&g_lock);
    snprintf(g_wait, sizeof g_wait, "%s\\%s.answer", FOLDER, name);
    LeaveCriticalSection(&g_lock);
    say("[crystall-overlay] the game opens a page; the app shows it\n");
    push_active(1);
}

/* ---- the exchange of the pointers ---- */

/* Gives `object` a copy of its table; the caller changes slots in it before the object uses it. */
static void **copy_table(void ***object, int *slots)
{
    void **copy;
    int n = TABLE;
    if (!readable(object, sizeof *object, 1) || !readable(*object, 8, 0)) return NULL;
    while (n > 8 && !readable(*object - 1, (size_t)(n + 1) * 8, 0)) n /= 2;
    if (!(copy = VirtualAlloc(NULL, (TABLE + 1) * 8, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE))) return NULL;
    memcpy(copy, *object - 1, (size_t)(n + 1) * 8);      /* with the slot before it (the class's own description) */
    *slots = n;
    return copy + 1;
}

static int flat_slot(HMODULE api, const char *name)
{
    const unsigned char *code = (const unsigned char *)(void *)GetProcAddress(api, name);
    return code ? co_slot(code) : -1;
}

/* The interface object as the game gets it: steam_api64.dll's own accessor, whichever version it was built with. */
static void ***object_of(HMODULE api, const char *what)
{
    char name[64];
    int v;
    for (v = 30; v > 0; v--) {
        InterfaceFn get;
        snprintf(name, sizeof name, "SteamAPI_%s_v%03d", what, v);
        if ((get = (InterfaceFn)(void *)GetProcAddress(api, name))) return get();
    }
    return NULL;
}

static int take_interfaces(HMODULE api)
{
    int page = flat_slot(api, "SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage");
    int protocol = flat_slot(api, "SteamAPI_ISteamFriends_RegisterProtocolInOverlayBrowser");
    int enabled = flat_slot(api, "SteamAPI_ISteamUtils_IsOverlayEnabled");
    void ***friends = object_of(api, "SteamFriends"), ***utils = object_of(api, "SteamUtils"), **f, **u;
    int nf = 0, nu = 0;

    if (page < 0 || enabled < 0 || !friends || !utils) return 0;
    f = copy_table(friends, &nf);
    u = copy_table(utils, &nu);
    if (!f || !u || page / 8 >= nf || protocol / 8 >= nf || enabled / 8 >= nu) {
        if (f) VirtualFree(f - 1, 0, MEM_RELEASE);
        if (u) VirtualFree(u - 1, 0, MEM_RELEASE);
        return 0;
    }
    f[page / 8] = (void *)open_page;
    if (protocol >= 0) {
        g_register = (ProtocolFn)f[protocol / 8];
        f[protocol / 8] = (void *)register_protocol;
    }
    u[enabled / 8] = (void *)overlay_enabled;
    InterlockedExchangePointer((void *volatile *)friends, f);
    InterlockedExchangePointer((void *volatile *)utils, u);
    return 1;
}

/* The place in steam_api64.dll's own data that holds `value` (it looks both functions up by name and keeps them there). */
static void **kept_pointer(HMODULE api, void *value)
{
    char *base = (char *)api;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
    int i;
    for (i = 0; value && i < nt->FileHeader.NumberOfSections; i++) {
        void **p = (void **)(base + s[i].VirtualAddress), **end = (void **)(base + s[i].VirtualAddress + (s[i].Misc.VirtualSize & ~7u));
        if (!(s[i].Characteristics & IMAGE_SCN_MEM_WRITE)) continue;
        for (; p < end && readable(p, 8, 1); p++) if (*p == value) return p;
    }
    return NULL;
}

static int take_callbacks(HMODULE api, HMODULE client)
{
    void *get = (void *)GetProcAddress(client, "Steam_BGetCallback"), *release = (void *)GetProcAddress(client, "Steam_FreeLastCallback");
    void **a = kept_pointer(api, get), **b = kept_pointer(api, release);
    if (!a || !b) return 0;
    g_get = (GetCallbackFn)get; g_free = (FreeCallbackFn)release;
    InterlockedExchangePointer((void *volatile *)b, (void *)free_callback);
    InterlockedExchangePointer((void *volatile *)a, (void *)get_callback);
    return 1;
}

/* The app's answer: the address the page ended on, or nothing when the player closed the page. */
static void look_for_answer(void)
{
    char path[MAX_PATH], text[CO_MAX_ANSWER + 64];
    Event e;
    HANDLE h;
    DWORD got = 0;
    size_t n;

    EnterCriticalSection(&g_lock);
    lstrcpyA(path, g_wait);
    LeaveCriticalSection(&g_lock);
    if (!path[0]) return;
    h = CreateFileA(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    if (!ReadFile(h, text, sizeof text - 1, &got, NULL)) got = 0;
    CloseHandle(h);
    DeleteFileA(path);
    EnterCriticalSection(&g_lock);
    if (!strcmp(path, g_wait)) g_wait[0] = 0;
    LeaveCriticalSection(&g_lock);
    n = co_answer(text, got);
    if (n) {
        memset(&e, 0, sizeof e);
        e.id = PROTOCOL_NAVIGATION; e.size = sizeof e.u.navigation;
        memcpy(e.u.navigation.uri, text, n + 1);
        push(&e);
        SecureZeroMemory(&e, sizeof e);
    }
    SecureZeroMemory(text, sizeof text);
    push_active(0);
    say(n ? "[crystall-overlay] signed in: the address went back to the game\n" : "[crystall-overlay] the page was closed\n");
}

static DWORD WINAPI worker(void *unused)
{
    HMODULE api = NULL, client = NULL;
    int interfaces = 0, callbacks = 0, tries = 0;
    (void)unused;
    for (;;) {
        Sleep(interfaces && callbacks ? 200 : tries < 1200 ? 50 : 1000);
        tries++;
        if (interfaces && callbacks) { look_for_answer(); continue; }
        if (!api && !(api = GetModuleHandleA("steam_api64.dll"))) continue;
        if (!client && !(client = GetModuleHandleA("steamclient64.dll"))) continue;
        if (!g_get_user) {
            g_get_pipe = (GetHandleFn)(void *)GetProcAddress(api, "SteamAPI_GetHSteamPipe");
            g_get_user = (GetHandleFn)(void *)GetProcAddress(api, "SteamAPI_GetHSteamUser");
            if (!g_get_pipe || !g_get_user) return 0;
        }
        if (!(g_user = g_get_user()) || !(g_pipe = g_get_pipe())) continue;     /* SteamAPI_Init is not through yet */
        if (!callbacks) callbacks = take_callbacks(api, client);
        if (callbacks && !interfaces) {
            interfaces = take_interfaces(api);
            if (interfaces) say("[crystall-overlay] ready: pages the game opens in Steam's overlay are shown by the app\n");
            else if (tries > 1200) { say("[crystall-overlay] this game's Steam library is not known; its pages stay closed\n"); return 0; }
        }
    }
}

/* What Valve's client and steam_api64.dll look up in the overlay's library. */
__declspec(dllexport) char IsOverlayEnabled(void) { return 1; }
__declspec(dllexport) char BOverlayNeedsPresent(void) { return 0; }
__declspec(dllexport) char SteamOverlayIsUsingGamepad(void) { return 0; }
__declspec(dllexport) char SteamOverlayIsUsingKeyboard(void) { return 0; }
__declspec(dllexport) char SteamOverlayIsUsingMouse(void) { return 0; }
__declspec(dllexport) char ValveIsScreenshotsHooked(void) { return 0; }
__declspec(dllexport) void ValveHookScreenshots(char on) { (void)on; }
__declspec(dllexport) void SetNotificationPosition(int position) { (void)position; }
__declspec(dllexport) void SetNotificationInset(int x, int y) { (void)x; (void)y; }

BOOL WINAPI DllMain(HINSTANCE self, DWORD why, void *reserved)
{
    HMODULE stays;                                       /* never unloaded: its functions stay in the tables */
    HANDLE t;
    (void)reserved;
    if (why == DLL_PROCESS_ATTACH) {
        GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (const char *)&g_lock, &stays);
        DisableThreadLibraryCalls(self);
        InitializeCriticalSection(&g_lock);
        if ((t = CreateThread(NULL, 0, worker, NULL, 0, NULL))) CloseHandle(t);
    }
    return TRUE;
}
