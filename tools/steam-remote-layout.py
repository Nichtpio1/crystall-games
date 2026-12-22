#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Crystall Games: where IClientRemoteClientManager's methods are in the client builds Dock supports, and how Steam posts its
streaming events. Static analysis only (compare-client-wrappers.py of bcd-dock does the parsing); nothing of Steam is run.

  steam-remote-layout.py COMPARE_CLIENT_WRAPPERS_PY STEAMCLIENT64_DLL OUT_TXT
"""
import importlib.util, re, struct, sys

spec = importlib.util.spec_from_file_location('wrappers', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
p, out = w.Image(sys.argv[2]), open(sys.argv[3], 'w')
def say(*a): print(*a, file=out)

say('sha256', p.sha256)
engine = p.slots(p.vtable('CSteamClient'))
say('CSteamClient has', len(engine), 'slots')
def field(rva):
    text = [t for _, t, _ in p.disassemble(*p.extent(rva))]
    return [m[1] for t in text for m in [re.match(r'mov rax, qword ptr \[r[a-z0-9]+ \+ (0x[0-9a-f]+)\]$', t)] if m], len(text)
for slot in (8, 13, 43, 53, 54, 55, 56, 57, 58):
    try: say('engine slot', slot, hex(engine[slot]), 'returns field', *field(engine[slot]))
    except Exception as e: say('engine slot', slot, 'error', e)

# Which bundle field the object with the interface's method table is stored in
table = p.vtable('IClientRemoteClientManagerMap')
say('IClientRemoteClientManagerMap at', hex(table))
for m in re.finditer(rb'[\x48\x4c]\x8d[\x05\x0d\x15\x1d\x25\x2d\x35\x3d]', p.code):
    at = p.text[0]+m.start()
    if at+7+struct.unpack_from('<i', p.image, at+3)[0] != table: continue
    chunk = p.chunk(at)
    say('table installed at', hex(at), 'in', hex(chunk[0]))
    for c in re.finditer(rb'\xe8', p.code):
        site = p.text[0]+c.start()
        if site+5+struct.unpack_from('<i', p.image, site+1)[0] == chunk[0]:
            say('  built from', hex(site), '|', ' ; '.join(t for _, t, _ in p.disassemble(site, min(site+40, p.text[1]))[:7]))

WANTED = {'SetUIReadyForStream', 'StreamingAudioPreparationComplete', 'StreamingAudioFinished', 'ProcessStreamAvailable', 'ProcessStreamShutdown',
    'UpdateStreamClientResolution', 'ProcessStreamClientConnected', 'ProcessStreamClientDisconnected', 'UpdateStreamClientNetworkUtilization',
    'BGetStreamTransportSignal', 'SendStreamTransportSignal', 'BIsStreamingSupported', 'BIsStreamingEnabled', 'SetStreamingEnabled',
    'BIsStreamingSessionActive', 'BIsStreamingSessionActiveForGame', 'StopStreamingSession', 'LaunchAppProgress', 'LaunchAppResult',
    'SetRemoteDeviceAuthorized', 'SetStreamingDriversInstalled', 'SetStreamingPIN', 'BIsRemoteLaunch', 'NotifySettingsChanged',
    'BIsStreamingDisabledBySystemPolicy', 'BGetStreamingClientConfig', 'GetRemoteClientCount', 'GetRemoteClientName'}
slots = p.slots(table)
say('methods', len(slots))
for n, rva in enumerate(slots):
    names = w.normalized(p, rva)[2]
    name = next((x for x in names if x != 'IClientRemoteClientManager' and re.fullmatch(r'[A-Za-z0-9_]+', x)), names[:2])
    say('slot %3d %s %s' % (n, hex(rva), name))
    if name in WANTED:
        body, constants, _ = w.normalized(p, rva)
        say('    ids', [hex(c) for c in constants])
        say('    '+' ; '.join(body))

# Events: the number is a constant beside the size of what is posted
say('events')
for number in range(1100000, 1100070):
    for m in re.finditer(re.escape(struct.pack('<I', number)), p.code):
        at = p.text[0]+m.start(); chunk = p.chunk(at)
        if not chunk: continue
        text = [(a, t) for a, t, _ in p.disassemble(*chunk) if at-70 <= a <= at+45]
        if not any('0x%x' % number in t for _, t in text): continue
        say('event +%d at %s in %s: %s' % (number-1100000, hex(at), hex(chunk[0]), ' ; '.join(t for _, t in text)))
