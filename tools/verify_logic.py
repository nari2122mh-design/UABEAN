"""Équivalent Python de la logique Swift (parser/writer UnityFS, LZ4 block, scan).
But : valider les algorithmes/offsets avant compilation iOS sur GitHub Actions.
stdlib uniquement.
"""
import struct

def align16(pos): return ((pos + 15) // 16) * 16

# ---------- LZ4 block (miroir de LZ4Block.swift) ----------
def lz4_decompress(src, expected):
    out = bytearray(); i = 0
    while i < len(src):
        token = src[i]; i += 1
        lit = token >> 4
        if lit == 15:
            while True:
                b = src[i]; i += 1; lit += b
                if b != 255: break
        out += src[i:i+lit]; i += lit
        if i >= len(src): break
        off = src[i] | (src[i+1] << 8); i += 2
        mlen = token & 0x0F
        if mlen == 15:
            while True:
                b = src[i]; i += 1; mlen += b
                if b != 255: break
        mlen += 4
        start = len(out) - off
        for k in range(mlen): out.append(out[start+k])
    assert len(out) == expected, (len(out), expected)
    return bytes(out)

# match path: "abcd" + copie offset 4 x8
assert lz4_decompress(bytes([0x44]) + b"abcd" + struct.pack("<H", 4), 12) == b"abcdabcdabcd"
# literal-only long (>=15 -> extension)
payload = bytes(range(65, 65+100))
def lit_only(data):
    n = len(data); out = bytearray()
    if n < 15: out.append(n << 4)
    else:
        out.append(0xF0); rem = n - 15
        while rem >= 255: out.append(255); rem -= 255
        out.append(rem)
    return bytes(out) + data
assert lz4_decompress(lit_only(payload), len(payload)) == payload
print("[ok] LZ4 block: match + litteraux longs")

# ---------- Writer UnityFS none (miroir de UnityFSWriter) ----------
def cstr(s): return s.encode() + b"\0"
def pack_bundle(version, player, engine, files):
    data = b"".join(f[2] for f in files)
    bi = bytearray(b"\0"*16)
    bi += struct.pack(">iIIIH", 1, len(data), len(data), 0, 0)[:0]  # placeholder remplacé ci-dessous
    bi = bytearray(b"\0"*16)
    bi += struct.pack(">i", 1) + struct.pack(">IIH", len(data), len(data), 0)
    if version >= 9: bi += struct.pack(">Q", 0)
    bi += struct.pack(">i", len(files))
    off = 0
    for name, flags, blob in files:
        bi += struct.pack(">qqI", off, len(blob), flags) + cstr(name); off += len(blob)
    hdr = bytearray(); hdr += cstr("UnityFS") + struct.pack(">I", version) + cstr(player) + cstr(engine)
    size_pos = len(hdr); hdr += b"\0"*8
    hdr += struct.pack(">III", len(bi), len(bi), 64)
    if version >= 7:
        hdr += b"\0" * (align16(len(hdr)) - len(hdr))
    out = bytes(hdr) + bytes(bi) + data
    out = out[:size_pos] + struct.pack(">q", len(out)) + out[size_pos+8:]
    return out

# ---------- Parser UnityFS (miroir de UnityFSParser, none + LZ4) ----------
class R:
    def __init__(self, b): self.b = b; self.pos = 0
    def bytes(self, n): v = self.b[self.pos:self.pos+n]; assert len(v) == n; self.pos += n; return v
    def u32(self): return struct.unpack(">I", self.bytes(4))[0]
    def i32(self): return struct.unpack(">i", self.bytes(4))[0]
    def u16(self): return struct.unpack(">H", self.bytes(2))[0]
    def i64(self): return struct.unpack(">q", self.bytes(8))[0]
    def u64(self): return struct.unpack(">Q", self.bytes(8))[0]
    def cstr(self):
        e = self.b.index(b"\0", self.pos); v = self.b[self.pos:e].decode(); self.pos = e+1; return v
    def align(self, a): self.pos = ((self.pos + a - 1)//a)*a

def parse_bundle(blob):
    r = R(blob)
    assert r.cstr() == "UnityFS"
    version = r.u32(); player = r.cstr(); engine = r.cstr()
    _size = r.i64(); comp_bi = r.u32(); uncomp_bi = r.u32(); flags = r.u32()
    if version >= 7: r.align(16)
    start = r.pos
    comp = flags & 0x3F
    if flags & 0x80:
        r.pos = len(blob) - comp_bi; bi_raw = r.bytes(comp_bi); r.pos = start
    else:
        bi_raw = r.bytes(comp_bi)
    data_start = r.pos
    def decomp(raw, expected, cf):
        if cf == 0: assert len(raw) == expected; return raw
        if cf in (2, 3): return lz4_decompress(raw, expected)
        raise AssertionError(f"comp {cf}")
    br = R(decomp(bi_raw, uncomp_bi, comp)); br.bytes(16)
    nblocks = br.i32(); blocks = []
    for _ in range(nblocks):
        u, c, f = br.u32(), br.u32(), br.u16()
        off = br.u64() if version >= 9 else None
        blocks.append((u, c, f, off))
    nnodes = br.i32(); dirs = []
    for _ in range(nnodes):
        dirs.append((br.i64(), br.i64(), br.u32(), br.cstr()))
    stream = bytearray(); cursor = data_start
    for u, c, f, off in blocks:
        p = data_start + off if (version >= 9 and off is not None) else cursor
        stream += decomp(blob[p:p+c], u, f & 0x3F); cursor = p + c
    return version, player, engine, [(name, bytes(stream[o:o+s])) for o, s, _f, name in dirs]

assets = b"\x00\x00HelloPlayer\x00" + "ScoreNiveau".encode("utf-16-le") + b"\x00\x00"
files = [("CAB-abc123/CAB-abc123.assets", 4, assets),
         ("CAB-abc123/data.txt", 0, "Bonjour le monde\n".encode())]
blob = pack_bundle(8, "2022.3.10f1", "2022.3.10f1", files)
version, player, engine, nodes = parse_bundle(blob)
assert (version, player, engine) == (8, "2022.3.10f1", "2022.3.10f1")
assert nodes == [(n, d) for n, _f, d in files], nodes
print("[ok] UnityFS none v8: header aligne 16, BlocksInfo, extraction exacte")

# v9 avec offset de bloc
blob9 = pack_bundle(9, "2022.3.10f1", "2022.3.10f1", files)
v9, _p, _e, n9 = parse_bundle(blob9)
assert v9 == 9 and n9 == [(n, d) for n, _f, d in files]
print("[ok] UnityFS none v9: BlockInfo.offset u64 lu")

# même longueur: HelloPlayer (11) -> HelloWorld! (11), puis repack + reparse
mut = bytearray(nodes[0][1]); idx = mut.index(b"HelloPlayer")
mut[idx:idx+11] = b"HelloWorld!"
blob2 = pack_bundle(8, player, engine, [(nodes[0][0], 4, bytes(mut)), (nodes[1][0], 0, nodes[1][1])])
_n = parse_bundle(blob2)[3]
assert b"HelloWorld!" in _n[0][1] and b"HelloPlayer" not in _n[0][1]
print("[ok] remplacement meme longueur + repack + reparse")

# scan UTF-8 (miroir simplifié Swift)
def scan_utf8(data, minlen=4):
    out, i = [], 0
    while i < len(data):
        if 0x20 <= data[i] != 0x7F:
            s = i
            while i < len(data) and 0x20 <= data[i] != 0x7F: i += 1
            try: t = data[s:i].decode()
            except UnicodeDecodeError: continue
            if len(t) >= minlen: out.append((s, t))
        else:
            i += 1
    return out
found = scan_utf8(nodes[0][1])
assert any(t == "HelloPlayer" for _o, t in found), found
print("[ok] scan phrases:", found[:3])
print("ALL OK")
