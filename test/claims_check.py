#!/usr/bin/env python3
"""Checks the Claim records of a database made by `lsd --write` against what macOS 26.7.2's lsd wrote for the same three probe applications
(test/claims/*.plist, registered on the Mac VM with lsregister -f; the expected values below are read from its store and from `lsregister -dump`).
usage: claims_check.py STORE     exit status = number of failures.  Our own code (BSD-2-Clause)."""
import struct, sys

ALPHABET = "\0 abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"[:64]


class Store:
    def __init__(s, data):
        s.d = data
        magic, ver = struct.unpack_from('<IB', data, 0)
        assert magic == 0x6c736462 and ver == 2, 'not a CSStore2'
        s.tables = {}
        cat = s.table_at(0x14)
        for tid, off in s.idmap(cat['idmap']):
            t = s.table_at(off)
            s.tables[t['name']] = t

    def table_at(s, off):
        name = s.d[off + 8:off + 56].split(b'\0')[0].decode()
        _, _, nextid, idmap = struct.unpack_from('<QQII', s.d, off + 56)
        return dict(name=name, idmap=idmap)

    def idmap(s, off):
        if off == 0xffffffff: return
        nb, = struct.unpack_from('<I', s.d, off)
        for b in range(nb):
            cnt, eo = struct.unpack_from('<II', s.d, off + 4 + 8 * b)
            for i in range(cnt):
                k, v = struct.unpack_from('<II', s.d, eo + 8 * i)
                if v != 0xffffffff: yield k, v

    def units(s, table):
        out = {}
        for uid, off in s.idmap(s.tables[table]['idmap']):
            hdr, ln = struct.unpack_from('<II', s.d, off)
            out[uid] = s.d[off + 8:off + 8 + ln]
        return out


st = Store(open(sys.argv[1], 'rb').read())
strs, arrs, bls, locs = st.units('<string>'), st.units('<array>'), st.units('BindingList'), st.units('LocalizedString')
claims, bundles = st.units('Claim'), st.units('Bundle')


def S(i):
    if i == 0: return ''
    if i & 3 == 1 and i not in strs:
        v, o = i >> 2, ''
        while v: o = ALPHABET[v & 63] + o; v >>= 6
        return o
    return strs[i].decode()


def A(i):
    p = arrs[i]; h, = struct.unpack_from('<I', p); n = h & 0xffffff
    return struct.unpack_from('<%d%s' % (n, 'H' if h >> 24 & 0x20 else 'I'), p, 4)


def BL(i):
    p = bls[i]; n, = struct.unpack_from('<I', p); o = 4; out = []
    for _ in range(n):
        c, k = struct.unpack_from('<II', p, o); o += 8
        out.append((S(c), [S(v) for v in struct.unpack_from('<%dI' % k, p, o)])); o += 4 * k
    return out


def claim(unit):
    w = struct.unpack('<11I', claims[unit])
    name = ''
    if w[5]: a, b, f = struct.unpack('<III', locs[w[5]]); name = S(b)
    return dict(key=w[0], one=w[1], flags=w[2], rank=w[3] & 0xffff, roles=w[3] >> 16, bundle=w[4], name=name, icon=S(w[7]), binds=BL(w[10]))


def of(identifier):
    for u, p in bundles.items():
        if S(struct.unpack_from('<I', p, 12)[0]) == identifier:
            return [claim(c) for c in A(struct.unpack_from('<I', p, 500)[0])]
    return None


