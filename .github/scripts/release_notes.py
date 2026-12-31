"""Prepare concise release descriptions and Full Changelog links with GitHub contributor mentions."""
import argparse
import json
import os
from pathlib import Path
import re
from urllib.parse import quote
from urllib.request import Request, urlopen


def version(tag):
    match = re.fullmatch(r'(?:RMT)?v(\d+(?:\.\d+)+)(?:F(\d+))?', tag)
    if not match:
        return None
    numbers = tuple(map(int, match[1].split('.')))
    return numbers + (0,) * (4 - len(numbers)) + (int(match[2]) if match[2] else float('inf'),)


class GitHub:
    def __init__(self):
        self.repo = os.environ.get('GITHUB_REPOSITORY', 'zclucas/RMT')
        self.token = os.environ['GH_TOKEN']

    def api(self, path, data=None, method=None):
        request = Request('https://api.github.com/repos/' + self.repo + path,
                          data=json.dumps(data).encode() if data is not None else None,
                          headers={'Authorization': 'Bearer ' + self.token,
                                   'User-Agent': 'RMT-release-notes',
                                   'Content-Type': 'application/json',
                                   'X-GitHub-Api-Version': '2022-11-28'}, method=method)
        with urlopen(request, timeout=60) as response:
            return json.load(response)

    def releases(self):
        for page in range(1, 101):
            batch = self.api('/releases?per_page=100&page=' + str(page))
            yield from batch
            if len(batch) < 100:
                return
        raise ValueError('Release pagination exceeded its bound')


def previous_tag(client, tag):
    releases = [r for r in client.releases() if not r['draft']]
    published = next((r for r in releases if r['tag_name'] == tag), None)
    current = version(tag)
    if published:
        earlier = [r for r in releases if (r['published_at'], r['id']) <
                   (published['published_at'], published['id'])
                   and (published['prerelease'] or not r['prerelease'])]
        return max(earlier, key=lambda r: (r['published_at'], r['id']))['tag_name'] if earlier else None
    if current is None:
        raise ValueError('Unsupported unpublished version tag: ' + tag)
    earlier = [r for r in releases if version(r['tag_name']) is not None
               and version(r['tag_name']) < current
               and (current[-1] != float('inf') or not r['prerelease'])]
    if earlier:
        return max(earlier, key=lambda r: version(r['tag_name']))['tag_name']
    legacy = [r for r in releases if not r['prerelease']]
    return max(legacy, key=lambda r: (r['published_at'], r['id']))['tag_name'] if legacy else None


def release_authors(client, tag, previous):
    # The packaging job has read-only access to repository contents.
    users = set()
    for page in range(1, 1001):
        if previous:
            result = client.api('/compare/' + quote(previous, safe='') + '...' + quote(tag, safe='')
                                + '?per_page=100&page=' + str(page))
            if result['status'] not in ('ahead', 'identical'):
                raise ValueError('Previous release is not an ancestor: ' + previous)
            commits = result['commits']
        else:
            commits = client.api('/commits?sha=' + quote(tag, safe='')
                                 + '&per_page=100&page=' + str(page))
        for commit in commits:
            author = commit.get('author')
            if author and author.get('type') != 'Bot':
                users.add(author['login'])
        if len(commits) < 100:
            return sorted(users, key=str.casefold)
    raise ValueError('Commit pagination exceeded its bound')


def format_notes(body, repo, tag, previous, authors=()):
    # Keep descriptions concise by removing legacy author annotations and footers.
    body = re.sub(r'(?m)^### Contributors[ \t]*\r?$[\s\S]*?(?=^#{1,3} |\Z)', '', body)
    body = re.sub(r'(?m)^感谢 @[^\r\n]*\r?\n?', '', body)
    body = re.sub(r' by @[A-Za-z0-9-]+(?:、@[A-Za-z0-9-]+)*', '', body)
    base = 'https://github.com/' + repo
    path = ('/compare/' + quote(previous, safe='') + '...' + quote(tag, safe='')
            if previous else '/commits/' + quote(tag, safe=''))
    # GitHub builds the native Contributors row from mentions. GitCode strips this line.
    newline = '\r\n' if '\r\n' in body else '\n'
    credits = '感谢 ' + '、'.join('@' + user for user in authors) + newline if authors else ''
    footer = credits + '**Full Changelog**: ' + base + path
    # Keep the signed-file list below the changelog when refreshing a published release.
    link = re.compile(r'(?m)^\*\*Full Changelog\*\*: [^\r\n]*')
    if link.search(body):
        return link.sub(lambda _: footer, body, count=1)
    return body.rstrip() + newline * 2 + footer + newline


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    selection = parser.add_mutually_exclusive_group(required=True)
    selection.add_argument('--tag', action='append')
    selection.add_argument('--all', action='store_true', help='Update every published release')
    parser.add_argument('--notes-file', type=Path)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    if args.notes_file and (args.all or len(args.tag) != 1 or args.apply):
        parser.error('--notes-file requires one tag and cannot be combined with --apply')
    client = GitHub()
    tags = [r['tag_name'] for r in client.releases() if not r['draft']] if args.all else args.tag
    for tag in tags:
        previous = previous_tag(client, tag)
        authors = release_authors(client, tag, previous)
        print(json.dumps(dict(tag=tag, previous=previous, authors=authors)), flush=True)
        if args.notes_file:
            body = args.notes_file.read_text(encoding='utf-8-sig')
            args.notes_file.write_text(format_notes(body, client.repo, tag, previous, authors), encoding='utf-8')
        else:
            release = client.api('/releases/tags/' + quote(tag, safe=''))
            body = format_notes(release.get('body') or '', client.repo, tag, previous, authors)
            if args.apply and body != release.get('body'):
                latest = client.api('/releases/' + str(release['id']))
                if latest['updated_at'] != release['updated_at'] or latest.get('body') != release.get('body'):
                    raise ValueError('Release changed while preparing notes: ' + tag)
                client.api('/releases/' + str(release['id']), {'body': body}, method='PATCH')


if __name__ == '__main__':
    main()
