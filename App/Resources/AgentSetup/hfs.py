"""Classic Mac HFS disks: find the volume in a disk image, read its header, make a blank one.

Layouts follow Inside Macintosh: Files (HFS). Finding the volume mirrors the pinned BasiliskII,
so setup sees a disk the way the emulator will: a DiskCopy or other short header is skipped
(macos_util.cpp FileDiskLayout), then an Apple_HFS partition is looked for in the first 64
blocks (disk.cpp find_hfs_partition).
"""
import pathlib
import struct
import time

SECTOR = 512
NODE = 512
MDB_SIZE = 162
MIN_SIZE = 800 * 1024
MAX_SIZE = 2 * 1024 ** 3  # HFS in System 7.5 and later goes to 4 GB; 2 GB keeps to 7.0's limit
MAX_NODES = 2048  # what one header-node map record covers


def volume_offset(stream, size):
    start = 84 if size in (419284, 838484) else size & 0x1FF
    for index in range(64):
        stream.seek(start + index * SECTOR)
        block = stream.read(SECTOR)
        if len(block) < SECTOR:
            break
        if block[:2] == b'PM' and block[48:58] == b'Apple_HFS\0':
            return start + struct.unpack_from('>I', block, 8)[0] * SECTOR
    return start


def inspect(path):
    """The volume in a disk image: format ('hfs', 'hfs+' or 'unknown'), name, size, and
    whether it has a blessed System Folder (which is what makes a disk start up)."""
    path = pathlib.Path(path)
    size = path.stat().st_size
    with path.open('rb') as stream:
        offset = volume_offset(stream, size)
        stream.seek(offset + 1024)
        mdb = stream.read(MDB_SIZE)
    info = {'format': 'unknown', 'offset': offset, 'name': '', 'blessed': False, 'size': 0}
    if len(mdb) < MDB_SIZE:
        return info
    if mdb[:2] in (b'H+', b'HX') or (mdb[:2] == b'BD' and mdb[0x7C:0x7E] == b'H+'):
        info['format'] = 'hfs+'
        return info
    if mdb[:2] != b'BD':
        return info
    length = min(mdb[0x24], 27)
    blocks, = struct.unpack_from('>H', mdb, 0x12)
    block_size, = struct.unpack_from('>I', mdb, 0x14)
    info.update(format='hfs', name=mdb[0x25:0x25 + length].decode('mac_roman'),
                blessed=struct.unpack_from('>I', mdb, 0x5C)[0] != 0, size=blocks * block_size)
    return info


def is_startup_disk(path):
    info = inspect(path)
    return info['format'] == 'hfs' and info['blessed']


def catalog_records(path):
    """The catalog's leaf records, in order: parent ID, name and record type (1 folder,
    2 file, 3 folder thread, 4 file thread), with each kind's main fields."""
    path = pathlib.Path(path)
    with path.open('rb') as stream:
        offset = volume_offset(stream, path.stat().st_size)
        stream.seek(offset + 1024)
        mdb = stream.read(MDB_SIZE)
        block_size, = struct.unpack_from('>I', mdb, 0x14)
        first_block, = struct.unpack_from('>H', mdb, 0x1C)
        catalog = b''
        for index in range(3):
            start, count = struct.unpack_from('>HH', mdb, 0x96 + index * 4)
            stream.seek(offset + first_block * SECTOR + start * block_size)
            catalog += stream.read(count * block_size)
    node_size, = struct.unpack_from('>H', catalog, 14 + 18)
    node, = struct.unpack_from('>I', catalog, 14 + 10)
    records = []
    while node:
        data = catalog[node * node_size:(node + 1) * node_size]
        count, = struct.unpack_from('>H', data, 10)
        for index in range(count):
            at, = struct.unpack_from('>H', data, node_size - 2 * (index + 1))
            key_length = data[at]
            parent, = struct.unpack_from('>I', data, at + 2)
            name = data[at + 7:at + 7 + data[at + 6]].decode('mac_roman')
            body = at + ((key_length + 2) & ~1)
            record = {'parent': parent, 'name': name, 'type': data[body]}
            if record['type'] == 1:
                record['id'], = struct.unpack_from('>I', data, body + 6)
            elif record['type'] == 2:
                record['file_type'], record['creator'] = data[body + 4:body + 8], data[body + 8:body + 12]
            elif record['type'] in (3, 4):
                record['thread_parent'], = struct.unpack_from('>I', data, body + 10)
                record['thread_name'] = data[body + 15:body + 15 + data[body + 14]].decode('mac_roman')
            records.append(record)
        node, = struct.unpack_from('>I', data, 0)
    return records