UTI, EXT, OST, MIME, URLS = 'com.apple.uniform-type-identifier', 'public.filename-extension', 'com.apple.ostype', 'public.mime-type', 'public.url-scheme'
# (name, flags, rank, roles, icon, bindings): what the Mac's lsd wrote (dump: flags doc-type 0x20, url-type 0x40; rank 0 None 1 Alternate 2 Default 3 Owner;
# roles 1 None 2 Viewer 4 Editor 8 Shell)
EXPECT = {
    'test.claimprobe': [('Probe Text', 0x20, 3, 4, '', [(UTI, ['public.plain-text', 'public.html'])]),
                        ('Probe Ext', 0x20, 2, 2, 'probe.icns', [(EXT, ['prbx', 'prby']), (OST, ['PRBX']), (MIME, ['text/x-probe'])]),
                        ('Probe URL', 0x40, 2, 2, '', [(URLS, ['probeurl', 'probe2'])])],
    'Test.ClaimProbe2': [('', 0x20, 2, 2, '', [(EXT, ['prbz', '.dot']), (OST, ['prbz'])]),
                         ('Pkg Type', 0x28, 1, 8, '', [(UTI, ['public.plain-text'])]),
                         ('None Type', 0x20, 0, 1, 'probe', [(UTI, ['com.example.mytype'])]),
                         ('Wild', 0x620, 2, 2, '', [(UTI, ['public.data'])]),
                         ('URL2', 0x40, 2, 2, 'probeurl.icns', [(URLS, ['probeu'])])],
    'test.claimprobe3': [('A NSDocumentClass', 0x220, 2, 2, '', [(EXT, ['pra'])]), ('B Related', 0x20, 2, 2, '', [(EXT, ['prb'])]),
                         ('C InPlace', 0x20, 2, 2, '', [(EXT, ['prc'])]), ('D Wild', 0x420, 2, 2, '', [(UTI, ['public.data'])]),
                         ('E Star', 0x30, 2, 2, '', [(EXT, ['*'])]), ('F Collab', 0x20, 2, 2, '', [(EXT, ['prf'])]),
                         ('G Icon', 0x20, 2, 2, 'gg.icns', [(EXT, ['prg'])])],
}
fails = checks = 0
for ident, rows in EXPECT.items():
    got = of(ident)
    checks += 1
    if got is None or len(got) != len(rows):
        fails += 1; print('FAIL: %s: %s claims, expected %d' % (ident, None if got is None else len(got), len(rows))); continue
    for g, (name, flags, rank, roles, icon, binds) in zip(got, rows):
        checks += 1
        have = (g['name'], g['flags'], g['rank'], g['roles'], g['icon'], g['binds'])
        if have != (name, flags, rank, roles, icon, binds):
            fails += 1; print('FAIL: %s %r\n   have %r\n   want %r' % (ident, name, have, (name, flags, rank, roles, icon, binds)))
        elif g['one'] != 1 or g['key'] == 0:
            fails += 1; print('FAIL: %s %r: w0 key %#x w1 %d' % (ident, name, g['key'], g['one']))
        else: print('ok: %s %r' % (ident, name))
keys = [claim(c)['key'] for c in claims]
checks += 1
if len(set(keys)) != len(keys): fails += 1; print('FAIL: claim keys are not unique')


def bound(table, key):
    for u, p in st.units(table).items():
        n = len(p) // 8
        ks = struct.unpack_from('<%dI' % n, p); vs = struct.unpack_from('<%dI' % n, p, 4 * n)
        for k, v in zip(ks, vs):
            if k not in (0xeeeeeee1, 0xddddddd2) and S(k) == key: return A(v)
    return ()


# bindings: claim unit | 2
for table, key, ident, idx in (('ExtensionBinding', 'prbx', 'test.claimprobe', 1), ('OSTypeBinding', 'PRBX', 'test.claimprobe', 1), ('MIMEBinding', 'text/x-probe', 'test.claimprobe', 1),
                               ('URLSchemeBinding', 'probe2', 'test.claimprobe', 2), ('UTIBinding', 'public.html', 'test.claimprobe', 0), ('ExtensionBinding', '.dot', 'Test.ClaimProbe2', 0),
                               ('URLSchemeBinding', 'probeu', 'Test.ClaimProbe2', 4)):
    checks += 1
    for u, p in bundles.items():
        if S(struct.unpack_from('<I', p, 12)[0]) == ident: unit = A(struct.unpack_from('<I', p, 500)[0])[idx]
    if (unit | 2) not in bound(table, key): fails += 1; print('FAIL: %s[%s] lacks claim %#x' % (table, key, unit | 2))
    else: print('ok: %s[%s] has claim %#x' % (table, key, unit | 2))
print('%d checks, %d failures' % (checks, fails))
sys.exit(fails)
