"""Keep one complete preview family after publication, preserving stable releases."""
import argparse
import json
from http.client import RemoteDisconnected
import os
from pathlib import Path
import re
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4


PREVIEW = re.compile(r'^(?:RMT)?v(\d+(?:\.\d+)+)F(\d+)(?:_(x64|x86))?$')


def version(tag):
    match = PREVIEW.fullmatch(tag)
    if not match:
        return None
    numbers = tuple(map(int, match[1].split('.')))
    return numbers + (0,) * max(0, 4 - len(numbers)) + (int(match[2]),)


def read_with_retry(request, limit=None):
    # GET and release-ID DELETE are idempotent. A lost DELETE response can mean
    # the deletion completed; only a retry's 404 is accepted as that outcome.
    for attempt in range(5):
        try:
            with urlopen(request, timeout=60) as response:
                return response.read() if limit is None else response.read(limit)
        except HTTPError as exc:
            if request.get_method() == 'DELETE' and attempt > 0 and exc.code == 404:
                exc.close()
                return b''
            if exc.code not in (429, 500, 502, 503, 504) or attempt == 4:
                raise
            exc.close()
        except (URLError, RemoteDisconnected, TimeoutError, ConnectionError):
            if attempt == 4:
                raise
        print('Retrying GitHub cleanup request after transient failure '
              + str(attempt + 1) + '/4', flush=True)
        time.sleep(2 ** (attempt + 1))


class GitHub:
    def __init__(self, repo, token):
        self.base = 'https://api.github.com/repos/zclucas/' + repo
        self.token = token

    def request(self, path, method='GET'):
        headers = {'Authorization': 'Bearer ' + self.token,
                   'User-Agent': 'RMT-prerelease-cleanup',
                   'X-GitHub-Api-Version': '2022-11-28'}
        raw = read_with_retry(Request(self.base + path, headers=headers, method=method))
        return json.loads(raw) if raw else None

    def releases(self):
        result = []
        for page in range(1, 101):
            batch = self.request('/releases?per_page=100&page=' + str(page))
            result.extend(batch)
            if len(batch) < 100:
                return result
        raise ValueError('Release pagination exceeded its bound')

    def catalog(self, release):
        assets = [a for a in release['assets'] if a['name'] == 'A-Assets.json']
        if len(assets) != 1:
            raise ValueError('Expected one catalog: ' + release['tag_name'])
        # Catalogs are public, small metadata files; never send a token to redirects.
        url = assets[0]['browser_download_url'] + '?cleanup=' + uuid4().hex
        raw = read_with_retry(Request(url, headers={'User-Agent': 'RMT-prerelease-cleanup'}),
                              8 * 1024 * 1024 + 1)
        if len(raw) > 8 * 1024 * 1024:
            raise ValueError('Resource catalog is too large')
        catalog = json.loads(raw)
        if (catalog.get('schema') != 1 or catalog.get('tag') != release['tag_name']
                or not isinstance(catalog.get('assets'), dict)):
            raise ValueError('Invalid resource catalog: ' + release['tag_name'])
        return catalog


def signature(release):
    return (release['id'], release['tag_name'], release.get('prerelease'),
            release.get('draft'), release.get('updated_at'),
            sorted((a['id'], a['name'], a['size'], a.get('digest')) for a in release['assets']))


