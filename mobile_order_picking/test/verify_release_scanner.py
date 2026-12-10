"""Check actual APK DEX, not just source rules, for reflective ML Kit registrars.

R8 can retain a class name while deleting its no-arg constructor; a successful
APK build or a name found in mapping.txt does not prove ML Kit can initialize.
This dependency-free check examines the encoded direct methods in every DEX.
"""
import struct
import sys
import zipfile
from pathlib import Path

REGISTRARS = (
    'com.google.mlkit.vision.barcode.internal.BarcodeRegistrar',
    'com.google.mlkit.vision.common.internal.VisionCommonRegistrar',
    'com.google.mlkit.common.internal.CommonComponentRegistrar',
)


def registrars_in_dex(data):
    assert data.startswith(b'dex\n'), 'Expected standard DEX'

    def u32(offset):
        return struct.unpack_from('<I', data, offset)[0]

    def leb(offset):
        value = shift = 0
        while True:
            byte = data[offset]
            offset += 1
            value |= (byte & 127) << shift
            if byte < 128:
                return value, offset
            shift += 7

    string_count, string_offset = u32(56), u32(60)
    strings = []
    for i in range(string_count):
        _, offset = leb(u32(string_offset + 4*i))
        strings.append(data[offset:data.index(b'\0', offset)].decode('utf-8', errors='replace'))
    types = [strings[u32(u32(68) + 4*i)] for i in range(u32(64))]
    method_offset, proto_offset = u32(92), u32(76)
    targets = {'L'+name.replace('.', '/')+';': name for name in REGISTRARS}
    found = {}
    for i in range(u32(96)):
        offset = u32(100) + 32*i
        descriptor = types[u32(offset)]
        if descriptor not in targets:
            continue
        found[targets[descriptor]] = False
        class_data = u32(offset+24)
        if not class_data:
            continue
        counts = []
        for _ in range(4):
            count, class_data = leb(class_data)
            counts.append(count)
        for _ in range(counts[0] + counts[1]):
            _, class_data = leb(class_data)  # field index delta
            _, class_data = leb(class_data)  # access flags
        method_index = 0
        for _ in range(counts[2]):
            delta, class_data = leb(class_data)
            method_index += delta
            flags, class_data = leb(class_data)
            _, class_data = leb(class_data)  # bytecode offset
            _, proto, name = struct.unpack_from('<HHI', data, method_offset + 8*method_index)
            params = u32(proto_offset + 12*proto + 8)
            if strings[name] == '<init>' and flags & 1 and (not params or u32(params) == 0):
                found[targets[descriptor]] = True
    return found


def verify(apk):
    found = {}
    with zipfile.ZipFile(apk) as package:
        for entry in package.namelist():
            if entry.startswith('classes') and entry.endswith('.dex'):
                found.update(registrars_in_dex(package.read(entry)))
    failed = [name for name in REGISTRARS if not found.get(name)]
    for name in REGISTRARS:
        print(('PASS ' if found.get(name) else 'FAIL ') + name + ': public no-arg constructor in APK')
    return not failed


if __name__ == '__main__':
    apk = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / 'build/app/outputs/flutter-apk/app-release.apk'
    sys.exit(0 if verify(apk) else 1)
