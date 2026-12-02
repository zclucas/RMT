"""Append GitHub mentions to release notes without replacing the changelog."""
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
                                   'User-Agent': 'RMT-release-contributors',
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


def contributors(client, tag):
    current = version(tag)
    if current is None:
        raise ValueError('Unsupported version tag: ' + tag)
    earlier = [r for r in client.releases() if not r['draft']
               and version(r['tag_name']) is not None and version(r['tag_name']) < current
               and (current[-1] != float('inf') or not r['prerelease'])]
    previous = max(earlier, key=lambda r: version(r['tag_name']))['tag_name'] if earlier else None
    payload = {'tag_name': tag}
    if previous:
        payload['previous_tag_name'] = previous
    generated = client.api('/releases/generate-notes', payload)['body']
    users = set(re.findall(r'(?<![\w/])@([\w-]+(?:\[bot\])?)', generated))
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
            break
    else:
        raise ValueError('Commit pagination exceeded its bound')
    users = sorted((u for u in users if not u.endswith('[bot]')), key=str.casefold)
    print(json.dumps(dict(tag=tag, previous=previous, contributors=users), ensure_ascii=True))
    return users


def append_contributors(body, users):
    # Replace only our section; preserve other release sections and their bytes.
    body = re.sub(r'(?m)^### Contributors[ \t]*\r?$[\s\S]*?(?=^#{1,3} |\Z)', '', body)
    if not users:
        return body.rstrip() + '\n'
    return body.rstrip() + '\n\n### Contributors\n\n' + ' '.join('@' + u for u in users) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', action='append', required=True)
    parser.add_argument('--notes-file', type=Path)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    if args.notes_file and (len(args.tag) != 1 or args.apply):
        parser.error('--notes-file requires one tag and cannot be combined with --apply')
    client = GitHub()
    for tag in args.tag:
        users = contributors(client, tag)
        if args.notes_file:
            body = args.notes_file.read_text(encoding='utf-8-sig')
            args.notes_file.write_text(append_contributors(body, users), encoding='utf-8')
        else:
            release = client.api('/releases/tags/' + quote(tag, safe=''))
            body = append_contributors(release.get('body') or '', users)
            if args.apply and body != release.get('body'):
                latest = client.api('/releases/' + str(release['id']))
                if latest['updated_at'] != release['updated_at'] or latest.get('body') != release.get('body'):
                    raise ValueError('Release changed while collecting contributors: ' + tag)
                client.api('/releases/' + str(release['id']), {'body': body}, method='PATCH')


if __name__ == '__main__':
    main()
