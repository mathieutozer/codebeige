#!/usr/bin/env python3
"""Regression check for the sample's native rendering and film selection.

The preview runs the app's own main.cpp, which fetches the films live through
Code Beige's proxy (127.0.0.1:7341), so keep Code Beige open while it runs."""
import argparse
import ctypes as c
import json
import pathlib
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--manifest', type=pathlib.Path, default=pathlib.Path.home()/'.codebeige/environment.json')
args = parser.parse_args()
project = pathlib.Path(__file__).resolve().parent
manifest = json.loads(args.manifest.read_text())
lib = c.CDLL(str(project/'build-beige-preview/libclassicpreview.dylib'))
for name, arguments, result in [
    ('cp_create', [c.c_int, c.c_int, c.c_char_p], c.c_void_p),
    ('cp_render', [c.c_void_p], c.c_void_p),
    ('cp_destroy', [c.c_void_p], None),
    ('cp_mouse_down', [c.c_void_p, c.c_int, c.c_int], None),
    ('cp_mouse_up', [c.c_void_p, c.c_int, c.c_int], None),
    ('cp_needs_display', [c.c_void_p], c.c_int),
]:
    fn = getattr(lib, name)
    fn.argtypes, fn.restype = arguments, result
width, height = 600, 400
session = lib.cp_create(width, height, manifest['fontFile'].encode())
assert session, 'Preview failed to load'
def region(pixels, left, top, right, bottom):
    return b''.join(pixels[(y*width+left)*4:(y*width+right)*4] for y in range(top,bottom))
def settle(seconds):
    """The app's own loop runs between frames: give it time, as Code Beige does."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        lib.cp_needs_display(session)
        time.sleep(0.03)
    return c.string_at(lib.cp_render(session), width*height*4)
try:
    before = settle(8)
    facts = region(before, 254, 70, 590, 140)
    assert any(channel < 128 for channel in facts), 'The film facts rendered blank (is Code Beige open?)'
    lib.cp_mouse_down(session, 60, 150)
    lib.cp_mouse_up(session, 60, 150)
    after = settle(1)
    assert region(before, 254, 30, 590, 140) != region(after, 254, 30, 590, 140), 'Film selection did not update the detail pane'
finally:
    lib.cp_destroy(session)
print('PASS: live films render, film selection updates details, preview tears down cleanly')
