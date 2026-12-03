"""Consolidate the two standalone dependency releases into Common."""
import json
from urllib.error import HTTPError

import sync_gitcode_assets as mirror

SOURCES = {
    'VIIPER-v0.9.0': ('viiper-windows-amd64.exe', 'viiper-windows-arm64.exe'),
    'TesseractOCR-20261203': ('TesseractOcr_x64.zip', 'TesseractOcr_x86.zip'),
}


def identity(assets):
    return sorted((a['name'], a['size'], a.get('digest')) for a in assets)


def consolidate(store):
    from resource_layout import CATALOG, METADATA_FILES, catalogs, publish_shared, record

    known = catalogs(store)
    common = store.catalog('Common')
    if not common:
        raise ValueError('Common catalog is required')
    plans = []
    # Validate all sources and catalog references before the first mutation.
    for tag, names in SOURCES.items():
        try:
            source = store.source(tag)
        except HTTPError as exc:
            if exc.code == 404:
                continue
            raise
        if source['draft']:
            raise ValueError('Cannot consolidate a draft: ' + tag)
        assets = store.assets(tag)
        if {a['name'] for a in assets} - set(METADATA_FILES) != set(names):
            raise ValueError('Unexpected standalone attachments: ' + tag)
        for release in store.releases():
            if release['tag_name'] in SOURCES:
                continue
            catalog = store.catalog(release['tag_name'])
            if catalog and any(e['scope'] == tag for e in catalog['assets'].values()):
                raise ValueError('Catalog still references standalone release: ' + tag)
        ref = mirror.gh('/git/ref/tags/' + tag)['object']['sha']
        files = []
        for asset in assets:
            if asset['name'] in names:
                entry = record(asset, tag)
                path = store.download(tag, asset)
                if mirror.sha(path) != 'sha256:' + entry['sha256'] or path.stat().st_size != entry['size']:
                    raise ValueError('Standalone download checksum mismatch')
                files.append((asset, path))
        plans.append((tag, source['id'], ref, assets, files))
    for tag, _, _, _, files in plans:
        for asset, path in files:
            common['assets'][asset['name']] = publish_shared(store, known, 'Common', asset['name'], path)
    # Preserve unrelated entries without downloading the large shared models.
    path = store.directory / 'consolidated-common.json'
    path.write_text(json.dumps(common, ensure_ascii=True, indent=2) + '\n', encoding='utf-8')
    store.put('Common', CATALOG, path, replace=True)
    for tag, _, _, _, files in plans:
        for asset, _ in files:
            store.verify('Common', asset['name'], record(asset, 'Common'))
    removed = []
    for tag, release_id, ref, assets, _ in plans:
        if identity(store.assets(tag)) != identity(assets):
            raise ValueError('Standalone release changed during consolidation: ' + tag)
        if mirror.gh('/git/ref/tags/' + tag)['object']['sha'] != ref:
            raise ValueError('Standalone tag changed during consolidation: ' + tag)
        mirror.gh('/releases/' + str(release_id), method='DELETE')
        # Keep inert historical tags; only the redundant Releases are retired.
        removed.append(tag)
    from deduplicate_resources import retire_bundled_files
    duplicates = retire_bundled_files(store)
    return dict(status='passed', consolidated=removed, destination='Common', duplicates=duplicates)


def retire_mirrors():
    """Retire exact standalone mirrors after Common passes public readback."""
    if mirror.REPO != 'RMTAssets':
        return []
    source_tags = {r['tag_name'] for r in mirror.pages(mirror.gh, '/releases')}
    common = {a['name']: a for a in mirror.pages(
        mirror.gh, '/releases/' + str(mirror.gh('/releases/tags/Common')['id']) + '/assets')}
    removed = []
    for tag, names in SOURCES.items():
        target = mirror.release(tag)
        if tag in source_tags or target is None:
            continue
        assets = mirror.attachments(target)
        if {a['name'] for a in assets} - {'A-Assets.json', 'resources.json', 'resources.md'} != set(names):
            raise ValueError('Unexpected standalone mirror attachments: ' + tag)
        for asset in assets:
            if asset['name'] not in names:
                continue
            origin = common.get(asset['name'])
            if not origin or identity([origin]) != identity([asset]):
                raise ValueError('Standalone mirror differs from Common: ' + tag)
            mirror.readback('Common', origin)
        if identity(mirror.attachments(mirror.release(tag))) != identity(assets):
            raise ValueError('Standalone mirror changed during consolidation: ' + tag)
        try:
            mirror.gh('/releases/tags/' + tag)
        except HTTPError as exc:
            if exc.code != 404:
                raise
        else:
            raise ValueError('Standalone GitHub release reappeared: ' + tag)
        mirror.retire_preview(tag)
        if mirror.release(tag) is not None:
            raise ValueError('Standalone mirror remains: ' + tag)
        removed.append(tag)
    return removed


def sync_consolidated():
    """Sync archived dependencies, then Common and its retired loose copies."""
    from resource_layout import managed_tag

    assets = []
    # A Common replacement may have archived an older package in any version.
    for source in mirror.pages(mirror.gh, '/releases'):
        if source['draft'] or not managed_tag(source['tag_name']):
            continue
        if any(a['name'] == 'TesseractOcr.zip' for a in mirror.pages(
                mirror.gh, '/releases/' + str(source['id']) + '/assets')):
            assets.extend(mirror.sync([source['tag_name']], 'TesseractOcr.zip', workers=2))
    # An unfiltered tag sync also prunes loose files retired on GitHub, after
    # every remaining Common attachment has passed public readback.
    assets.extend(mirror.sync(['Common'], workers=2))
    removed = retire_mirrors()
    return dict(status='passed', assets=assets, retired=removed)
