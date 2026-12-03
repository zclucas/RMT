"""Retire loose model copies only after verifying both architecture bundles."""
import hashlib
import json
import zipfile

BUNDLED_FILES = {
    'TesseractOcr.zip': ('chi_sim.traineddata', 'eng.traineddata'),
    'RapidOcr.zip': ('ch_PP-OCRv6_det.onnx', 'ch_PP-OCRv6_rec.onnx', 'ppocrv6_tiny_dict.txt'),
    'Voice.zip': ('decoder-epoch-13-avg-2-chunk-16-left-64.onnx',
                  'encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx',
                  'joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx', 'tokens.txt'),
}


def retire_bundled_files(store):
    from resource_layout import CATALOG, record, shared_name

    common = store.catalog('Common')
    if not common:
        raise ValueError('Common catalog is required')
    # Include stable and legacy releases; a historical direct URL pin keeps its copy.
    catalogs = [store.catalog(r['tag_name']) for r in store.releases()
                if r['tag_name'] != 'Common']
    if any(c is None for c in catalogs):
        raise ValueError('Every release needs a catalog before deduplication')
    planned, retained = [], []
    for logical, names in BUNDLED_FILES.items():
        candidates = [(name, store.asset('Common', name)) for name in names]
        candidates = [(name, a) for name, a in candidates if a]
        if not candidates:
            continue
        for name, loose in candidates:
            if any(e['scope'] == 'Common' and e['name'] == name
                   for c in catalogs for e in c['assets'].values()):
                retained.append(name)
                continue
            expected = record(loose, 'Common')
            for arch in ('x64', 'x86'):
                bundle_name = shared_name(logical, arch)
                bundle = store.asset('Common', bundle_name)
                if not bundle:
                    raise ValueError('Replacement bundle is absent: ' + bundle_name)
                with zipfile.ZipFile(store.download('Common', bundle)) as archive:
                    matches = [e for e in archive.infolist() if e.filename == name]
                    if len(matches) != 1:
                        raise ValueError('Missing or duplicate bundle member: ' + name)
                    with archive.open(matches[0]) as source:
                        digest = hashlib.file_digest(source, 'sha256').hexdigest()
                    if matches[0].file_size != expected['size'] or digest != expected['sha256']:
                        raise ValueError('Bundled copy differs: ' + bundle_name + '/' + name)
                store.verify('Common', bundle_name, record(bundle, 'Common'))
            planned.append((name, expected))
    # Verify every replacement before publishing the reduced inventory or deleting.
    for name, _ in planned:
        common['assets'].pop(name, None)
    if planned:
        path = store.directory / 'deduplicated-common.json'
        path.write_text(json.dumps(common, ensure_ascii=True, indent=2) + '\n', encoding='utf-8')
        store.put('Common', CATALOG, path, replace=True)
    for name, expected in planned:
        current = store.asset('Common', name)
        if current and record(current, 'Common') != expected:
            raise ValueError('Loose resource changed during deduplication: ' + name)
        store.delete('Common', name)
    return dict(removed=[name for name, _ in planned], retained=retained)
