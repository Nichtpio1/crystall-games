// SPDX-License-Identifier: GPL-3.0-only
// Crystall Games: the plain rules of crystall-overlay-x64.dll (overlay.c), without Windows, so the test can run them alone.
#ifndef CRYSTALL_OVERLAY_CORE_H
#define CRYSTALL_OVERLAY_CORE_H
#include <stddef.h>
#include <string.h>

#define CO_MAX_URL 8192          /* the longest address passed on */
#define CO_MAX_ANSWER 1023       /* OverlayBrowserProtocolNavigation_t holds 1024 bytes with the end */

/* The slot (in bytes) of the interface function one of steam_api64.dll's flat functions jumps to:
 *     mov rax,[rcx] ; jmp [rax+disp]
 * -1 when the code is anything else; nothing is replaced then. */
static inline int co_slot(const unsigned char *code)
{
    int disp;
    size_t i = 3;
    if (code[0] != 0x48 || code[1] != 0x8b || code[2] != 0x01) return -1;
    if (code[i] == 0x48) i++;                             /* an optional REX.W */
    if (code[i] != 0xff) return -1;
    if (code[i + 1] == 0xa0) memcpy(&disp, code + i + 2, sizeof disp);
    else if (code[i + 1] == 0x60) disp = (signed char)code[i + 2];
    else if (code[i + 1] == 0x20) disp = 0;
    else return -1;
    return disp >= 0 && disp < 2048 && disp % 8 == 0 ? disp : -1;
}

/* An http or https address of printable characters, short enough to pass on. */
static inline int co_is_page(const char *url)
{
    size_t n = 0;
    if (!url || (strncmp(url, "https://", 8) && strncmp(url, "http://", 7))) return 0;
    for (; url[n]; n++) if (n >= CO_MAX_URL || (unsigned char)url[n] < 0x21 || (unsigned char)url[n] > 0x7e) return 0;
    return n > 8;
}

/* A protocol a game asks the overlay's browser to hand back ("ms-xal-..."): letters, digits, '+', '-' and '.', a letter first. */
static inline int co_is_protocol(const char *name)
{
    size_t n = 0;
    if (!name || !((name[0] >= 'a' && name[0] <= 'z') || (name[0] >= 'A' && name[0] <= 'Z'))) return 0;
    for (; name[n]; n++) {
        char c = name[n];
        if (n >= 100 || !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.')) return 0;
    }
    return strcmp(name, "http") && strcmp(name, "https") && strcmp(name, "file") && strcmp(name, "javascript");
}

/* The answer file's text as the address given to the game: one line of printable characters. Its length, or 0 for "closed without signing in". */
static inline size_t co_answer(char *text, size_t n)
{
    size_t i;
    while (n && (unsigned char)text[n - 1] <= 0x20) n--;
    if (n > CO_MAX_ANSWER) n = 0;
    for (i = 0; i < n; i++) if ((unsigned char)text[i] < 0x21 || (unsigned char)text[i] > 0x7e) { n = 0; break; }
    text[n] = 0;
    return n;
}
#endif
