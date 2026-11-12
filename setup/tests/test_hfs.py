import pathlib
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import hfs

MB = 1024 * 1024


class BlankVolumeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = pathlib.Path(self.temp.name) / 'Macintosh HD.dsk'

    def mdb(self, offset=1024):
        with self.path.open('rb') as stream:
            stream.seek(offset)
            return stream.read(162)

    def test_blank_volume_is_an_empty_hfs_disk_with_its_name(self):
        hfs.make_blank(self.path, 500 * MB, 'Macintosh HD')
        self.assertEqual(self.path.stat().st_size, 500 * MB)
        info = hfs.inspect(self.path)
        self.assertEqual(info['format'], 'hfs')
        self.assertEqual(info['name'], 'Macintosh HD')
        self.assertFalse(info['blessed'])
        self.assertEqual(info['offset'], 0)
        mdb = self.mdb()
        self.assertEqual(struct.unpack_from('>I', mdb, 0x14)[0], 8192)  # the smallest block size that fits 65,535 blocks
        blocks, = struct.unpack_from('>H', mdb, 0x12)
        free, = struct.unpack_from('>H', mdb, 0x22)
        self.assertGreater(free, blocks * 0.99)
        self.assertEqual(struct.unpack_from('>I', mdb, 0x1E)[0], 16)  # next catalog ID
        self.assertEqual(struct.unpack_from('>H', mdb, 0x0A)[0] & 0x0100, 0x0100)  # cleanly unmounted

    def test_alternate_master_directory_block_matches(self):
        hfs.make_blank(self.path, 250 * MB, 'Macintosh HD')
        self.assertEqual(self.mdb(), self.mdb(250 * MB - 1024))

    def test_catalog_holds_the_root_folder_and_its_thread(self):
        hfs.make_blank(self.path, 250 * MB, 'Macintosh HD')
        records = hfs.catalog_records(self.path)
        self.assertEqual([(r['parent'], r['name'], r['type']) for r in records],
                         [(1, 'Macintosh HD', 1), (2, '', 3)])
        self.assertEqual(records[0]['id'], 2)
        self.assertEqual(records[1]['thread_parent'], 1)
        self.assertEqual(records[1]['thread_name'], 'Macintosh HD')

    def test_volume_bitmap_marks_exactly_the_b_tree_files(self):
        hfs.make_blank(self.path, 250 * MB, 'Macintosh HD')
        mdb = self.mdb()
        blocks, free = struct.unpack_from('>H', mdb, 0x12)[0], struct.unpack_from('>H', mdb, 0x22)[0]
        start, = struct.unpack_from('>H', mdb, 0x0E)
        with self.path.open('rb') as stream:
            stream.seek(start * 512)
            bitmap = stream.read((blocks + 7) // 8)
        used = sum(bin(byte).count('1') for byte in bitmap)
        self.assertEqual(used, blocks - free)
        extents = struct.unpack_from('>HHHHHH', mdb, 0x86)
        catalog = struct.unpack_from('>HHHHHH', mdb, 0x96)
        self.assertEqual(used, extents[1] + catalog[1])
        self.assertEqual(catalog[0], extents[0] + extents[1])

    def test_sizes_outside_what_system_7_handles_are_refused(self):
        with self.assertRaises(ValueError):
            hfs.make_blank(self.path, 3000 * MB, 'Macintosh HD')
        with self.assertRaises(ValueError):
            hfs.make_blank(self.path, 100 * 1024, 'Macintosh HD')
        with self.assertRaises(ValueError):
            hfs.make_blank(self.path, 250 * MB, 'A name much too long for an HFS volume')


class InspectTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.dir = pathlib.Path(self.temp.name)

    def volume(self, size=800 * 1024, name='Install 1'):
        path = self.dir / 'volume'
        hfs.make_blank(path, size, name)
        return path.read_bytes()

    def test_finds_the_volume_inside_an_apple_partition_map(self):
        volume = self.volume()
        disk = bytearray(64 * 512)
        disk[0:2] = b'ER'
        for index, (kind, start, count) in enumerate([('Apple_partition_map', 1, 63), ('Apple_HFS', 64, len(volume) // 512)]):
            entry = bytearray(512)
            struct.pack_into('>2sHIII', entry, 0, b'PM', 0, 2, start, count)
            entry[48:48 + len(kind)] = kind.encode()
            disk[(index + 1) * 512:(index + 2) * 512] = entry
        path = self.dir / 'cd.iso'
        path.write_bytes(bytes(disk) + volume)
        info = hfs.inspect(path)
        self.assertEqual((info['format'], info['name'], info['offset']), ('hfs', 'Install 1', 64 * 512))

    def test_skips_a_disk_copy_header_as_the_emulator_does(self):
        path = self.dir / 'Install 1.image'
        path.write_bytes(bytes(84) + self.volume())
        info = hfs.inspect(path)
        self.assertEqual((info['format'], info['offset']), ('hfs', 84))

    def test_reports_mac_os_extended(self):
        path = self.dir / 'plus.dsk'
        data = bytearray(4096)
        data[1024:1026] = b'H+'
        path.write_bytes(bytes(data))
        self.assertEqual(hfs.inspect(path)['format'], 'hfs+')
        wrapped = bytearray(self.volume())
        wrapped[1024 + 0x7C:1024 + 0x7E] = b'H+'
        path.write_bytes(bytes(wrapped))
        self.assertEqual(hfs.inspect(path)['format'], 'hfs+')

    def test_a_blessed_system_folder_makes_it_a_startup_disk(self):
        volume = bytearray(self.volume())
        struct.pack_into('>I', volume, 1024 + 0x5C, 20)
        path = self.dir / 'System.dsk'
        path.write_bytes(bytes(volume))
        self.assertTrue(hfs.inspect(path)['blessed'])
        self.assertTrue(hfs.is_startup_disk(path))

    def test_anything_else_is_unknown(self):
        path = self.dir / 'notes.txt'
        path.write_bytes(b'not a disk' * 300)
        self.assertEqual(hfs.inspect(path)['format'], 'unknown')
        self.assertFalse(hfs.is_startup_disk(path))


if __name__ == '__main__':
    unittest.main()
