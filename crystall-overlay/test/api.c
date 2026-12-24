// SPDX-License-Identifier: GPL-3.0-only
// A made-up steam_api64.dll for the test, built the way Valve's is: interface objects with a table, flat functions that jump into it,
// and the client's two callback functions kept in its own data.
#include <windows.h>
#include <string.h>
typedef struct { int user, id; unsigned char *param; int size; } CallbackMsg;
typedef struct { void **table; int calls; } Object;
static char (*g_get)(int, CallbackMsg *); static void (*g_free)(int);
static void *friends_table[80], *utils_table[40]; static Object friends, utils; static int user;
static void page(Object *o, const char *url, int mode) { (void)url; (void)mode; o->calls++; }
static char protocol(Object *o, const char *p) { (void)p; o->calls += 100; return 1; }
static char enabled(Object *o) { (void)o; return 0; }
static int other(Object *o, int a) { return o->calls * 0 + a + 1; }
#define JUMP(name, disp) __declspec(dllexport) __attribute__((naked)) void name(void) \
    { __asm__(".byte 0x48,0x8b,0x01,0x48,0xff,0xa0\n .long " #disp "\n"); }
JUMP(SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage, 0xf0)
JUMP(SteamAPI_ISteamFriends_RegisterProtocolInOverlayBrowser, 0x250)
JUMP(SteamAPI_ISteamUtils_IsOverlayEnabled, 0x88)
JUMP(SteamAPI_ISteamFriends_Other, 0x10)
__declspec(dllexport) int SteamAPI_GetHSteamUser(void) { return user; }
__declspec(dllexport) int SteamAPI_GetHSteamPipe(void) { return user; }
__declspec(dllexport) void *SteamAPI_SteamFriends_v017(void) { return user ? &friends : NULL; }
__declspec(dllexport) void *SteamAPI_SteamUtils_v010(void) { return user ? &utils : NULL; }
__declspec(dllexport) int real_calls(void) { return friends.calls; }
__declspec(dllexport) void init(void)
{
    HMODULE c = LoadLibraryA("steamclient64.dll"); int i;
    for (i = 0; i < 80; i++) friends_table[i] = (void *)other;
    for (i = 0; i < 40; i++) utils_table[i] = (void *)other;
    friends_table[0xf0 / 8] = (void *)page; friends_table[0x250 / 8] = (void *)protocol; utils_table[0x88 / 8] = (void *)enabled;
    friends.table = friends_table; utils.table = utils_table;
    g_get = (void *)GetProcAddress(c, "Steam_BGetCallback"); g_free = (void *)GetProcAddress(c, "Steam_FreeLastCallback");
    LoadLibraryA("gameoverlayrenderer64.dll");
    Sleep(300); user = 1;
}
__declspec(dllexport) void run(void (*f)(int id, const void *param, int size))
{ CallbackMsg m; while (g_get(1, &m)) { f(m.id, m.param, m.size); g_free(1); } }