def plan_cleanup(main, resources, keep_tag=None):
    main_releases = main.releases()
    resource_releases = resources.releases()
    previews = [r for r in main_releases if r.get('prerelease') and not r.get('draft')
                and PREVIEW.fullmatch(r['tag_name']) and not PREVIEW.fullmatch(r['tag_name'])[3]]
    if not previews:
        raise ValueError('No published preview to retain')
    latest = max(previews, key=lambda r: version(r['tag_name']))
    keep_tag = keep_tag or latest['tag_name']
    if keep_tag != latest['tag_name']:
        if keep_tag not in {r['tag_name'] for r in previews}:
            raise ValueError('Requested preview is not published: ' + keep_tag)
        # A newer pack can create its Release before its resources are ready.
        # Let that publication perform cleanup after completing its own family.
        return dict(keep=keep_tag, main=[], resources=[],
                    skipped='Superseded by ' + latest['tag_name'])
    keep_version = version(keep_tag)
    keep_assets = {a['name']: a for a in latest['assets']}
    for arch in ('x64', 'x86'):
        name = 'RMT' + keep_tag + '_' + arch + '.zip'
        asset = keep_assets.get(name)
        if not asset or asset['size'] <= 0 or asset.get('state') != 'uploaded':
            raise ValueError('Preview package is incomplete: ' + name)

    stale_main = [r for r in main_releases if r.get('prerelease') and not r.get('draft')
                  and (r['tag_name'] == 'RMT-Pre'
                       or (version(r['tag_name']) is not None and version(r['tag_name']) < keep_version))]
    stale_resources = [r for r in resource_releases if r.get('prerelease') and not r.get('draft')
                       and version(r['tag_name']) is not None and version(r['tag_name']) < keep_version]
    stale_tags = {r['tag_name'] for r in stale_resources}
    by_tag = {r['tag_name']: r for r in resource_releases if not r.get('draft')}
    for arch in ('x64', 'x86'):
        tag = keep_tag + '_' + arch
        if tag not in by_tag or not by_tag[tag].get('prerelease'):
            raise ValueError('Preview resource family is incomplete: ' + tag)

    # Validate every retained catalog before deleting anything. In particular,
    # an old preview must not still be the pinned scope of a retained release.
    for release in by_tag.values():
        if release['tag_name'] in stale_tags:
            continue
        has_catalog = any(a['name'] == 'A-Assets.json' for a in release['assets'])
        if not has_catalog:
            if release['tag_name'] in (keep_tag + '_x64', keep_tag + '_x86'):
                raise ValueError('Preview resource catalog is not published yet')
            continue  # Unmanaged historical releases are protected, not modified.
        catalog = resources.catalog(release)
        for logical, entry in catalog['assets'].items():
            # Shared-generation replacements are archived under the logical name
            # in old releases; the local archive overrides the catalog's scope.
            archived = [a for a in release['assets'] if a['name'] == logical
                        and a['size'] == entry['size']
                        and a.get('digest') == 'sha256:' + entry['sha256']]
            if len(archived) == 1:
                continue
            if entry['scope'] in stale_tags:
                raise ValueError('Retained catalog still depends on ' + entry['scope'])
            source = by_tag.get(entry['scope'])
            matches = [a for a in (source or {}).get('assets', []) if a['name'] == entry['name']]
            if (len(matches) != 1 or matches[0]['size'] != entry['size']
                    or matches[0].get('digest') != 'sha256:' + entry['sha256']):
                raise ValueError('Pinned resource is unavailable: ' + entry['scope'] + '/' + entry['name'])
    return dict(keep=keep_tag, main=stale_main, resources=stale_resources)


def apply_cleanup(main, resources, plan):
    # Recheck all candidates before the first mutation so manual uploads made
    # after planning cannot be silently removed.
    for client, releases in ((main, plan['main']), (resources, plan['resources'])):
        for release in releases:
            current = client.request('/releases/' + str(release['id']))
            if signature(current) != signature(release):
                raise ValueError('Release changed during cleanup: ' + release['tag_name'])
    deleted = []
    for repo, client, releases in (('RMT', main, plan['main']), ('RMTAssets', resources, plan['resources'])):
        for release in releases:
            client.request('/releases/' + str(release['id']), method='DELETE')
            print('Deleted ' + repo + '/' + release['tag_name'], flush=True)
            deleted.append(repo + '/' + release['tag_name'])
    for client, releases in ((main, plan['main']), (resources, plan['resources'])):
        for release in releases:
            try:
                client.request('/releases/' + str(release['id']))
            except HTTPError as exc:
                if exc.code == 404:
                    continue
                raise
            raise ValueError('Old preview remains: ' + release['tag_name'])
    return deleted


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--keep-tag')
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    report = Path(os.environ.get('RUNNER_TEMP', 'Test/output')) / 'prerelease-cleanup-result.json'
    clients = (GitHub('RMT', os.environ.get('RMT_MAIN_TOKEN') or os.environ['GH_TOKEN']),
               GitHub('RMTAssets', os.environ['RMT_ASSETS_TOKEN']))
    plan = plan_cleanup(*clients, args.keep_tag)
    result = dict(keep=plan['keep'],
                  planned={key: [r['tag_name'] for r in plan[key]] for key in ('main', 'resources')})
    if plan.get('skipped'):
        result['skipped'] = plan['skipped']
    # Persist the exact release metadata before deletion for audit/recovery.
    report.with_name('prerelease-cleanup-backup.json').write_text(json.dumps(plan, ensure_ascii=False, indent=2), encoding='utf-8')
    report.write_text(json.dumps(result, indent=2), encoding='utf-8')
    if args.apply:
        result['deleted'] = apply_cleanup(*clients, plan)
        report.write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps(result, ensure_ascii=False), flush=True)


if __name__ == '__main__':
    main()
