#!/usr/bin/env python3
"""把一次正式版发布插进 appcast.xml 的标记行之后（release.sh 调用；标记串由它传进来，两边只写一处）。

用法: appcast-insert.py <appcast> <标记行> <tag> <版本号> <构建号> <edSignature> <length> <下载地址> <发布页地址> <发布日志.md>
"""
import sys, html, re
from datetime import datetime, timezone

appcast, marker, tag, short_ver, build, ed_sig, length, dl_url, notes_link, notes_md_file = sys.argv[1:]
marker += "\n"

pub_date = datetime.now(timezone.utc).strftime('%a, %d %b %Y %H:%M:%S +0000')

# ── 极简 Markdown → HTML（够用：标题/列表/**粗体**/`code`/裸链接），先转义再替换，
# 免得发布日志里出现 "fix: handle <empty>" 这种文本被当成标签吞掉。
def md_to_html(md):
    def inline(s):
        s = html.escape(s, quote=False)
        s = re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', s)
        s = re.sub(r'\*([^*\n]+?)\*', r'<em>\1</em>', s)
        s = re.sub(r'`(.+?)`', r'<code>\1</code>', s)
        s = re.sub(r'(https?://[^\s<]+)', r'<a href="\1">\1</a>', s)
        return s
    out, in_list = [], False
    def close_list():
        nonlocal in_list
        if in_list:
            out.append('</ul>'); in_list = False
    for raw in md.splitlines():
        line = raw.rstrip()
        heading = re.match(r'^(#{1,6})\s+(.*)$', line)
        bullet = re.match(r'^[-*]\s+(.*)$', line)
        if bullet:
            if not in_list:
                out.append('<ul>'); in_list = True
            out.append(f'<li>{inline(bullet.group(1))}</li>')
        elif re.match(r'^([-*_])\1{2,}\s*$', line):
            close_list(); out.append('<hr>')
        elif heading:
            close_list()
            lvl = min(len(heading.group(1)) + 1, 6)
            out.append(f'<h{lvl}>{inline(heading.group(2))}</h{lvl}>')
        elif line:
            close_list(); out.append(f'<p>{inline(line)}</p>')
        else:
            close_list()
    close_list()
    return '\n'.join(out)

# ── 按 "<!-- lang:xx -->" marker 拆多语言段落——发布日志目前是 "## 中文" / "## English"
# 两段，往后写新日志时在每段标题前加一行 <!-- lang:zh --> / <!-- lang:en -->（不可见 HTML 注释，
# gh release 那份 GitHub 正文不受影响），appcast 就能按用户系统语言各自显示对应段落。没打 marker
# 的旧文件走 fallback：整份塞进一个不带 xml:lang 的 description（两种语言堆在一起，能用但不智能）。
def split_langs(md):
    parts = re.split(r'(?im)^[ \t]*<!--[ \t]*lang:([a-z]{2})[ \t]*-->[ \t]*$', md)
    if len(parts) == 1:
        return [(None, md)]
    it = iter(parts[1:])
    return [(lang.lower(), chunk) for lang, chunk in zip(it, it) if chunk.strip()]

FOOTER = {'en': 'View full release on GitHub →', 'zh': '在 GitHub 查看完整更新 →'}

def build_description(lang, chunk):
    notes_html = md_to_html(chunk)
    foot = FOOTER.get(lang or 'en', FOOTER['en'])
    notes_html += f'\n<p><a href="{html.escape(notes_link)}">{foot}</a></p>'
    notes_html = notes_html.replace(']]>', ']]&gt;')
    lang_attr = f' xml:lang="{lang}"' if lang else ''
    return (f"      <description{lang_attr}><![CDATA[\n"
            f"{notes_html}\n"
            "      ]]></description>\n")

with open(notes_md_file, 'r', encoding='utf-8') as f:
    description = "".join(build_description(l, c) for l, c in split_langs(f.read()))

item = (
    "    <item>\n"
    f"      <title>{tag}</title>\n"
    f"      <pubDate>{pub_date}</pubDate>\n"
    f"      <sparkle:version>{build}</sparkle:version>\n"
    f"      <sparkle:shortVersionString>{short_ver}</sparkle:shortVersionString>\n"
    "      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>\n"
    f"{description}"
    f"      <enclosure url=\"{dl_url}\" length=\"{length}\" "
    f"type=\"application/octet-stream\" sparkle:edSignature=\"{ed_sig}\" />\n"
    "    </item>\n"
)

with open(appcast, 'r', encoding='utf-8') as f:
    src = f.read()

if marker not in src:
    sys.exit(f"ERROR: marker line not found in {appcast}; refuse to mangle it.")

with open(appcast, 'w', encoding='utf-8') as f:
    f.write(src.replace(marker, marker + item, 1))
