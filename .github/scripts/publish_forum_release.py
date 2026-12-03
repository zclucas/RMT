"""Publish, format, pin and retire preview topics through one version-independent entry point."""
import argparse
import html
import json
import os
from pathlib import Path
import re
from urllib.parse import quote
from urllib.request import Request, urlopen


FORUM = 'https://forum.ruomengtu.com'
GITHUB = 'https://api.github.com/repos/zclucas/RMT'
TAG = re.compile(r'^(?:RMT)?v(?P<core>\d+(?:\.\d+)+)(?:F(?P<preview>\d+))?$')
TITLE = re.compile(r'^RMTv(?P<version>\d+(?:\.\d+)+(?:F\d+)?) '
                   r'(?P<channel>测试版|正式版)发布（(?:x64(?: / x86)?|x86)）$')
OFFICIAL_AUTHORS = {-2, 2}  # Bot and ruomengtu; never retire community reports.
CATEGORIES = {'test': 97, 'stable': 47}
DOWNLOAD_CATEGORY = 99
DOWNLOAD_PLACEHOLDER = '/login?redirect=%2Fc%2F99'
DOWNLOAD_TITLE = re.compile(r'^RMTv(?P<version>\d+(?:\.\d+)+F\d+) 测试版下载（x64 / x86）$')


