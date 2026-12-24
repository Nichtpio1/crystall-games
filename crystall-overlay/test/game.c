// SPDX-License-Identifier: GPL-3.0-only
// The test's game: signs in twice the way Minecraft Legends does, with this program in the app's place; the second time the page is closed.
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include "../core.h"
#define DIR "C:\\ProgramData\\Crystall\\SignIn\\"
static int fails; static char order[256], uri[1024];
static const char *volatile g_named = "ms-xal-00000000445d26cc://auth";
static void check(const char *what, int ok) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); fails += !ok; }
static void got(int id, const void *p, int size)
{
    char t[32];
    if (id == 331) snprintf(t, sizeof t, "331=%d/%d ", *(const unsigned char *)p, size); else snprintf(t, sizeof t, "%d/%d ", id, size);
    strcat(order, t);
    if (id == 349) strcpy(uri, p);
}
static int ask(char *name, char *text, size_t n)
{
    WIN32_FIND_DATAA f; char path[MAX_PATH]; DWORD r = 0; HANDLE h = FindFirstFileA(DIR "*.ask", &f);
    if (h == INVALID_HANDLE_VALUE) return 0;
    FindClose(h); strcpy(name, f.cFileName); snprintf(path, sizeof path, DIR "%s", name);
    h = CreateFileA(path, GENERIC_READ, 0, NULL, OPEN_EXISTING, 0, NULL); ReadFile(h, text, (DWORD)n - 1, &r, NULL); text[r] = 0; CloseHandle(h);
    DeleteFileA(path); return 1;
}
static void answer(const char *name, const char *text)
{
    char path[MAX_PATH], tmp[MAX_PATH]; DWORD w; HANDLE h;
    snprintf(path, sizeof path, DIR "%.*s.answer", (int)(strlen(name) - 4), name); snprintf(tmp, sizeof tmp, "%s.part", path);
    h = CreateFileA(tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL); WriteFile(h, text, (DWORD)strlen(text), &w, NULL); CloseHandle(h);
    MoveFileExA(tmp, path, MOVEFILE_REPLACE_EXISTING);
}
#define GET(type, name) type name = (type)(void *)GetProcAddress(api, #name)
int main(void)
{
    HMODULE api = LoadLibraryA("steam_api64.dll"); char name[MAX_PATH], text[9000]; int i;
    static char url[4000] = "https://login.live.com/oauth20_authorize.srf?client_id=1&redirect_uri=ms-xal-1://auth&state=";
    typedef void *(*Obj)(void); typedef void (*Page)(void *, const char *, int); typedef char (*Reg)(void *, const char *);
    typedef char (*En)(void *); typedef int (*Oth)(void *, int); typedef void (*Run)(void (*)(int, const void *, int)); typedef int (*Num)(void);
    GET(Num, init); GET(Run, run); GET(Num, real_calls); GET(Obj, SteamAPI_SteamFriends_v017); GET(Obj, SteamAPI_SteamUtils_v010);
    GET(Page, SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage); GET(Reg, SteamAPI_ISteamFriends_RegisterProtocolInOverlayBrowser);
    GET(En, SteamAPI_ISteamUtils_IsOverlayEnabled); GET(Oth, SteamAPI_ISteamFriends_Other);
    void *f, *u; unsigned char longjump[] = {0x48,0x8b,0x01,0xff,0xa0,0xf0,0,0,0}, near8[] = {0x48,0x8b,0x01,0x48,0xff,0x60,0x18}, bad[] = {0x40,0x53,0x48,0x83,0xec,0x20,0,0,0};
    check("rules: slots", co_slot(longjump) == 0xf0 && co_slot(near8) == 0x18 && co_slot(bad) == -1);
    check("rules: pages", co_is_page("https://login.live.com/x") && !co_is_page("file:///C:/x.html") && !co_is_page("https://a b") && !co_is_page(NULL));
    check("rules: protocols", co_is_protocol("ms-xal-00000000445d26cc") && !co_is_protocol("https") && !co_is_protocol("a b") && !co_is_protocol(""));
    init(); f = SteamAPI_SteamFriends_v017(); u = SteamAPI_SteamUtils_v010();
    for (i = 0; i < 100 && !SteamAPI_ISteamUtils_IsOverlayEnabled(u); i++) Sleep(50);
    check("the overlay counts as on", SteamAPI_ISteamUtils_IsOverlayEnabled(u) == 1);
    check("other functions stay Steam's", SteamAPI_ISteamFriends_Other(f, 4) == 5);
    SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage(f, "https://login.live.com/early", 1);
    check("a protocol named too early is found in the game", ask(name, text, sizeof text) && !strncmp(text, g_named, strlen(g_named) - 7) && text[strlen(g_named) - 7] == '\n');
    answer(name, ""); for (i = 0; i < 60 && !strstr(order, "331=0"); i++) { Sleep(50); run(got); }
    { char *own = strstr(order, "7/4 "); check("Steam's own callback still arrives", own && *(int *)(void *)GetProcAddress(GetModuleHandleA("steamclient64.dll"), "g_released") == 1); }
    check("the protocol is taken and passed on", SteamAPI_ISteamFriends_RegisterProtocolInOverlayBrowser(f, "ms-xal-1") == 1 && real_calls() == 100);
    for (i = (int)strlen(url); i < 2600; i++) url[i] = 'a';
    order[0] = 0; SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage(f, url, 1);
    check("a page is left for the app, protocol first", ask(name, text, sizeof text) && !strncmp(text, "ms-xal-1\n", 9) && !strncmp(text + 9, url, strlen(url)) && !strcmp(text + 9 + strlen(url), "\n"));
    run(got); check("the game hears that the overlay opened", !strcmp(order, "331=1/12 "));
    answer(name, "ms-xal-1://auth?code=abc&state=1\n"); order[0] = 0;
    for (i = 0; i < 60 && !strstr(order, "331=0"); i++) { Sleep(50); run(got); }
    check("then the address, then that it closed", !strcmp(order, "349/1024 331=0/12 ") && !strcmp(uri, "ms-xal-1://auth?code=abc&state=1"));
    SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage(f, "file:///CloseSteamOverlay.html", 1);
    check("the game's closing page is not shown", !ask(name, text, sizeof text));
    order[0] = 0; SteamAPI_ISteamFriends_ActivateGameOverlayToWebPage(f, "https://login.live.com/again", 1);
    check("a second try is left too", ask(name, text, sizeof text)); answer(name, "");
    for (i = 0; i < 60 && !strstr(order, "331=0"); i++) { Sleep(50); run(got); }
    check("a closed page only says that it closed", !strcmp(order, "331=1/12 331=0/12 "));
    check("Steam's own page function was not used", real_calls() == 100);
    { WIN32_FIND_DATAA d; HANDLE h = FindFirstFileA(DIR "*.a*", &d); check("no file with a code is left", h == INVALID_HANDLE_VALUE); }
    printf("%d failures\n", fails); fflush(stdout); return fails != 0;
}
