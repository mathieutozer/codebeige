"""Bounded client for the automation protocol in the pinned macemu fork."""
import socket
import struct
import time
import zlib

START, END, ACK, REPLY = -3000, -3001, -3002, -3003
INT, UINT, STRING, ARRAY, CHAR = -2002, -2003, -2005, -2006, -2001


class Client:
    def __init__(self, name, timeout=5):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.settimeout(timeout)
        try:
            self.socket.connect('/tmp/' + name)
        except BaseException:
            self.socket.close()
            raise

    def close(self):
        self.socket.close()

    def read(self, count):
        chunks = bytearray()
        while len(chunks) < count:
            part = self.socket.recv(count - len(chunks))
            if not part:
                raise ConnectionError('Emulator disconnected')
            chunks.extend(part)
        return bytes(chunks)

    def integer(self, unsigned=False):
        return struct.unpack('>I' if unsigned else '>i', self.read(4))[0]

    def call(self, method, *arguments):
        message = struct.pack('>ii', START, method)
        for value in arguments:
            if isinstance(value, str):
                data = value.encode('ascii')
                message += struct.pack('>ii', STRING, len(data)) + data
            else:
                message += struct.pack('>ii', INT, value)
        self.socket.sendall(message + struct.pack('>i', END))
        if self.integer() != REPLY:
            raise ValueError('Unexpected automation reply')
        result = []
        while True:
            tag = self.integer()
            if tag == END:
                break
            if tag in (INT, UINT):
                result.append(self.integer(tag == UINT))
            elif tag == ARRAY:
                if self.integer() != CHAR:
                    raise ValueError('Unsupported automation array')
                size = self.integer(True)
                if size > 32 * 1024 * 1024:
                    raise ValueError('Framebuffer exceeds limit')
                result.append(self.read(size))
            else:
                raise ValueError('Unsupported automation field')
            if len(result) > 16:
                raise ValueError('Unexpected reply size')
        if self.integer() != ACK:
            raise ValueError('Missing automation acknowledgement')
        return result

    def key(self, code, command=False):
        if command:
            self.call(101, 0x37)
        try:
            self.call(101, code)
            time.sleep(0.05)  # Let the 60 Hz guest interrupt observe the pressed key.
            self.call(102, code)
        finally:
            if command:
                self.call(102, 0x37)
        time.sleep(0.1)

    def screenshot(self, path):
        width, height, depth, stride, data, pixel_format = self.call(107)
        if pixel_format not in (0, 1):
            raise ValueError('Unsupported framebuffer byte order')
        if depth != 32 or width <= 0 or height <= 0 or stride < width * 4 or len(data) < stride * height:
            raise ValueError('Expected a complete 32-bit framebuffer')
        rows = bytearray()
        for y in range(height):
            rows.append(0)
            row = data[y * stride:y * stride + width * 4]
            for x in range(width):
                pixel = row[x * 4:x * 4 + 4]
                rows.extend((pixel[2], pixel[1], pixel[0]) if pixel_format == 1 else pixel[1:4])
        def chunk(kind, payload):
            return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload))
        path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
                         + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def read_heartbeat(path, nonce):
    """Only a fresh nonce and an advancing counter establish a live sample."""
    try:
        token, counter = path.read_text().strip().split()
        value = int(counter)
        return value if token == nonce and value > 0 else None
    except (OSError, ValueError, UnicodeError):
        return None


def main(argv=None):
    """`python3 automation.py screenshot ROOT OUT.png`: the screen of the emulator setup has
    open (the installer, or the sample), so an agent can see what the person sees."""
    import json
    import pathlib
    import sys
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 3 or argv[0] != 'screenshot':
        print('Usage: python3 automation.py screenshot INSTALLATION_ROOT OUT.png', file=sys.stderr)
        return 2
    receipt = pathlib.Path(argv[1]).expanduser() / 'machine/process.json'
    try:
        name = json.loads(receipt.read_text())['socket']
    except (OSError, ValueError, KeyError):
        print('No emulator from setup is open (no ' + str(receipt) + ')', file=sys.stderr)
        return 1
    client = Client(name)
    try:
        client.screenshot(pathlib.Path(argv[2]).expanduser())
    finally:
        client.close()
    print(argv[2])
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
