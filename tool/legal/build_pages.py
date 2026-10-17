#!/usr/bin/env python3
"""Builds docs/site/{index,privacy,delete-account,support,terms}.html from docs/legal/*.md (P9, p9d).

The Markdown is the source; run this after editing it:
    python3 tool/legal/build_pages.py
Handles only what those two files use: #/## headings, paragraphs, - and 1.
lists (with indented continuation lines), **bold**, `code`, _italics_ and
links to the other page ([text](delete-account.md) -> /delete-account), and https links.
"""
import html
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
PAGES = [
    # The site's home page: without it https://againgym.web.app/ was "Page not found".
    ('index.md', 'index.html', 'aGAIN'),
    ('privacy.md', 'privacy.html', 'Privacy policy · aGAIN'),
    ('delete-account.md', 'delete-account.html', 'Delete your account · aGAIN'),
    ('support.md', 'support.html', 'Support · aGAIN'),
    ('terms.md', 'terms.html', 'Terms of use · aGAIN'),
]

TEMPLATE = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<!-- Generated from docs/legal/{src} (P9, p9d). Edit the Markdown, then run tool/legal/build_pages.py. -->
<style>
  :root {{ --bg: #f6f5f1; --text: #1d1d1b; --muted: #5c5b57; --accent: #8a6a00; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --bg: #17181a; --text: #f1f0ec; --muted: #a9a8a3; --accent: #f2c230; }} }}
  body {{ margin: 0; background: var(--bg); color: var(--text); font: 17px/1.6 -apple-system, system-ui, "Segoe UI", Roboto, sans-serif; }}
  main {{ max-width: 680px; margin: 0 auto; padding: 32px 16px 64px; }}
  h1 {{ font-size: 30px; line-height: 1.2; }}
  h2 {{ font-size: 21px; margin-top: 32px; }}
  em {{ color: var(--muted); }}
  a {{ color: var(--accent); }}
  code {{ font-size: 15px; }}
</style>
</head>
<body>
<main>
{body}
</main>
</body>
</html>
'''


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', text)
    text = re.sub(r'`(.+?)`', r'<code>\1</code>', text)
    text = re.sub(r'_(.+?)_', r'<em>\1</em>', text)
    # Outside links first, so a page link later in the line can't swallow one.
    text = re.sub(r'\[([^\]]+?)\]\((https://[^)\s]+)\)', r'<a href="\2">\1</a>', text)
    return re.sub(r'\[(.+?)\]\((.+?)\.md\)', r'<a href="/\2">\1</a>', text)


def to_html(md):
    out, para, list_tag = [], [], None

    def flush():
        if para:
            out.append('<p>' + inline(' '.join(para)) + '</p>')
            para.clear()

    def close_list():
        nonlocal list_tag
        if list_tag:
            out.append(f'</{list_tag}>')
            list_tag = None

    for line in md.split('\n'):
        if line.startswith('# ') or line.startswith('## '):
            flush()
            close_list()
            level = 1 if line.startswith('# ') else 2
            out.append(f'<h{level}>' + inline(line[level + 1:]) + f'</h{level}>')
        elif re.match(r'^(- |\d+\. )', line):
            flush()
            tag = 'ol' if line[0].isdigit() else 'ul'
            if list_tag != tag:
                close_list()
                out.append(f'<{tag}>')
                list_tag = tag
            out.append('<li>' + inline(re.sub(r'^(- |\d+\. )', '', line)) + '</li>')
        elif line.startswith('  ') and list_tag:
            out[-1] = out[-1][:-len('</li>')] + ' ' + inline(line.strip()) + '</li>'
        elif not line.strip():
            flush()
            close_list()
        else:
            para.append(line.strip())
    flush()
    close_list()
    return '\n'.join(out)


def main():
    for src, dst, title in PAGES:
        md = (ROOT / 'docs/legal' / src).read_text()
        (ROOT / 'docs/site' / dst).write_text(TEMPLATE.format(title=title, src=src, body=to_html(md)))
        print(f'docs/site/{dst}')


if __name__ == '__main__':
    main()