def version_key(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError('Unsupported release tag: ' + tag)
    core = tuple(map(int, match['core'].split('.')))
    return core + (0,) * max(0, 4 - len(core)), int(match['preview'] or 10**9)


class Client:
    def __init__(self, base, key=None, username='Bot'):
        self.base, self.key, self.username = base, key, username

    def request(self, path, method='GET', data=None):
        headers = {'User-Agent': 'RMT-forum-release', 'Accept': 'application/json'}
        if self.key:
            headers.update({'Api-Key': self.key, 'Api-Username': self.username})
        if method != 'GET' and not self.key:
            raise ValueError('FORUM_API_KEY is required to publish')
        payload = None
        if data is not None:
            payload = json.dumps(data, ensure_ascii=False).encode('utf-8')
            headers['Content-Type'] = 'application/json'
        with urlopen(Request(self.base + path, data=payload, headers=headers,
                             method=method), timeout=60) as response:
            raw = response.read()
        return json.loads(raw) if raw else None

    def topics(self, category):
        result, seen = [], set()
        for page in range(100):
            listing = self.request(f'/c/{category}/l/latest.json?order=created&page={page}')
            batch = listing['topic_list']['topics']
            fresh = [t for t in batch if t['id'] not in seen]
            result.extend(fresh)
            seen.update(t['id'] for t in fresh)
            if not listing['topic_list'].get('more_topics_url'):
                return result
            if not fresh:
                raise ValueError('Forum pagination made no progress')
        raise ValueError('Forum pagination exceeded its bound')


def release_metadata(client, tag):
    release = client.request('/releases/tags/' + quote(tag, safe=''))
    match = TAG.fullmatch(release['tag_name'])
    if (not match or release.get('draft') or
            bool(release.get('prerelease')) != bool(match['preview'])):
        raise ValueError('Expected a published version release')
    channel = 'test' if match['preview'] else 'stable'
    if bool(release['prerelease']) != (channel == 'test'):
        raise ValueError('Release channel and tag disagree')
    version = match['core'] + ('F' + match['preview'] if match['preview'] else '')
    packages = {}
    for arch in ('x64', 'x86'):
        assets = [a for a in release['assets'] if a['name'] == f'RMTv{version}_{arch}.zip']
        if len(assets) != 1 or assets[0]['size'] <= 0 or assets[0]['state'] != 'uploaded':
            raise ValueError('Release package is incomplete: ' + arch)
        asset = assets[0]
        expected = f'https://github.com/zclucas/RMT/releases/download/{tag}/{asset["name"]}'
        if asset['browser_download_url'] != expected:
            raise ValueError('Unexpected package download origin')
        packages[arch] = asset
    # A delayed job may not republish an older version or remove a newer preview.
    target = version_key(tag)
    for page in range(1, 101):
        batch = client.request(f'/releases?per_page=100&page={page}')
        if any(not r.get('draft') and TAG.fullmatch(r['tag_name']) and
               version_key(r['tag_name']) > target for r in batch):
            raise ValueError('Refusing publication of a superseded release')
        if len(batch) < 100:
            break
    else:
        raise ValueError('Release pagination exceeded its bound')
    return dict(release=release, version=version, channel=channel, packages=packages)


def inline(text):
    text = html.escape(text)
    text = re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', text)
    return re.sub(r'`([^`]+)`', r'<code>\1</code>', text)


def validate_mirror_packages(meta):
    for asset in meta['packages'].values():
        url = asset['browser_download_url'].replace('https://github.com/zclucas/RMT/',
                                                  'https://gitcode.com/ruomengtu/RMT/')
        request = Request(url, headers={'User-Agent': 'Mozilla/5.0 RMT-forum-release',
                                        'Range': 'bytes=0-3'})
        with urlopen(request, timeout=60) as response:
            if response.read(4) != b'PK\x03\x04':
                raise ValueError('Mirror package is not available: ' + asset['name'])


def changelog(body):
    sections, current = [], None
    for line in body.splitlines():
        if line.startswith('### '):
            current = [line[4:].strip(), []]
            sections.append(current)
        elif current is not None and line.startswith('- '):
            current[1].append(line[2:])
        elif current is not None and line.strip() and current[1]:
            current[1][-1] += ' ' + line.strip()
    if not sections or not any(items for _, items in sections):
        raise ValueError('Release notes need non-empty changelog sections')
    return '\n'.join('<details><summary>' + html.escape(name) + ' · ' + str(len(items)) +
                     '</summary><ul>' + ''.join('<li>' + inline(item) + '</li>' for item in items) +
                     '</ul></details>' for name, items in sections if items)


def render(meta, stable_version, download_topic_id=None, private_download=False):
    version, channel = meta['version'], meta['channel']
    preview = channel == 'test'
    label = '测试版' if preview else '正式版'
    title = f'RMTv{version} {label}发布（x64 / x86）'
    intro = (f'{version} {label}现已发布，提供 64 位和 32 位 Windows 压缩包。'
             '本次更新内容见下方日志。请先备份现有配置，再解压到独立目录使用。')
    guide = [('备份现有配置', '导出或复制当前配置，保留升级前的副本。'),
             ('单独解压使用', '按系统位数选择压缩包，完整解压到独立目录。'),
             ('反馈使用情况', '欢迎回帖反馈异常，并附上版本号、复现步骤和日志。')]
    rows = ''.join(f'<li><strong>{name}</strong><p>{text}</p></li>' for name, text in guide)
    links = ''.join(f'<a href="{url}"><span data-wrap="rmt-button-icon">{icon}</span>'
                    f'<span data-wrap="rmt-link-copy"><strong>{name}</strong><small>{text}</small>'
                    '</span><span data-wrap="rmt-link-arrow">↗</span></a>' for url, icon, name, text in
                    [('https://docs.ruomengtu.com/', '▤', '使用手册', '查看配置与使用方法'),
                     ('/t/topic/438', '↓', '正式版下载', '当前正式版 ' + stable_version),
                     ('/t/topic/439', '↶', '过往版本', '浏览历史正式版')])
    cards = []
    for arch, asset in meta['packages'].items():
        mirror = asset['browser_download_url'].replace('https://github.com/zclucas/RMT/',
                                                      'https://gitcode.com/ruomengtu/RMT/')
        cards.append(f'<div data-wrap="rmt-download-card"><div data-wrap="rmt-card-top">'
                     f'<span>WINDOWS · {arch.upper()}</span><span>{label}</span></div>'
                     f'<h3>RMT {version} <small>{arch}</small></h3>'
                     '<p>请先备份配置，完整解压到独立目录后使用。</p>'
                     f'<p data-wrap="rmt-file-meta">▣ ZIP 压缩包 · {asset["size"]/1048576:.1f} MB</p>'
                     '<div data-wrap="rmt-actions"><div data-wrap="rmt-download-choice">'
                     f'<a href="{mirror}" title="GitCode 下载 {arch}">GitCode 下载 {arch}</a>'
                     f'<a href="{asset["browser_download_url"]}" title="GitHub 下载 {arch}">GitHub 下载 {arch}</a>'
                     '</div></div><p data-wrap="rmt-download-note">直接下载使用 GitCode，备用使用 GitHub。</p></div>')
    if private_download:
        if not preview:
            raise ValueError('Stable downloads must remain public')
        return (f'RMTv{version} 测试版下载（x64 / x86）',
                '<div data-wrap="rmt-official"><div data-wrap="rmt-download-page">'
                f'<h2>RMTv{version} 测试版下载</h2><p>请先备份配置，再解压到独立目录试用。</p>'
                '<div data-wrap="rmt-download-grid">' + ''.join(cards) + '</div>'
                '<p><a href="/c/news/test-content/97">返回测试内容与更新说明</a></p></div></div>')
    release_url = meta['release']['html_url']
    if preview:
        target = (f'/login?redirect=%2Ft%2Ftopic%2F{download_topic_id}'
                  if download_topic_id else DOWNLOAD_PLACEHOLDER)
        cards = [re.sub(r'href="https://[^\"]+"',
                        f'href="{target}" data-wrap="rmt-test-download"', card)
                 .replace('直接下载使用 GitCode，备用使用 GitHub。',
                          '测试版需登录后下载；更新说明与反馈可公开查看。') for card in cards]
        release_url = target
    raw = (f'<!-- rmt-forum-release:{meta["release"]["tag_name"]} -->\n'
           '<div data-wrap="rmt-official"><div data-wrap="rmt-download-page">'
           '<div data-wrap="rmt-hero"><div data-wrap="rmt-hero-copy">'
           f'<p data-wrap="rmt-eyebrow">RMT · 若梦兔 / {"TEST BUILD" if preview else "RELEASE"}</p>'
           f'<h2>RMTv{version} {label}</h2><p>{intro}</p><div data-wrap="rmt-hero-badges">'
           f'<span>{label}</span><span>x64 / x86</span><span>请先备份配置</span></div></div>'
           '<div data-wrap="rmt-hero-art"><span data-wrap="rmt-app-icon">⊞</span>'
           f'<span data-wrap="rmt-app-name">RMT</span><small>{label} · X64 / X86</small></div>'
           '<div data-wrap="rmt-hero-guide"><div data-wrap="rmt-start"><h3>开始使用</h3>'
           f'<ol>{rows}</ol></div><div data-wrap="rmt-secondary-links">{links}</div></div></div>'
           '<div data-wrap="rmt-download-grid">' + ''.join(cards) + '</div>'
           f'<div data-wrap="rmt-release"><h3>{version} 更新内容</h3>'
           f'<p><a href="{release_url}">发布说明与下载入口</a></p>' +
           changelog(meta['release']['body']) + '</div></div></div>')
    return title, raw


def official_topic(topic, category, preview_only=False, download_only=False):
    match = (DOWNLOAD_TITLE if download_only else TITLE).fullmatch(topic.get('title', ''))
    if (not match or topic.get('category_id') != category or topic.get('deleted_at') or
            topic.get('archetype', 'regular') != 'regular'):
        return None
    posts = topic.get('post_stream', {}).get('posts', [])
    if not posts or posts[0].get('post_number') != 1 or posts[0]['user_id'] not in OFFICIAL_AUTHORS:
        return None
    is_preview = 'F' in match['version'] and (download_only or match['channel'] == '测试版')
    if preview_only and not is_preview:
        return None
    return match['version']


def publication_signature(meta):
    release = meta['release']
    return (release['id'], release['tag_name'], release.get('body'),
            release.get('draft'), release.get('prerelease'),
            [(arch, a['id'], a['name'], a['size'], a.get('digest'), a['state'],
              a['browser_download_url']) for arch, a in sorted(meta['packages'].items())])


def plan(forum, meta, title):
    category = CATEGORIES[meta['channel']]
    current, downloads, stale = [], [], []
    for category_id in sorted({category, CATEGORIES['test'], DOWNLOAD_CATEGORY}):
        for item in forum.topics(category_id):
            is_download = category_id == DOWNLOAD_CATEGORY
            if not (DOWNLOAD_TITLE if is_download else TITLE).fullmatch(item.get('title', '')):
                continue
            topic = forum.request(f'/t/{item["id"]}.json')
            version = official_topic(topic, category_id, download_only=is_download)
            if not version:
                continue
            if is_download and version == meta['version']:
                downloads.append(topic)
            elif category_id == category and version == meta['version']:
                current.append(topic)
            elif category_id in (CATEGORIES['test'], DOWNLOAD_CATEGORY) and official_topic(
                    topic, category_id, True, download_only=is_download):
                key = version_key('v' + version)
                if key > version_key(meta['release']['tag_name']):
                    raise ValueError('A newer forum preview already exists')
                if key < version_key(meta['release']['tag_name']):
                    stale.append(topic)
    if len(current) > 1 or len(downloads) > 1:
        raise ValueError('Duplicate current release topics; refusing ambiguous publication')
    return dict(category=category, current=current[0] if current else None,
                download=downloads[0] if downloads else None, stale=stale, title=title)


def publish_download_topic(forum, meta, existing):
    category = forum.request(f'/c/{DOWNLOAD_CATEGORY}/show.json')['category']
    if not category.get('read_restricted'):
        raise ValueError('Test download category must require login before publishing direct links')
    title, raw = render(meta, '', private_download=True)
    if existing:
        ident = existing['id']
        post_id = existing['post_stream']['posts'][0]['id']
        forum.request(f'/posts/{post_id}.json', 'PUT', {'post': {'raw': raw}})
    else:
        ident = forum.request('/posts.json', 'POST',
                              {'title': title, 'raw': raw, 'category': DOWNLOAD_CATEGORY})['topic_id']
    saved = forum.request(f'/t/{ident}.json')
    if saved['category_id'] != DOWNLOAD_CATEGORY or saved['title'] != title:
        raise ValueError('Private download topic failed verification')
    post = forum.request(f'/posts/{saved["post_stream"]["posts"][0]["id"]}.json')
    if post.get('raw') != raw:
        raise ValueError('Private download content failed verification')
    return ident


def apply(forum, github, meta, plan_data, raw):
    # Validate again before any writes; callers serialize this entry point in CI.
    fresh_meta = release_metadata(github, meta['release']['tag_name'])
    if publication_signature(fresh_meta) != publication_signature(meta):
        raise ValueError('Release changed during planning; render a fresh publication plan')
    if meta['channel'] == 'test':
        download_id = publish_download_topic(forum, meta, plan_data.get('download'))
        raw = raw.replace(DOWNLOAD_PLACEHOLDER, f'/login?redirect=%2Ft%2Ftopic%2F{download_id}')
    topic = plan_data['current']
    if topic:
        post = topic['post_stream']['posts'][0]
        forum.request(f'/t/{topic["id"]}.json', 'PUT', {'title': plan_data['title']})
        forum.request(f'/posts/{post["id"]}.json', 'PUT',
                      {'post': {'raw': raw, 'edit_reason': '统一版本发布模板'}})
        topic_id = topic['id']
    else:
        post = forum.request('/posts.json', 'POST',
                             {'title': plan_data['title'], 'raw': raw, 'category': plan_data['category']})
        topic_id = post['topic_id']
    forum.request(f'/t/{topic_id}/status', 'PUT',
                  {'status': 'pinned', 'enabled': True, 'until': '3026-01-01T00:00:00Z'})
    verified = forum.request(f'/t/{topic_id}.json')
    if (verified['category_id'] != plan_data['category'] or
            verified['title'] != plan_data['title'] or not verified.get('pinned_at')):
        raise ValueError('New topic was not verified and pinned; old previews were retained')
    first_post = verified['post_stream']['posts'][0]
    saved_post = forum.request(f'/posts/{first_post["id"]}.json')
    if saved_post.get('raw') != raw:
        raise ValueError('Published content was not verified; old previews were retained')
    # Validate the entire removal set before the first recoverable deletion.
    for previous in plan_data['stale']:
        current = forum.request(f'/t/{previous["id"]}.json')
        if (previous['category_id'] not in (CATEGORIES['test'], DOWNLOAD_CATEGORY) or
                not official_topic(current, previous['category_id'], True,
                                   download_only=previous['category_id'] == DOWNLOAD_CATEGORY) or
                current['title'] != previous['title'] or
                current.get('last_posted_at') != previous.get('last_posted_at') or
                current.get('posts_count') != previous.get('posts_count')):
            raise ValueError('Old preview changed during publication; retained for review')
    for previous in plan_data['stale']:
        forum.request(f'/t/{previous["id"]}.json', 'DELETE')
    return topic_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--apply', action='store_true', help='Publish; default only renders and plans')
    args = parser.parse_args()
    github = Client(GITHUB)
    forum = Client(FORUM, os.environ.get('FORUM_API_KEY'), os.environ.get('FORUM_API_USERNAME', 'Bot'))
    meta = release_metadata(github, args.tag)
    validate_mirror_packages(meta)
    stable = github.request('/releases/latest')
    stable_version = TAG.fullmatch(stable['tag_name'])['core']
    title, raw = render(meta, stable_version)
    publication = plan(forum, meta, title)
    output = Path(os.environ.get('RUNNER_TEMP', 'Test/output'))
    output.mkdir(parents=True, exist_ok=True)
    # Backups include public post data only; credentials never enter reports or arguments.
    (output / 'forum-release-backup.json').write_text(
        json.dumps(publication, ensure_ascii=False, indent=2), encoding='utf-8')
    (output / 'forum-release.html').write_text(raw, encoding='utf-8')
    report = dict(tag=args.tag, title=title, category=publication['category'],
                  current_topic_id=(publication['current'] or {}).get('id'),
                  retire_topic_ids=[t['id'] for t in publication['stale']], applied=args.apply)
    if args.apply:
        report['topic_id'] = apply(forum, github, meta, publication, raw)
    (output / 'forum-release-result.json').write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(report, ensure_ascii=False))


if __name__ == '__main__':
    main()
