#!/usr/bin/env python3
"""Minimal ARM64 Mach-O parser, retargeter, single LC_MAIN trampoline injector, and ObjC class deduper."""
from __future__ import annotations

import struct
from pathlib import Path

FAT_MAGIC = b"\xca\xfe\xba\xbe"
MH_MAGIC_64 = b"\xcf\xfa\xed\xfe"
CPU_TYPE_ARM64 = 0x0100000C

LC_SYMTAB = 0x2
LC_LOAD_DYLIB = 0xC
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_DYLD_INFO_ONLY = 0x80000022
LC_LAZY_LOAD_DYLIB = 0x80000023
LC_MAIN = 0x80000028

DYLIB_COMMANDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB}

PLATFORM_MACOS = 1
PLATFORM_IOS = 2
PLATFORM_IOS_SIMULATOR = 7


def packed_version(version: str) -> int:
    parts = [int(p) for p in version.split(".")]
    if not (1 <= len(parts) <= 3):
        raise ValueError(f"Invalid version string: {version}")
    major = parts[0]
    minor = parts[1] if len(parts) > 1 else 0
    patch = parts[2] if len(parts) > 2 else 0
    return (major << 16) | (minor << 8) | patch


def cstring(buf: bytes | bytearray, offset: int) -> str:
    end = buf.find(b"\0", offset)
    if end < 0:
        raise ValueError(f"Unterminated string at offset {offset}")
    return bytes(buf[offset:end]).decode("utf-8", errors="replace")


