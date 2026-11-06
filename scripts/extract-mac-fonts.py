#!/usr/bin/env python3
"""Copies the Mac's own fonts out of its system disk, for the native preview.

Reads the HFS volume in Code Beige's emulator disk (an Apple-partitioned image
or a bare volume), takes the font resources (FOND, NFNT, FONT, sfnt) from the
System file and every suitcase in System Folder:Fonts, and writes them to one
resource file, with the ROM's fonts (Chicago 12 is only there) and the name
of the system font the Mac uses (a 'sysf' resource: Charcoal when the
Appearance extension puts it in Chicago's place). The preview draws text
with them, so it draws what the Mac draws. They stay on this Mac: the fonts are Apple's and are never shipped.

  scripts/extract-mac-fonts.py [disk image] [--output file] [--system-font name]

Defaults: Code Beige's system disk (~/.codebeige/environment.json) and
~/.codebeige/fonts/Mac Fonts.rsrc.
"""
import argparse
import json
import pathlib
import struct
import sys

FONT_TYPES = (b'FOND', b'NFNT', b'FONT', b'sfnt')


class HFSVolume:
    """Just enough of HFS (not HFS Plus) to list folders and read forks."""

    def __init__(self, path):
        self.file = open(path, 'rb')
        self.base = self.find_volume()
        mdb = self.read_at(self.base + 1024, 162)
        if mdb[:2] != b'BD':
            raise SystemExit("That disk's volume isn't HFS.")
        self.block_size = struct.unpack('>I', mdb[20:24])[0]
        self.first_block = struct.unpack('>H', mdb[28:30])[0]
        self.blessed = struct.unpack('>I', mdb[92:96])[0]  # the System Folder
        extents_size = struct.unpack('>I', mdb[130:134])[0]
        catalog_size = struct.unpack('>I', mdb[146:150])[0]
        self.overflow = {}
        overflow_tree = self.read_extents(self.parse_extents(mdb[134:146]), extents_size)
        for key, record in self.leaf_records(overflow_tree):
            # forkType, fileNum, startBlock
            fork, number, start = key[0], struct.unpack('>I', key[1:5])[0], struct.unpack('>H', key[5:7])[0]
            self.overflow.setdefault((number, fork), []).append((start, self.parse_extents(record[:12])))
        catalog = self.read_file(4, 0, self.parse_extents(mdb[150:162]), catalog_size)  # the catalog is file 4
        self.children = {}
        for key, record in self.leaf_records(catalog):
            parent = struct.unpack('>I', key[1:5])[0]
            name = key[6:6 + key[5]].decode('mac_roman')
            kind = record[0]
            if kind == 1:  # folder
                self.children.setdefault(parent, {})[name] = ('folder', struct.unpack('>I', record[6:10])[0], None)
            elif kind == 2:  # file
                self.children.setdefault(parent, {})[name] = ('file', struct.unpack('>I', record[20:24])[0], record)

    def find_volume(self):
        head = self.read_at(0, 2)
        if head != b'ER':
            return 0
        entry = 1
        while True:
            pm = self.read_at(entry * 512, 512)
            if pm[:2] != b'PM':
                raise SystemExit('No HFS partition on that disk.')
            count, start = struct.unpack('>II', pm[4:12])
            kind = pm[48:80].split(b'\0')[0]
            if kind == b'Apple_HFS':
                return start * 512
            entry += 1
            if entry > count:
                raise SystemExit('No HFS partition on that disk.')

    def read_at(self, offset, length):
        self.file.seek(offset)
        return self.file.read(length)

    @staticmethod
    def parse_extents(data):
        return [struct.unpack('>HH', data[i:i + 4]) for i in range(0, 12, 4)]

    def read_extents(self, extents, length):
        out = bytearray()
        for start, count in extents:
            if count == 0 or len(out) >= length:
                break
            out += self.read_at(self.base + self.first_block * 512 + start * self.block_size, count * self.block_size)
        return bytes(out[:length])

    def leaf_records(self, tree):
        node_size = struct.unpack('>H', tree[32:34])[0]
        node = struct.unpack('>I', tree[24:28])[0]  # first leaf
        while node:
            data = tree[node * node_size:(node + 1) * node_size]
            forward, _, kind, _, count = struct.unpack('>IIbBH', data[:12])
            if kind != -1:
                break
            for i in range(count):
                start = struct.unpack('>H', data[node_size - 2 * (i + 1):node_size - 2 * i])[0]
                key_length = data[start]
                key = data[start + 1:start + 1 + key_length]
                record = data[start + ((key_length + 2) & ~1):]
                yield key, record
            node = forward

    def read_file(self, number, fork, extents, length):
        """A fork's first three extents, then the rest from the extents overflow file."""
        extents = list(extents)
        have = sum(count for _, count in extents)
        for start, more in sorted(self.overflow.get((number, fork), [])):
            if start >= have:
                extents += more
                have += sum(count for _, count in more)
        return self.read_extents(extents, length)

    def fork(self, record, resource):
        number = struct.unpack('>I', record[20:24])[0]
        if resource:
            length, extents = struct.unpack('>I', record[36:40])[0], self.parse_extents(record[86:98])
        else:
            length, extents = struct.unpack('>I', record[26:30])[0], self.parse_extents(record[74:86])
        return self.read_file(number, 0xFF if resource else 0, extents, length)

    def folder(self, parent, name):
        entry = self.children.get(parent, {}).get(name)
        return entry[1] if entry and entry[0] == 'folder' else None


