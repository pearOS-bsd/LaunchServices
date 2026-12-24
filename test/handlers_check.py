#!/usr/bin/env python3
"""Checks the HandlerPref records `lsd --write` makes from an LSHandlers file (test/handlers_check.sh): layout of LSHandlerPref (0xec bytes) and the
binding (unit | 1) under the tag.  usage: handlers_check.py STORE CLAIMS_CHECK_PY.  Our own code (BSD-2-Clause)."""
import struct, sys

src = open(sys.argv[2]).read()
exec(src[src.index('ALPHABET ='):src.index("st = Store(")])          # the CSStore2 reader of claims_check.py
st = Store(open(sys.argv[1], 'rb').read())
strs = st.units('<string>')


def S(i):
    if i == 0: return ''
    if i & 3 == 1 and i not in strs:
        v, o = i >> 2, ''
        while v: o = ALPHABET[v & 63] + o; v >>= 6
        return o
    return strs[i].decode()


got = []
for u, p in st.units('HandlerPref').items():
    assert len(p) == 0xec, len(p)
    key, one, tag, cls = struct.unpack_from('<IIII', p, 0)
    roles = tuple(S(i) for i in struct.unpack_from('<6I', p, 16))
    version = struct.unpack_from('<3Q', p, 40 + 32 * 5)
    got.append((S(cls), S(tag), roles, version, struct.unpack_from('<I', p, 0xe8)[0]))
want = [
    ('com.apple.uniform-type-identifier', 'com.pearos.probe.type', ('', 'com.pearos.b', '', '', '', 'com.pearos.a'), (1, 2, 0), 700000000),
    ('public.url-scheme', 'pearprobe', ('', '', '', '', '', 'com.pearos.a'), (0, 0, 0), 0),
]
bad = 0
if sorted(got) != sorted(want):
    print('HandlerPref records:', got, '\nexpected:', want); bad = 1
sys.exit(bad)
