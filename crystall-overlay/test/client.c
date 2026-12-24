// SPDX-License-Identifier: GPL-3.0-only
// A made-up steamclient64.dll for the test: one callback of its own (id 7), counted when it is released.
#include <windows.h>
typedef struct { int user, id; unsigned char *param; int size; } CallbackMsg;
static int waiting = 1; __declspec(dllexport) int g_released;
__declspec(dllexport) char Steam_BGetCallback(int pipe, CallbackMsg *m)
{ static unsigned char d[4]; (void)pipe; if (!waiting) return 0; m->user = 1; m->id = 7; m->param = d; m->size = 4; return 1; }
__declspec(dllexport) void Steam_FreeLastCallback(int pipe) { (void)pipe; waiting = 0; g_released++; }