def resources(fork):
    """{(type, id): (name, data)} from a resource fork."""
    if len(fork) < 16:
        return {}
    data_offset, map_offset = struct.unpack('>II', fork[:8])
    rmap = fork[map_offset:]
    types_offset, names_offset = struct.unpack('>HH', rmap[24:28])
    types = rmap[types_offset:]
    out = {}
    for t in range(struct.unpack('>H', types[:2])[0] + 1):
        kind, count, refs = struct.unpack('>4sHH', types[2 + 8 * t:10 + 8 * t])
        for r in range(count + 1):
            ref = types[refs + 12 * r:refs + 12 * r + 12]
            rid, name_at = struct.unpack('>hh', ref[:4])
            offset = int.from_bytes(ref[5:8], 'big')
            length = struct.unpack('>I', fork[data_offset + offset:data_offset + offset + 4])[0]
            body = fork[data_offset + offset + 4:data_offset + offset + 4 + length]
            name = None
            if name_at != -1:
                at = names_offset + name_at
                name = rmap[at + 1:at + 1 + rmap[at]]
            out[(kind, rid)] = (name, body)
    return out


def font_record_length(data):
    """A FONT/NFNT record's length, from its own header."""
    font_type, first, last = struct.unpack('>Hhh', data[:6])
    height, = struct.unpack('>h', data[14:16])
    row_words, = struct.unpack('>H', data[24:26])
    glyphs = last - first + 3
    length = 26 + row_words * 2 * height + 4 * glyphs
    if font_type & 0x0002:
        length += 2 * glyphs  # glyph-width table
    if font_type & 0x0001:
        length += 2 * glyphs  # image-height table
    return length


def rom_fonts(path):
    """FONT and NFNT resources in a Mac ROM: a linked list whose head is found
    through the long at 0x1A (as BasiliskII's find_rom_resource walks it)."""
    rom = pathlib.Path(path).read_bytes()
    out = {}
    head = struct.unpack('>I', rom[0x1A:0x1E])[0]
    entry = struct.unpack('>I', rom[head:head + 4])[0]
    seen = set()
    while entry and entry not in seen and entry + 24 <= len(rom):
        seen.add(entry)
        following, data, kind, rid = struct.unpack('>III4sh', rom[entry + 4:entry + 22])[1:]
        if kind in (b'FONT', b'NFNT') and data + 26 <= len(rom):
            out[(kind, rid)] = (None, rom[data:data + font_record_length(rom[data:data + 26])])
        entry = following
    return out


