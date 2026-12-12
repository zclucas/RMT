"""Rebuild pinned OCR/YOLO model ZIPs without modifying installed resources."""
import argparse
import hashlib
import io
import json
from pathlib import Path
from urllib.request import Request, urlopen
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def onnx_characters(data):
    def fields(payload):
        def varint(offset):
            value = shift = 0
            while True:
                byte = payload[offset]
                offset += 1
                value |= (byte & 127) << shift
                if byte < 128:
                    return value, offset
                shift += 7
        offset = 0
        while offset < len(payload):
            tag, offset = varint(offset)
            wire = tag & 7
            if wire == 0:
                value, offset = varint(offset)
            elif wire in (1, 5):
                size = 8 if wire == 1 else 4
                value = payload[offset:offset + size]
                offset += size
            elif wire == 2:
                size, offset = varint(offset)
                value = payload[offset:offset + size]
                offset += size
            else:
                raise ValueError('Unsupported ONNX protobuf wire type')
            yield tag >> 3, value
    for field, value in fields(data):
        if field == 14:
            entry = dict(fields(value))
            if entry.get(1) == b'character':
                return entry[2] + b'\n'
    raise ValueError('Recognition model has no character dictionary')


def prepare(directory, package_names=None):
    manifest = json.loads((ROOT / 'Scripts/OptionalModelResources.json').read_text(encoding='utf-8'))
    directory.mkdir(parents=True, exist_ok=True)
    downloads = {}
    if package_names:
        unknown = set(package_names) - {p['name'] for p in manifest['packages']}
        if unknown:
            raise ValueError('Unknown model packages: ' + ', '.join(sorted(unknown)))
    for package in manifest['packages']:
        if package_names and package['name'] not in package_names:
            continue
        output = directory / package['name']
        # Reuse an already pinned source archive verbatim. Recompressing identical
        # files can change ZIP bytes across Python/zlib versions on build runners.
        canonical = next((item for item in package['files']
                          if item.get('archiveSha256') == package['sha256']), None)
        if canonical:
            with urlopen(Request(canonical['url'], headers={'User-Agent': 'RMT-model-packager'}), timeout=120) as response:
                data = response.read()
            if len(data) != package['bytes'] or hashlib.sha256(data).hexdigest() != package['sha256']:
                raise ValueError('Model source archive differs from manifest: ' + package['name'])
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                expected = [item['entry'] for item in package['files']]
                if sorted(archive.namelist()) != sorted(expected) or archive.testzip() is not None:
                    raise ValueError('Model source archive entries differ from manifest: ' + package['name'])
                for item in package['files']:
                    content = archive.read(item['entry'])
                    if len(content) != item['bytes'] or hashlib.sha256(content).hexdigest() != item['sha256']:
                        raise ValueError('Model source differs from manifest: ' + item['entry'])
            if len(data) > 200_000_000:
                raise ValueError('Files above 200 MB must use upstream download URLs: ' + output.name)
            output.write_bytes(data)
            print(output.name, package['bytes'], package['sha256'])
            continue
        with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for item in package['files']:
                if 'source' in item:
                    data = (ROOT / item['source']).read_bytes()
                else:
                    if item['url'] not in downloads:
                        with urlopen(Request(item['url'], headers={'User-Agent': 'RMT-model-packager'}), timeout=120) as response:
                            downloads[item['url']] = response.read()
                    data = downloads[item['url']]
                if item.get('onnxCharacter'):
                    if hashlib.sha256(data).hexdigest() != item['inputSha256']:
                        raise ValueError('Recognition model differs from manifest')
                    data = onnx_characters(data)
                if item.get('onnxIrVersion'):
                    # The upstream opset-11 graph is also representable in IR 9,
                    # which is accepted by the x86 ORT 1.15 host.
                    if hashlib.sha256(data).hexdigest() != item['inputSha256'] or data[:2] != bytes([8, 10]) or item['onnxIrVersion'] != 9:
                        raise ValueError('Unexpected ONNX model for IR compatibility conversion')
                    data = bytes([8, 9]) + data[2:]
                if 'archiveEntry' in item:
                    if hashlib.sha256(data).hexdigest() != item['archiveSha256']:
                        raise ValueError('Model source archive differs from manifest')
                    with zipfile.ZipFile(io.BytesIO(data)) as source_archive:
                        data = source_archive.read(item['archiveEntry'])
                if len(data) != item['bytes'] or hashlib.sha256(data).hexdigest() != item['sha256']:
                    raise ValueError('Model source differs from manifest: ' + item['entry'])
                info = zipfile.ZipInfo(item['entry'], (2026, 12, 9, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                archive.writestr(info, data)
        if output.stat().st_size > 200_000_000:
            raise ValueError('Files above 200 MB must use upstream download URLs: ' + output.name)
        if output.stat().st_size != package['bytes'] or hashlib.sha256(output.read_bytes()).hexdigest() != package['sha256']:
            raise ValueError('Rebuilt archive differs from manifest: ' + output.name)
        print(output.name, package['bytes'], package['sha256'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'Test/output/optional-models')
    parser.add_argument('--package', action='append', help='Build only the named package; repeatable')
    args = parser.parse_args()
    prepare(args.output.resolve(), args.package)