def _key(parent, name):
    key = struct.pack('>BBIB', 6 + len(name), 0, parent, len(name)) + name
    return key + b'\0' * (len(key) % 2)


def _header_node(nodes, used, depth, root, records, leaf, key_length):
    node = bytearray(NODE)
    struct.pack_into('>IIbBHH', node, 0, 0, 0, 1, 0, 3, 0)
    struct.pack_into('>HIIIIHHII', node, 14, depth, root, records, leaf, leaf, NODE, key_length, nodes, nodes - used)
    for index in range(used):
        node[248 + index // 8] |= 0x80 >> (index % 8)
    struct.pack_into('>HHHH', node, 504, 504, 248, 120, 14)
    return node


def make_blank(path, size, name, now=None):
    """Writes an empty HFS volume of `size` bytes: what a Mac's Erase Disk makes, so the
    emulated Mac shows it straight away with nothing on it. The file is sparse."""
    encoded = name.encode('mac_roman')
    if not MIN_SIZE <= size <= MAX_SIZE or size % SECTOR:
        raise ValueError('An HFS disk here is 800 KB to 2 GB, in whole 512-byte sectors')
    if not 1 <= len(encoded) <= 27 or b':' in encoded:
        raise ValueError('A volume name is 1 to 27 characters, without a colon')
    if now is None:
        now = int(time.time()) + 2082844800 + time.localtime().tm_gmtoff
    sectors = size // SECTOR
    block_size = SECTOR
    while sectors * SECTOR // block_size > 65535:
        block_size += SECTOR
    bitmap_sectors = -(-((sectors - 5) * SECTOR // block_size) // (SECTOR * 8))
    first_block = 3 + bitmap_sectors
    blocks = min(65535, (sectors - first_block - 2) * SECTOR // block_size)

    def file_blocks(target):
        count = max(1, -(-target // block_size))
        while count > 1 and count * block_size // NODE > MAX_NODES:
            count -= 1
        return count

    extents = file_blocks(max(4 * NODE, size // 2048))
    catalog = file_blocks(max(8 * NODE, size // 512))

    mdb = bytearray(SECTOR)
    struct.pack_into('>2sIIHHHHHIIHIH', mdb, 0, b'BD', now, now, 0x0100, 0, 3, extents + catalog, blocks,
                     block_size, 4 * block_size, first_block, 16, blocks - extents - catalog)
    mdb[0x24] = len(encoded)
    mdb[0x25:0x25 + len(encoded)] = encoded
    struct.pack_into('>II', mdb, 0x4A, extents * block_size, catalog * block_size)
    struct.pack_into('>IHHHHHH', mdb, 0x82, extents * block_size, 0, extents, 0, 0, 0, 0)
    struct.pack_into('>IHHHHHH', mdb, 0x92, catalog * block_size, extents, catalog, 0, 0, 0, 0)

    bitmap = bytearray(bitmap_sectors * SECTOR)
    for index in range(extents + catalog):
        bitmap[index // 8] |= 0x80 >> (index % 8)

    leaf = bytearray(NODE)
    struct.pack_into('>IIbBHH', leaf, 0, 0, 0, -1, 1, 2, 0)
    folder = _key(1, encoded) + struct.pack('>BBHHIIII', 1, 0, 0, 0, 2, now, now, 0) + bytes(48)
    thread = _key(2, b'') + struct.pack('>BB8xIB', 3, 0, 1, len(encoded)) + encoded.ljust(31, b'\0')
    leaf[14:14 + len(folder)] = folder
    leaf[14 + len(folder):14 + len(folder) + len(thread)] = thread
    struct.pack_into('>HHH', leaf, 506, 14 + len(folder) + len(thread), 14 + len(folder), 14)

    base = first_block * SECTOR
    with pathlib.Path(path).open('wb') as stream:
        stream.truncate(size)
        for at, data in [(1024, mdb), (3 * SECTOR, bitmap),
                         (base, _header_node(extents * block_size // NODE, 1, 0, 0, 0, 0, 7)),
                         (base + extents * block_size, _header_node(catalog * block_size // NODE, 2, 1, 1, 2, 1, 37)),
                         (base + extents * block_size + NODE, leaf), (size - 1024, mdb)]:
            stream.seek(at)
            stream.write(data)