def uleb128(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def find_bind_done(stream: bytes | bytearray) -> int:
    p = 0
    while p < len(stream):
        at = p
        op = stream[p] & 0xF0
        p += 1
        if op == 0x00:  # BIND_OPCODE_DONE
            return at
        if op == 0x40:  # BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM
            p = stream.index(0, p) + 1
        elif op in (0x20, 0x60, 0x70, 0x80, 0xA0, 0xC0):
            count = 2 if op == 0xC0 else 1
            for _ in range(count):
                while stream[p] & 0x80:
                    p += 1
                p += 1
        elif op not in (0x10, 0x30, 0x50, 0x90, 0xB0):
            raise ValueError(f"Unsupported dyld bind opcode 0x{op:x} at {at}")
    raise ValueError("Missing BIND_OPCODE_DONE in dyld bind stream")


class MachO:
    def __init__(self, path: str | Path):
        self.path = Path(path)
        raw = self.path.read_bytes()
        if raw[:4] == FAT_MAGIC:
            count = struct.unpack_from(">I", raw, 4)[0]
            for i in range(count):
                cpu, _sub, off, size, _align = struct.unpack_from(">IIIII", raw, 8 + 20 * i)
                if cpu == CPU_TYPE_ARM64:
                    raw = raw[off : off + size]
                    break
            else:
                raise ValueError(f"No ARM64 slice in {self.path}")
        if raw[:4] != MH_MAGIC_64:
            raise ValueError(f"Not a 64-bit little-endian Mach-O: {self.path}")
        if struct.unpack_from("<I", raw, 4)[0] != CPU_TYPE_ARM64:
            raise ValueError(f"Not ARM64 Mach-O: {self.path}")

        self.data = bytearray(raw)
        self.commands: list[tuple[int, int, int]] = []
        self.libraries: list[str] = []
        self.segments: list[dict] = []
        self.sections: list[dict] = []
        self._parse()

    def _parse(self) -> None:
        ncmds, sizeofcmds = struct.unpack_from("<II", self.data, 16)
        pos = 32
        end = 32 + sizeofcmds
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack_from("<II", self.data, pos)
            if cmdsize < 8 or pos + cmdsize > end:
                raise ValueError(f"Malformed load command at {pos}")
            self.commands.append((cmd, pos, cmdsize))
            if cmd in DYLIB_COMMANDS:
                str_off = struct.unpack_from("<I", self.data, pos + 8)[0]
                self.libraries.append(cstring(self.data, pos + str_off))
            elif cmd == LC_SEGMENT_64:
                segname = self.data[pos + 8 : pos + 24].rstrip(b"\0").decode("utf-8", "replace")
                vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", self.data, pos + 24)
                nsects = struct.unpack_from("<I", self.data, pos + 64)[0]
                self.segments.append(
                    dict(
                        name=segname,
                        cmd_pos=pos,
                        vmaddr=vmaddr,
                        vmsize=vmsize,
                        fileoff=fileoff,
                        filesize=filesize,
                        nsects=nsects,
                    )
                )
                for j in range(nsects):
                    sp = pos + 72 + 80 * j
                    sectname = self.data[sp : sp + 16].rstrip(b"\0").decode("utf-8", "replace")
                    seg = self.data[sp + 16 : sp + 32].rstrip(b"\0").decode("utf-8", "replace")
                    addr, sz, off = struct.unpack_from("<QQI", self.data, sp + 32)
                    self.sections.append(dict(name=sectname, segment=seg, address=addr, size=sz, offset=off))
            pos += cmdsize
        if pos != end:
            raise ValueError(f"Load command size mismatch: {pos} != {end}")

    def symbols(self) -> list[dict]:
        sym_cmd = next((c for c in self.commands if c[0] == LC_SYMTAB), None)
        if not sym_cmd:
            return []
        _, pos, _ = sym_cmd
        symoff, nsyms, stroff, strsize = struct.unpack_from("<IIII", self.data, pos + 8)
        strings = self.data[stroff : stroff + strsize]
        out = []
        for i in range(nsyms):
            strx, typ, sect, desc, value = struct.unpack_from("<IBBHQ", self.data, symoff + 16 * i)
            if not strx or (typ & 0xE0):
                continue
            sym = dict(name=cstring(strings, strx), type=typ, section=sect, desc=desc, address=value)
            if (typ & 0x0E) == 0 and (typ & 0x01):
                ordinal = (desc >> 8) & 0xFF
                sym["library"] = (
                    self.libraries[ordinal - 1] if 0 < ordinal <= len(self.libraries) else f"ordinal:{ordinal}"
                )
                sym["ordinal"] = ordinal
                sym["weak"] = bool(desc & 0x40)
            out.append(sym)
        return out

    def main_entry_offset(self) -> int:
        main_cmd = next((c for c in self.commands if c[0] == LC_MAIN), None)
        if not main_cmd:
            raise ValueError(f"No LC_MAIN command in {self.path}")
        _, pos, _ = main_cmd
        return struct.unpack_from("<Q", self.data, pos + 8)[0]

    def objc_class_names(self) -> list[tuple[int, str]]:
        """Return list of (file_offset, class_name) in __objc_classname sections."""
        result = []
        for sect in self.sections:
            if sect["name"] == "__objc_classname" and sect["offset"] > 0 and sect["size"] > 0:
                start = sect["offset"]
                end = start + sect["size"]
                p = start
                while p < end:
                    if self.data[p] == 0:
                        p += 1
                        continue
                    nul = self.data.find(b"\0", p, end)
                    if nul < 0:
                        break
                    result.append((p, bytes(self.data[p:nul]).decode("utf-8", "replace")))
                    p = nul + 1
        return result

    def retarget(
        self,
        destination: str | Path,
        platform: int,
        minos_version: str,
        sdk_version: str,
        replacements: dict[str, str],
    ) -> None:
        """Write a retargeted ARM64 copy with zero edits to __text instructions."""
        result = bytearray(self.data)
        minos = packed_version(minos_version)
        sdk = packed_version(sdk_version)
        new_cmds: list[bytes] = []

        for cmd, pos, size in self.commands:
            chunk = bytes(result[pos : pos + size])
            if cmd in DYLIB_COMMANDS:
                old = cstring(chunk, struct.unpack_from("<I", chunk, 8)[0])
                new_name = replacements.get(old, old).encode("utf-8") + b"\0"
                new_size = (24 + len(new_name) + 7) & ~7
                chunk = struct.pack("<IIIIII", cmd, new_size, 24, 0, 0x10000, 0x10000) + new_name
                chunk += bytes(new_size - len(chunk))
            elif cmd == LC_BUILD_VERSION:
                mut = bytearray(chunk)
                struct.pack_into("<III", mut, 8, platform, minos, sdk)
                chunk = bytes(mut)
            elif cmd == LC_VERSION_MIN_MACOSX:
                chunk = struct.pack("<IIIIII", LC_BUILD_VERSION, 24, platform, minos, sdk, 0)
            elif cmd == LC_CODE_SIGNATURE:
                # Re-signed later by codesign / Xcode
                continue
            new_cmds.append(chunk)

        payload = b"".join(new_cmds)
        first_sect = min(s["offset"] for s in self.sections if s["offset"] > 0)
        if 32 + len(payload) > first_sect:
            raise ValueError(
                f"Insufficient load-command header space: need {32 + len(payload)}, have {first_sect}"
            )

        old_sizeofcmds = struct.unpack_from("<I", result, 20)[0]
        span = max(old_sizeofcmds, len(payload))
        result[32 : 32 + span] = payload + bytes(span - len(payload))
        struct.pack_into("<II", result, 16, len(new_cmds), len(payload))

        dest = Path(destination)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(result)
        dest.chmod(0o755)


def inject_main_trampoline(
    path: str | Path,
    target_symbol: str = "_FactorioIOSMain",
    dylib_ordinal: int = 1,
) -> dict:
    """Install ONE 16-byte LC_MAIN entry trampoline and ONE __DATA_CONST bind slot.

    Leaves every single byte of __text completely untouched!
    """
    m = MachO(path)
    data = m.data

    if any(c == LC_CODE_SIGNATURE for c, _, _ in m.commands):
        raise ValueError("Inject trampoline before codesigning")

    dyld_cmd = next((c for c in m.commands if c[0] == LC_DYLD_INFO_ONLY), None)
    if not dyld_cmd:
        raise ValueError("Expected LC_DYLD_INFO_ONLY in target binary")
    _, dyld_pos, _ = dyld_cmd

    main_cmd = next((c for c in m.commands if c[0] == LC_MAIN), None)
    if not main_cmd:
        raise ValueError("Expected LC_MAIN in target binary")
    _, main_pos, _ = main_cmd

    # Find __TEXT, __DATA_CONST, __LINKEDIT segments and their indices
    seg_by_name = {}
    for idx, seg in enumerate(m.segments):
        seg_by_name[seg["name"]] = (idx, seg)

    text_idx, text_seg = seg_by_name["__TEXT"]
    dc_idx, dc_seg = seg_by_name["__DATA_CONST"]
    _le_idx, le_seg = seg_by_name["__LINKEDIT"]
    _ = text_idx

    # 16-byte aligned zero padding right before the first file-backed section
    first_sect = min(s["offset"] for s in m.sections if s["offset"] > 0)
    hdr_end = 32 + struct.unpack_from("<I", data, 20)[0]
    stub_off = (first_sect - 16) & ~15
    if stub_off < hdr_end:
        raise ValueError("No 16-byte padding available before first section")
    if data[stub_off : stub_off + 16] != bytes(16):
        raise ValueError(f"Header padding at 0x{stub_off:x} is not zero-filled")

    # 8-byte aligned zero slot at end of __DATA_CONST
    dc_last = max(s["offset"] + s["size"] for s in m.sections if s["segment"] == "__DATA_CONST")
    slot_off = (dc_last + 7) & ~7
    if slot_off + 8 > dc_seg["fileoff"] + dc_seg["filesize"]:
        raise ValueError("No 8-byte slot available in __DATA_CONST tail padding")
    if data[slot_off : slot_off + 8] != bytes(8):
        raise ValueError(f"__DATA_CONST tail slot at 0x{slot_off:x} is not zero-filled")

    # Write ARM64 trampoline: adrp x16, page; ldr x16, [x16, #off]; br x16; nop
    pc_vm = text_seg["vmaddr"] + stub_off
    ptr_vm = dc_seg["vmaddr"] + (slot_off - dc_seg["fileoff"])
    pages = ((ptr_vm & ~0xFFF) - (pc_vm & ~0xFFF)) >> 12
    if not (-(1 << 20) <= pages < (1 << 20)):
        raise ValueError(f"ADRP page delta out of range: {pages}")

    adrp = 0x90000010 | ((pages & 3) << 29) | (((pages >> 2) & 0x7FFFF) << 5)
    ldr = 0xF9400210 | (((ptr_vm & 0xFFF) // 8) << 10)
    br_x16 = 0xD61F0200
    nop = 0xD503201F
    struct.pack_into("<4I", data, stub_off, adrp, ldr, br_x16, nop)

    # Append a single classic dyld bind entry for target_symbol from dylib_ordinal
    bind_off, bind_size = struct.unpack_from("<II", data, dyld_pos + 16)
    old_bind = bytes(data[bind_off : bind_off + bind_size])
    done_at = find_bind_done(old_bind)

    if not (1 <= dylib_ordinal <= 15):
        raise ValueError(f"Ordinal must be 1..15 for compact opcode, got {dylib_ordinal}")

    extra = (
        bytes([0x10 | dylib_ordinal])  # BIND_OPCODE_SET_DYLIB_ORDINAL_IMM
        + b"\x40"  # BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM (flags=0)
        + target_symbol.encode("utf-8")
        + b"\x00"
        + b"\x51"  # BIND_OPCODE_SET_TYPE_IMM (BIND_TYPE_POINTER = 1)
        + b"\x60\x00"  # BIND_OPCODE_SET_ADDEND_SLEB (0)
        + bytes([0x70 | dc_idx])  # BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB
        + uleb128(slot_off - dc_seg["fileoff"])
        + b"\x90"  # BIND_OPCODE_DO_BIND
        + b"\x00"  # BIND_OPCODE_DONE
    )
    new_bind = old_bind[:done_at] + extra

    # Append new bind stream to end of __LINKEDIT (file end)
    new_bind_off = (len(data) + 7) & ~7
    data += bytes(new_bind_off - len(data))
    data += new_bind
    struct.pack_into("<II", data, dyld_pos + 16, new_bind_off, len(new_bind))

    # Update __LINKEDIT filesize and vmsize (16KB page aligned)
    le_pos = le_seg["cmd_pos"]
    le_foff = le_seg["fileoff"]
    new_le_fsize = len(data) - le_foff
    new_le_vmsize = (new_le_fsize + 0x3FFF) & ~0x3FFF
    struct.pack_into("<Q", data, le_pos + 32, new_le_vmsize)
    struct.pack_into("<Q", data, le_pos + 48, new_le_fsize)

    # Point LC_MAIN entryoff to our 16-byte trampoline; return original entryoff
    original_entryoff = struct.unpack_from("<Q", data, main_pos + 8)[0]
    struct.pack_into("<Q", data, main_pos + 8, stub_off)

    Path(path).write_bytes(data)
    return dict(
        original_entry_offset=original_entryoff,
        entry_stub_offset=stub_off,
        pointer_slot_offset=slot_off,
        bind_stream_offset=new_bind_off,
        bind_stream_size=len(new_bind),
        target_symbol=target_symbol,
        dylib_ordinal=dylib_ordinal,
    )


def dedupe_objc_classes(
    target_dylib: str | Path,
    reference_macho: MachO,
    prefixes: tuple[str, ...] = ("SDL",),
    exact: tuple[str, ...] = (),
) -> dict[str, str]:
    """Rename colliding ObjC implementation classes (never NSObject or system protocols)."""
    ref_names = {name for _, name in reference_macho.objc_class_names()}
    target = MachO(target_dylib)
    target_entries = target.objc_class_names()
    target_names = {name for _, name in target_entries}
    used = ref_names | target_names

    renames: dict[str, str] = {}
    for off, name in target_entries:
        if name not in ref_names:
            continue
        if name not in exact and not (prefixes and name.startswith(prefixes)):
            continue
        if name in renames:
            new_name = renames[name]
        else:
            new_name = _pick_same_length_name(name, used)
            renames[name] = new_name
            used.add(new_name)
        enc = new_name.encode("utf-8")
        assert len(enc) == len(name.encode("utf-8"))
        target.data[off : off + len(enc)] = enc

    if renames:
        Path(target_dylib).write_bytes(target.data)
    return renames


def _pick_same_length_name(name: str, used: set[str]) -> str:
    n = len(name)
    candidates = []
    if n >= 4 and name.startswith("SDL3"):
        candidates.append("FIO3" + name[4:])
        candidates.append("F3_" + name[3:])
    if n >= 3 and name.startswith("SDL"):
        candidates.append("FIO" + name[3:])
        candidates.append("FXL" + name[3:])
    for i in range(ord("A"), ord("Z") + 1):
        candidates.append(chr(i) + name[1:])
    for c in candidates:
        if len(c) == n and c not in used:
            return c
    raise ValueError(f"Could not find same-length non-colliding ObjC name for {name}")
