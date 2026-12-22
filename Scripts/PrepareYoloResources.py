"""Build one YOLO ZIP containing the default model and architecture-specific DLLs."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import zipfile

ROOT = Path(__file__).resolve().parents[1]

MODEL_PACKAGE = 'YoloModel_yolo26n_ultralytics.zip'
KERNEL_FILES = ('RMT_YOLO.dll', 'DirectML.dll', 'onnxruntime.dll', 'onnxruntime_providers_shared.dll')


def build(arch, components, output):
    manifest = json.loads((ROOT / 'Scripts/OptionalModelResources.json').read_text(encoding='utf-8'))
    package = next(item for item in manifest['packages'] if item['name'] == MODEL_PACKAGE)
    files = {}
    for name in KERNEL_FILES:
        data = (components / name).read_bytes()
        pe = struct.unpack_from('<I', data, 0x3c)[0]
        machine = struct.unpack_from('<H', data, pe + 4)[0]
        if data[:2] != b'MZ' or data[pe:pe + 4] != b'PE\0\0' or machine != {'x64': 0x8664, 'x86': 0x14c}[arch]:
            raise ValueError('YOLO component architecture mismatch: ' + name)
        files[name] = data
    for item in package['files']:
        data = (ROOT / 'Plugins/YOLO/models' / item['entry']).read_bytes()
        if len(data) != item['bytes'] or hashlib.sha256(data).hexdigest() != item['sha256']:
            raise ValueError('YOLO model file differs from pinned manifest: ' + item['entry'])
        files[item['entry']] = data

    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for name, data in files.items():
            info = zipfile.ZipInfo(name, (2026, 12, 11, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, data)
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() is not None or set(archive.namelist()) != set(files):
            raise ValueError('YOLO bundle verification failed')
    print(json.dumps({'name': output.name, 'arch': arch, 'bytes': output.stat().st_size,
                      'sha256': hashlib.sha256(output.read_bytes()).hexdigest()}, ensure_ascii=False))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--arch', choices=('x64', 'x86'), required=True)
    parser.add_argument('--components', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    build(args.arch, args.components.resolve(), args.output.resolve())
