#!/usr/bin/env python3
"""Checks the Service records `lsd --write` makes for the probe application (test/services/Info.plist): 44 bytes each, listed by Bundle.services (offset 508),
the values Apple's client reads back from them (the same lines on macOS 15.8.3 and on pearOS with test/services_probe.m).
usage: services_check.py STORE CLAIMS_CHECK_PY.  Our own code (BSD-2-Clause)."""
import struct, sys

src = open(sys.argv[2]).read()
exec(src[src.index('ALPHABET ='):src.index("st = Store(")])
st = Store(open(sys.argv[1], 'rb').read())
strs, arrs, bls, bundles, services = (st.units(n) for n in ('<string>', '<array>', 'BindingList', 'Bundle', 'Service'))
exec(src[src.index('def S(i):'):src.index('def claim(unit)')])

got = []
for unit, p in bundles.items():
    a = struct.unpack_from('<I', p, 508)[0]
    for u in (A(a) if a else ()):
        r = services[u]
        assert len(r) == 44, len(r)
        w = struct.unpack('<11I', r)
        assert w[0] == unit, 'bundle of a service'
        got.append(tuple(S(i) for i in w[1:7]) + (struct.unpack('<i', r[28:32])[0], BL(w[8]) if w[8] else [], BL(w[9]) if w[9] else [], w[10]))
U, B = 'com.apple.uniform-type-identifier', 'com.apple.nspboard-type'
want = [
    ('', 'ServiceProbe', 'upper', 'Pear Probe/Upper Case', 'U', 'probe data', 3000, [(U, ['public.utf8-plain-text']), (B, ['NSStringPboardType', 'Pear Board Type'])],
     [(U, ['public.utf8-plain-text'])], 0),
    ('', 'ServiceProbe', 'restricted', 'Pear Probe Restricted', '', '', -1, [(U, ['public.file-url'])], [], 1)]
fail = 0
if [(g[:7], sorted(g[7]), sorted(g[8]), g[9]) for g in got] != [(w[:7], sorted(w[7]), sorted(w[8]), w[9]) for w in want]:
    print('got ', got, '\nwant', want); fail = 1
sys.exit(fail)