def write_resource_file(path, found):
    """A resource fork, written as an ordinary file."""
    data = bytearray()
    names = bytearray()
    by_type = {}
    for (kind, rid), (name, body) in sorted(found.items()):
        name_at = -1
        if name is not None:
            name_at = len(names)
            names += bytes([len(name)]) + name
        by_type.setdefault(kind, []).append((rid, name_at, len(data)))
        data += struct.pack('>I', len(body)) + body
    kinds = sorted(by_type)
    type_list = bytearray(struct.pack('>H', len(kinds) - 1))
    refs = bytearray()
    refs_start = 2 + 8 * len(kinds)
    for kind in kinds:
        entries = by_type[kind]
        type_list += struct.pack('>4sHH', kind, len(entries) - 1, refs_start + len(refs))
        for rid, name_at, offset in entries:
            refs += struct.pack('>hhB', rid, name_at, 0) + offset.to_bytes(3, 'big') + b'\0\0\0\0'
    header_size = 256
    map_body = bytearray(16 + 4 + 2 + 2)
    types_offset = 28
    names_offset = types_offset + len(type_list) + len(refs)
    map_body += struct.pack('>HH', types_offset, names_offset)
    rmap = map_body + type_list + refs + names
    map_offset = header_size + len(data)
    header = struct.pack('>IIII', header_size, map_offset, len(data), len(rmap))
    rmap[:16] = header
    out = header + bytes(header_size - 16) + data + rmap
    path.write_bytes(out)


def environment_rom():
    try:
        environment = json.loads((pathlib.Path.home() / '.codebeige' / 'environment.json').read_text())
        return environment['emulator']['romFile']
    except (OSError, KeyError, ValueError):
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('disk', nargs='?', type=pathlib.Path)
    parser.add_argument('--system-font', help='the system font the Mac uses, if not the one guessed')
    parser.add_argument('--output', type=pathlib.Path,
                        default=pathlib.Path.home() / '.codebeige' / 'fonts' / 'Mac Fonts.rsrc')
    args = parser.parse_args()
    disk = args.disk
    if disk is None:
        environment = json.loads((pathlib.Path.home() / '.codebeige' / 'environment.json').read_text())
        disk = pathlib.Path(environment['emulator']['systemDisk'])
    volume = HFSVolume(disk)
    system_folder = volume.blessed
    sources = []
    entry = volume.children.get(system_folder, {}).get('System')
    if entry and entry[0] == 'file':
        sources.append(('System', entry[2]))
    fonts_folder = volume.folder(system_folder, 'Fonts')
    for name, entry in sorted(volume.children.get(fonts_folder, {}).items()):
        if entry[0] == 'file':
            sources.append(('Fonts:' + name, entry[2]))
    found = {}
    for label, record in sources:
        got = {key: value for key, value in resources(volume.fork(record, True)).items() if key[0] in FONT_TYPES}
        # Later files win: the Font Manager takes a family from the Fonts
        # folder's suitcase over the System file's copy with the same ID.
        found.update(got)
        if got:
            families = sorted({(v[0] or b'').decode('mac_roman') for k, v in got.items() if k[0] == b'FOND'})
            print('%-28s %3d resources  %s' % (label, len(got), ', '.join(families)))
    # The ROM's own fonts (Chicago 12 among them), where the disk has none.
    rom = environment_rom()
    if rom:
        got = {key: value for key, value in rom_fonts(rom).items() if key not in found}
        found.update(got)
        print('%-28s %3d resources  %s' % ('ROM', len(got), ', '.join('%s %d' % (k[0].decode(), k[1]) for k in sorted(got))))
    if not found:
        raise SystemExit('No fonts found in that System Folder.')
    # The system font: Charcoal where the Appearance extension puts it in
    # Chicago's place, else Chicago (or what --system-font says).
    families = {(v[0] or b'').decode('mac_roman') for k, v in found.items() if k[0] == b'FOND'}
    extensions = volume.children.get(volume.folder(system_folder, 'Extensions'), {})
    system_font = args.system_font or (
        'Charcoal' if 'Appearance Extension' in extensions and 'Charcoal' in families else 'Chicago')
    print('system font: ' + system_font)
    name = system_font.encode('mac_roman')
    found[(b'sysf', 0)] = (None, bytes([len(name)]) + name)
    # A resource file holds 16 MB of data. Every bitmap font goes in; then the
    # TrueType fonts, smallest first, while they fit (big CJK fonts may not).
    budget = 15 * 1024 * 1024 - sum(len(v[1]) + 4 for k, v in found.items() if k[0] != b'sfnt')
    for key in sorted((k for k in found if k[0] == b'sfnt'), key=lambda k: len(found[k][1])):
        size = len(found[key][1]) + 4
        if size <= budget:
            budget -= size
        else:
            print('left out sfnt %d (%s, %d KB): no room' % (key[1], (found[key][0] or b'').decode('mac_roman'), size // 1024))
            del found[key]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    write_resource_file(args.output, found)
    print('wrote %d font resources to %s' % (len(found), args.output))


if __name__ == '__main__':
    main()
