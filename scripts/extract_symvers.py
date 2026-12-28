#!/usr/bin/env python3
"""
Extract uncompressed ARM64 kernel Image from an Android boot.img and rebuild
an exact Linux 5.4 Module.symvers (64-bit __ksymtab + __kcrctab) verified
against a stock .ko from the device.

Usage:
    python3 extract_symvers.py <boot.img> <reference.ko> <output_Module.symvers>
"""
import gzip
import struct
import subprocess
import sys


def extract_image(boot_path: str) -> bytes:
    data = open(boot_path, "rb").read()
    pos = 0
    while True:
        idx = data.find(b"\x1f\x8b\x08", pos)
        if idx == -1:
            break
        try:
            dec = gzip.decompress(data[idx:])
            if len(dec) > 5_000_000 and dec[0x38:0x3C] == b"ARMd":
                return dec
        except Exception:
            pass
        pos = idx + 1

    idx = data.find(b"ARMd")
    while idx != -1:
        if idx >= 0x38 and len(data) - (idx - 0x38) > 5_000_000:
            return data[idx - 0x38 :]
        idx = data.find(b"ARMd", idx + 1)

    raise RuntimeError("Could not locate ARM64 Image in boot.img")


def get_ref_crcs(ko_path: str) -> dict:
    out = subprocess.check_output(["modprobe", "--dump-modversions", ko_path], text=True)
    res = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            res[parts[1]] = int(parts[0], 16)
    return res


def find_cstr(img: bytes, s: str) -> list:
    pat = b"\x00" + s.encode() + b"\x00"
    out, p = [], 0
    while True:
        i = img.find(pat, p)
        if i == -1:
            break
        out.append(i + 1)
        p = i + 1
    return out


def main():
    if len(sys.argv) != 4:
        print(f"Usage: {sys.argv[0]} <boot.img> <reference.ko> <Module.symvers>")
        sys.exit(1)

    boot_path, ko_path, out_path = sys.argv[1:4]
    img = extract_image(boot_path)
    ref = get_ref_crcs(ko_path)

    for anchor in ("memcpy", "memset", "module_layout"):
        if anchor not in ref:
            raise RuntimeError(f"Reference module missing anchor symbol: {anchor}")

    def find_u32(val: int) -> list:
        pat = struct.pack("<I", val)
        hits, p = [], 0
        while True:
            i = img.find(pat, p)
            if i == -1:
                break
            hits.append(i)
            p = i + 1
        return hits

    c_memcpy = find_u32(ref["memcpy"])[0]
    c_memset = min(find_u32(ref["memset"]), key=lambda x: abs(x - c_memcpy))
    c_ml = min(find_u32(ref["module_layout"]), key=lambda x: abs(x - c_memcpy))

    d_memset = (c_memset - c_memcpy) // 4
    d_ml = (c_ml - c_memcpy) // 4

    t_memcpy = find_cstr(img, "memcpy")[0]
    t_memset = find_cstr(img, "memset")[0]
    t_ml = min(find_cstr(img, "module_layout"), key=lambda x: abs(x - t_memcpy))

    E0, va_base, stride = None, None, 24
    for E in range(max(0, c_memcpy - 0x200000), c_memcpy, 8):
        p1 = struct.unpack_from("<Q", img, E + 8)[0]
        if (p1 & 0xFFF) == (t_memcpy & 0xFFF) and (p1 >> 40) >= 0xFFFFFF:
            p2 = struct.unpack_from("<Q", img, E + stride * d_memset + 8)[0]
            p3 = struct.unpack_from("<Q", img, E + stride * d_ml + 8)[0]
            if p2 - p1 == (t_memset - t_memcpy) and p3 - p1 == (t_ml - t_memcpy):
                E0 = E
                va_base = p1 - t_memcpy
                break

    if E0 is None:
        raise RuntimeError("Could not match 64-bit __ksymtab to __kcrctab")

    def read_entry(idx: int):
        e = E0 + idx * stride
        if e < 0 or e + 24 > len(img):
            return None
        val, name_va, _ = struct.unpack_from("<QQQ", img, e)
        if val < va_base or name_va < va_base:
            return None
        off = name_va - va_base
        end = img.find(b"\x00", off, off + 256)
        if end <= off:
            return None
        raw = img[off:end]
        if not all(32 < b < 127 for b in raw):
            return None
        crc = struct.unpack_from("<I", img, c_memcpy + idx * 4)[0]
        return raw.decode("ascii"), crc

    i = 0
    while read_entry(i - 1) is not None:
        i -= 1

    syms = {}
    j = i
    while True:
        r = read_entry(j)
        if r is None:
            break
        syms[r[0]] = r[1]
        j += 1

    # Linux 5.4 modpost requires 4 tabs (5th field = optional namespace)
    with open(out_path, "w") as f:
        for name, crc in syms.items():
            f.write(f"0x{crc:08x}\t{name}\tvmlinux\tEXPORT_SYMBOL_GPL\t\n")

    matched = sum(1 for k, v in ref.items() if syms.get(k) == v)
    mismatched = sum(1 for k, v in ref.items() if k in syms and syms[k] != v)
    print(f"Extracted {len(syms)} symbols -> {out_path} (verified: {matched} matched, {mismatched} mismatched)")


if __name__ == "__main__":
    main()
