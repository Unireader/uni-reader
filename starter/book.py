"""使用指南 PDF 的正文与版式：book.html(平台, 语言) → 一份 HTML（每页 640×905 CSS 像素，交给 Chrome 印成 PDF）。

平台只影响「怎么操作」那几句，练习区三端一样。界面上的按钮名照各端实际文字写（Mac / iOS 的 Localizable.strings、
安卓的 strings.xml 与顶栏），改了界面文字要回来对一遍。
"""
import re

W, H = 640, 905

ICONS = {
    "list": "M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01",
    "search": "M11 4a7 7 0 1 0 0 14a7 7 0 0 0 0-14zM20 20l-4-4",
    "pen": "M4 20l1.2-4.6L16.5 4.1l3.4 3.4L8.6 18.8zM14 6.6l3.4 3.4",
    "eraser": "M9 19l-5-5L14 4l6 6-9 9zM9 9l6 6M7 19h13",
    "lasso": "M12 4c5 0 9 2.4 9 5.6S17 15.2 12 15.2S3 12.8 3 9.6S7 4 12 4zM7.4 14.4c-1.6 1.4-1 3.4.8 3.6c1.6.2 2 1.8 1 3",
    "ibeam": "M8 4c2 0 4 .6 4 2.4V17M16 4c-2 0-4 .6-4 2.4M6 21h12",
    "dots": "M5 12h.01M12 12h.01M19 12h.01",
    "back": "M14 5l-7 7l7 7",
    "plus": "M12 5v14M5 12h14",
    "moon": "M19.5 14.5A8 8 0 1 1 9.5 4.5a6.5 6.5 0 0 0 10 10z",
    "tablet": "M6 3h12a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM11 18h2",
    "pointer": "M5 4l7 15l2.2-6.2L20 11zM13.5 13.5l5 5",
}


def icon(name):
    if name == "dots":
        return f'<svg class="i" viewBox="0 0 24 24">{DOTS}</svg>'
    return f'<svg class="i" viewBox="0 0 24 24"><path d="{ICONS[name]}"/></svg>'


DOTS = "".join(f'<circle cx="{x}" cy="12" r="1.7" style="fill:currentColor"/>' for x in (5, 12, 19))


def num(x, y, n):
    return f'<circle class="n" cx="{x}" cy="{y}" r="11"/><text class="nt" x="{x}" y="{y + 4.5}">{n}</text>'


def lines(x, y, w, n, gap=11, last=.6):
    return "".join(f'<path class="tx" d="M{x} {y + i * gap}h{w * (last if i == n - 1 else 1):.0f}"/>' for i in range(n))


def at(name, x, y, s=14):
    if name == "dots":
        return f'<svg x="{x}" y="{y}" width="{s}" height="{s}" viewBox="0 0 24 24" style="color:#1a2233">{DOTS}</svg>'
    return f'<svg x="{x}" y="{y}" width="{s}" height="{s}" viewBox="0 0 24 24"><path class="g" d="{ICONS[name]}"/></svg>'


def figure(platform):
    """界面示意图：只画出各部分在哪，编号对应下面的说明。"""
    page = lambda x, y, w, h: f'<rect class="pg" x="{x}" y="{y}" width="{w}" height="{h}" rx="2"/>'
    if platform == "mac":
        body = ('<rect class="win" x="10" y="8" width="520" height="226" rx="12"/><path class="ln" d="M130 8v226M420 40v194M130 40h400"/>'
                '<circle class="dot" cx="26" cy="24" r="4"/><circle class="dot" cx="40" cy="24" r="4"/><circle class="dot" cx="54" cy="24" r="4"/>'
                + "".join(f'<path class="tx" d="M34 {y}h{w}"/><rect class="bx" x="22" y="{y - 4}" width="7" height="8" rx="1"/>' for y, w in [(66, 70), (84, 54), (118, 62), (136, 76), (170, 58)])
                + at("list", 356, 17) + at("moon", 386, 17) + at("tablet", 416, 17)
                + page(188, 82, 176, 152) + lines(206, 122, 140, 9)
                + '<rect class="bar" x="196" y="50" width="160" height="22" rx="11"/>'
                + '<circle class="p1" cx="212" cy="61" r="6"/><circle class="p2" cx="230" cy="61" r="6"/>' + at("eraser", 246, 54) + at("lasso", 270, 54) + at("pointer", 294, 54)
                + lines(436, 70, 78, 4) + lines(436, 130, 78, 5)
                + num(70, 200, 1) + num(330, 24, 2) + num(276, 160, 3) + num(334, 61, 4) + num(475, 208, 5))
    elif platform == "ios":
        body = ('<rect class="win" x="50" y="8" width="270" height="226" rx="16"/><rect class="win" x="384" y="8" width="112" height="226" rx="18"/>'
                + at("back", 62, 21) + "".join(at(n, x, 21) for n, x in [("list", 212), ("search", 238), ("pen", 264), ("dots", 290)])
                + page(90, 48, 190, 148) + lines(110, 76, 150, 9)
                + '<rect class="bar" x="70" y="204" width="230" height="22" rx="11"/><circle class="p1" cx="90" cy="215" r="6"/><circle class="p2" cx="110" cy="215" r="6"/><circle class="p3" cx="130" cy="215" r="6"/>'
                + at("eraser", 150, 208) + at("lasso", 176, 208)
                + at("back", 392, 27, 11) + "".join(at(n, x, 27, 11) for n, x in [("list", 434), ("search", 449), ("pen", 464), ("dots", 479)])
                + page(394, 50, 92, 146) + lines(403, 66, 74, 11)
                + '<rect class="bar" x="396" y="204" width="88" height="18" rx="9"/><circle class="p1" cx="408" cy="213" r="5"/>' + at("eraser", 420, 207, 12) + at("lasso", 440, 207, 12)
                + num(88, 28, 1) + num(196, 28, 2) + num(185, 150, 3) + num(280, 215, 4))
    else:
        body = ('<rect class="win" x="60" y="8" width="420" height="226" rx="14"/><path class="ln" d="M60 42h420M60 68h420M190 68v166"/>'
                + at("list", 74, 18) + "".join(at(n, x, 18) for n, x in [("pen", 214), ("eraser", 242), ("lasso", 270), ("ibeam", 298)]) + at("dots", 452, 18)
                + '<rect class="tab" x="74" y="48" width="92" height="15" rx="6"/><rect class="tab o" x="172" y="48" width="70" height="15" rx="6"/>'
                + "".join(f'<path class="tx" d="M92 {y}h{w}"/><rect class="bx" x="78" y="{y - 4}" width="7" height="8" rx="1"/>' for y, w in [(112, 72), (130, 56), (148, 66), (166, 80)])
                + page(232, 82, 206, 152) + lines(252, 108, 166, 11)
                + num(106, 25, 1) + num(328, 25, 2) + num(434, 25, 3) + num(134, 206, 4) + num(335, 160, 5))
    return f'<svg class="fig" viewBox="0 0 540 242">{body}</svg>'


CSS = """
@page{size:640px 905px;margin:0}*{box-sizing:border-box}html,body{margin:0}
body{font:16.5px/1.62 FONT;color:#1a2233;-webkit-print-color-adjust:exact}
section{width:640px;height:905px;padding:54px 50px 0;position:relative;overflow:hidden;break-after:page}
section:last-child{break-after:auto}
h1{font-size:31px;line-height:1.25;margin:0 0 12px;font-weight:700}
h1.cover{font-size:41px;margin-top:6px}
p{margin:0 0 11px}p.lead{font-size:18px}
b,kbd{font-weight:600}
kbd{font-family:inherit;font-size:14px;border:1px solid #aab6d0;border-radius:4px;padding:0 5px;white-space:nowrap}
.i{width:18px;height:18px;vertical-align:-3.5px;margin:0 2px;color:#185ad2;fill:none;stroke:#185ad2;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
table{border-collapse:collapse;width:100%;margin:4px 0 20px}td{border-top:1px solid #d5dcea;padding:9px 0;vertical-align:top}
tr:last-child td{border-bottom:1px solid #d5dcea}td:first-child{width:WCOL;padding-right:14px;font-weight:600}
.try{margin-top:28px;border:1.6px dashed #6f95e6;border-radius:8px;padding:14px 18px}
.h{font-size:16px;margin:0 0 5px;color:#185ad2;font-weight:700}.try p{margin:0 0 6px}
.fig{width:540px;height:242px;display:block;margin:6px 0 10px}
.win{fill:#fff;stroke:#1a2233;stroke-width:1.6}.ln{stroke:#aab6d0;stroke-width:1.2;fill:none}.dot{fill:#c3cce0}
.pg{fill:#fff;stroke:#7d8bab;stroke-width:1.2}.tx{stroke:#ccd4e5;stroke-width:4;stroke-linecap:round}.bx{fill:#6f95e6}
.bar{fill:#eef3fd;stroke:#aab6d0}.tab{fill:#dfe8fb}.tab.o{fill:#eef0f5}
.p1{fill:#185ad2}.p2{fill:#dc2828}.p3{fill:#1a2233}.g{fill:none;stroke:#1a2233;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
.n{fill:#ffd628}.nb{white-space:nowrap}.nt{font-size:13px;font-weight:700;text-anchor:middle;fill:#1a2233}
ol.key{list-style:none;margin:0 0 20px;padding:0;columns:2;column-gap:26px}ol.key li{margin:0 0 5px;padding-left:27px;position:relative;break-inside:avoid}
ol.key i{position:absolute;left:0;top:3px;width:19px;height:19px;border-radius:50%;background:#ffd628;font:700 12px/19px FONT;text-align:center}
ol.toc{list-style:none;margin:0;padding:0}ol.toc li{display:flex;gap:16px;border-top:1px solid #d5dcea;padding:6px 0}ol.toc b{width:86px}
.sample{width:330px;line-height:1.85}
.cell{position:absolute;border:1.6px dashed #6f95e6;border-radius:8px;padding:10px 14px}.cell .h{margin:0}.cell p{font-size:15px;margin:0;line-height:1.5}
.ghost{position:absolute;left:0;top:0}.ghost path{fill:none;stroke:#b9c6e0;stroke-width:2.4;stroke-dasharray:1 7;stroke-linecap:round}
.ghost path.rule{stroke:#d5dcea;stroke-width:1.2;stroke-dasharray:none}.ghost rect{fill:none;stroke:#7d8bab;stroke-width:1.5}
footer{position:absolute;right:50px;bottom:14px;font-size:12.5px;color:#41517b}
"""


def html(platform, zh):
    P = lambda mac, ios, android: {"mac": mac, "ios": ios, "android": android}[platform]
    k = lambda *a: " ".join(f"<kbd>{x}</kbd>" for x in a)
    rows = lambda r: "<table>" + "".join(f"<tr><td>{a}</td><td>{b}</td></tr>" for a, b in r) + "</table>"
    key = lambda items: '<ol class="key">' + "".join(f"<li><i>{n}</i>{t}</li>" for n, t in enumerate(items, 1)) + "</ol>"
    toc = lambda items: '<ol class="toc">' + "".join(f"<li><b>{a}</b><span>{b}</span></li>" for a, b in items) + "</ol>"
    pages = (_zh if zh else _en)(P, k, rows, key, toc, figure(platform))
    font = '"PingFang SC"' if zh else '"Avenir Next"'
    css = CSS.replace("FONT", font).replace("WCOL", "148px" if zh else "168px")
    foot = lambda i: f"<footer>{i}</footer>"
    glue = lambda p: re.sub(r'(<svg class="i"(?:(?!</svg>).)*</svg>)([，、。；,.])', r'<span class="nb">\1\2</span>', p)   # 标点别掉到下一行开头
    body = "".join(f"<section>{glue(p)}{foot(i)}</section>" for i, p in enumerate(pages, 1))
    return f'<!doctype html><html lang="{"zh-Hans" if zh else "en"}"><meta charset="utf-8"><title>{TITLE[zh]}</title><style>{css}</style>{body}</html>'


TITLE = {True: "UniReader 使用指南", False: "UniReader Guide"}

# 手写页：描红、擦除、框选、随便写四块（坐标 = 整页 CSS 像素）；要擦的线和要挪的星在 ink.page4()，位置对着这里
GHOST = ('<svg class="ghost" width="640" height="905" viewBox="0 0 640 905">'
         '<path d="M84 428c14-44 34-44 48 0s34 44 48 0s34-44 48 0s34 44 48 0s34-44 48 0s34 44 48 0s34-44 48 0s34 44 48 0s34-44 48 0"/>'
         '<rect x="456" y="560" width="100" height="78" rx="4"/>'
         + "".join(f'<path class="rule" d="M68 {y}h504"/>' for y in (748, 782, 816, 850)) + "</svg>")


def practice(write, erase, move, free):
    cell = lambda style, n, t: f'<div class="cell" style="{style}"><p class="h">{n}　{t[0]}</p><p>{t[1]}</p></div>'
    return (GHOST + cell("left:50px;right:50px;top:330px;height:156px", 1, write) + cell("left:50px;width:262px;top:500px;height:162px", 2, erase)
            + cell("left:328px;width:262px;top:500px;height:162px", 3, move) + cell("left:50px;right:50px;top:676px;height:192px", 4, free))


def _zh(P, k, rows, key, toc, fig):
    return [
        f"""<h1 class="cover">UniReader 使用指南</h1>
<p class="lead">这是一份练习用的 PDF，随便划，随便写。写上去的东西存在工作区里，不会改动 PDF 文件。</p>{fig}"""
        + key(P(["侧栏：书、笔记、画板", "工具栏：目录、夜间模式等", "正在看的页面", "笔工具条", f"检查器：全部标注，{k('⌘I')} 开关"],
                ["返回书库：书、笔记、画板", "目录、搜索、书写、更多", "正在看的页面", "笔工具条，点「书写」后出现"],
                ["目录 / 书库", "写字、橡皮、框选、选字", "更多：搜索、夜间模式等", "抽屉：书、笔记、画板", "正在看的页面"]))
        + toc([("第 2 页", "看书：翻页、目录、搜索"), ("第 3 页", "高亮和批注"), ("第 4 页", "手写"), ("第 5 页", "笔记和画板"), ("第 6 页", "放进自己的书，在多台设备上用")]),

        "<h1>看书</h1>" + rows(P(
            [("翻页、缩放", f"双指滑动翻页，双指捏合缩放，{k('⌘0')} 回到适合宽度"),
             ("看目录", "点工具栏里的「目录」"),
             ("在书里搜索", f"{k('⌘F')}，再按 {k('⌘G')} 到下一处"),
             ("跳到某一页", k("⌃G")),
             ("回到刚才的位置", k("⌘[")),
             ("找一本书或笔记", f"{k('⌘P')}，输入名字或拼音首字母"),
             ("夜间模式", k("⌥⌘N"))],
            [("翻页、缩放", "上下滑动翻页，双指捏合缩放，双击放大或还原"),
             ("看目录", f"点右上角的目录 {icon('list')}"),
             ("在书里搜索", f"点右上角的搜索 {icon('search')}"),
             ("跳到某一页", f"更多 {icon('dots')} ›「跳转到指定页…」"),
             ("夜间模式", f"更多 {icon('dots')} ›「夜间模式」"),
             ("换一本书", f"点左上角返回书库 {icon('back')}")],
            [("翻页、缩放", "单指滑动翻页，双指捏合缩放"),
             ("看目录、换书", f"点左上角的 {icon('list')}，抽屉里有「目录」和「书库」"),
             ("在书里搜索", f"更多 {icon('dots')} ›「搜索」"),
             ("跳到某一页", "点顶栏上的页码"),
             ("回到刚才的位置", "点顶栏上的后退箭头"),
             ("夜间模式", f"更多 {icon('dots')} ›「夜间模式」")]))
        + f"""<div class="try"><p class="h">试一试</p><p>在这本书里搜索「灯塔」，跳到第 3 页的那一段。</p>
<p>{P(f"再按 {k('⌘[')}，回到这一页。", "再打开目录，点「看书」，回到这一页。", "再点顶栏上的后退箭头，回到这一页。")}</p></div>""",

        "<h1>高亮和批注</h1>" + rows(P(
            [("高亮", f"拖动选中文字，按 {k('H')}；{k('⇧H')} 是画线"),
             ("批注", f"选中文字，按 {k('N')}。右键点空白处可以选「在此添加批注」"),
             ("改颜色、删除", "点一下那条高亮"),
             ("书签", k("⌘D")),],
            [("高亮", "长按文字，拖两端的手柄选好，再点「高亮」"),
             ("批注", "选中文字后点「添加批注」。长按空白处可以选「在此添加批注」"),
             ("改颜色、删除", "点一下那条高亮"),
             ("书签", f"更多 {icon('dots')} ›「添加书签」")],
            [("高亮", f"点顶栏的选字 {icon('ibeam')}，划过文字，在底部选颜色"),
             ("批注", "划过文字后，点底部的「批注」"),
             ("改颜色、删除", "点一下那条高亮"),
             ("书签", f"点左上角的 {icon('list')}，在「目录」里添加")]))
        + f"""<div class="try"><p class="h">试一试</p><p>把第二段的最后一句标成高亮，再给它写一条批注。</p>
<div class="sample"><p>灯塔建在海岸或礁石上，夜里用固定节奏的闪光告诉船只自己的位置。</p>
<p>相邻的灯塔节奏各不相同。船员对照灯标表，数一数闪几下、隔几秒，就知道看到的是哪一座。</p></div></div>""",

        "<h1>手写</h1>" + P(
            f"<p>在笔工具条里点「本机笔」{icon('pointer')}，或者按 {k('I')}，就能用鼠标、触控板写字。按 {k('T')} 回到选字。</p>"
            f"<p>数字键换笔，{k('E')} 切换橡皮，{k('L')} 框选，{k('⌘Z')} 撤销。再点一下正在用的笔，可以改颜色和粗细。</p><p>有触控笔和平板的话，可以拿平板当手写板，见第 6 页。</p>",
            f"<p>点右上角的书写 {icon('pen')}，底部出现笔工具条：几支笔、橡皮 {icon('eraser')}、框选 {icon('lasso')}、撤销。</p>"
            "<p>在 iPad 上用 Apple Pencil 写，手指翻页；没有 Pencil 就打开「用手指写」。iPhone 上直接用手指写，双指翻页。</p><p>想改颜色和粗细，iPad 上再点一下正在用的笔，iPhone 上点笔，选「调整这支笔…」。</p>",
            f"<p>点顶栏的写字 {icon('pen')}，拿触控笔在页面上写，手指只管翻页。再点一下换成橡皮 {icon('eraser')}，旁边还有框选 {icon('lasso')} 和撤销。</p>"
            "<p>点一下换笔的按钮换下一支笔，长按它可以改颜色和粗细。</p><p>笔尖按住页面不动，会出现选笔盘：换笔、橡皮、新建草稿纸、写文字批注。</p>")
        + practice(("写", "沿着虚线描一遍。"), ("擦", "用橡皮擦掉这几道线。"), ("挪", "框选这颗星，拖进方框。"), ("随便写", "换几支笔试试。")),

        "<h1>笔记和画板</h1>" + rows(P(
            [("Markdown 笔记", f"点侧栏里的笔记就能改，自动保存。{k('⇧⌘N')} 新建"),
             ("画板笔记", f"一张没有边界的白纸，也可以分页。{k('⌃⌘N')} 新建"),
             ("草稿纸", "盖在书页上的白纸，适合演算。右键点页面 ›「在此新建草稿纸」"),
             ("画板模式", f"把页边加宽，留出写字的地方。{k('⌥⌘C')}")],
            [("Markdown 笔记", f"在书库里点开就能改，自动保存。书库 {icon('plus')} ›「新建笔记」"),
             ("画板笔记", f"一张没有边界的白纸，也可以分页。书库 {icon('plus')} ›「新建画板笔记」"),
             ("草稿纸", "盖在书页上的白纸，适合演算。长按页面 ›「在此新建草稿纸」")],
            [("Markdown 笔记", f"在 {icon('list')} ›「书库」›「笔记」里点开就能改，自动保存"),
             ("画板笔记", f"一张没有边界的白纸，也可以分页。在 {icon('list')} ›「书库」›「画板」里新建"),
             ("草稿纸", "盖在书页上的白纸，适合演算。点顶栏的「草稿纸」"),
             ("画板模式", "把页边加宽，留出写字的地方。点顶栏的「画板模式」")]))
        + f"""<p>笔记里输入 <b>[[</b> 再写书名或笔记名，就是一个链接。写成 <b>[[UniReader 使用指南#page=3]]</b>，点一下就到这本书的第 3 页。</p>
<div class="try"><p class="h">试一试</p><p>{P("在侧栏里打开这几篇", "回到书库，打开这几篇", "在书库里打开这几篇")}：</p>
<p><b>从这里开始</b>：一张清单，做完一项勾一项。</p><p><b>Markdown 写法</b>：公式、表格、链接，还有能遮住答案的写法。</p>
<p><b>读书笔记示例</b>：一边看书一边记，链接能跳回书里。</p><p><b>灯塔能看多远</b>：一张手写的画板。</p></div>""",

        "<h1>放进自己的书</h1>" + rows(P(
            [("添加 PDF", f"把 PDF 拖进窗口，或者按 {k('⌘O')}"),
             ("新建工作区", "菜单「文件」›「工作区…」›「新建工作区…」"),
             ("找回删掉的东西", "菜单「文件」›「回收站…」")],
            [("添加 PDF", f"书库 {icon('plus')} ›「导入 PDF」"),
             ("新建工作区", f"回到工作区列表，点 {icon('plus')} ›「新建工作区…」"),
             ("找回删掉的东西", f"书库 {icon('dots')} ›「回收站」")],
            [("添加 PDF", f"{icon('list')} ›「书库」›「文档」›「添加 PDF…」。第一次会要权限：点「去授权」，打开「所有文件访问权限」"),
             ("新建工作区", "在启动页点「新建」，选一个存放的位置"),
             ("找回删掉的东西", f"更多 {icon('dots')} ›「回收站…」")]))
        + "<p>一个工作区是一个 .unrd 文件夹，书、笔记和笔迹都在里面。一门课、一个项目各放一个，找起来方便。</p>"
        + "<h1 style='font-size:23px;margin-top:26px'>在多台设备上用</h1>" + P(
            "<p><b>拿平板当手写板</b>　点工具栏里的「平板」，启动后用平板或手机上的 UniReader 扫二维码。写的字直接出现在 Mac 上。</p>"
            "<p><b>同步</b>　在自己的机器上运行 UniReader 服务器，几台设备都连它，写的东西自动同步，不用注册账号。</p>",
            "<p><b>给 Mac 当手写板</b>　在工作区列表页点「在 Mac 上写」，扫 Mac 上的二维码。写的字直接出现在 Mac 上。</p>"
            f"<p><b>同步</b>　在自己的机器上运行 UniReader 服务器，再在工作区列表页点 {icon('plus')} ›「连接服务器…」。几台设备都连它，写的东西自动同步，不用注册账号。</p>",
            "<p><b>给 Mac 当手写板</b>　在启动页切到「连接 Mac」，扫 Mac 上的二维码。写的字直接出现在 Mac 上。</p>"
            "<p><b>同步</b>　在自己的机器上运行 UniReader 服务器，再在启动页点「连接服务器…」。几台设备都连它，写的东西自动同步，不用注册账号。</p>")
        + "<p>没有用服务器时，同一个工作区同一时间只在一台设备上打开，不然两边写的会互相覆盖。</p>",
    ]


def _en(P, k, rows, key, toc, fig):
    return [
        f"""<h1 class="cover">UniReader Guide</h1>
<p class="lead">This PDF is for practice. Mark it up and write on it. Everything you add is kept in the workspace, and the PDF file is never changed.</p>{fig}"""
        + key(P(["Sidebar: books, notes, boards", "Toolbar: contents, night mode…", "The page", "Pen toolbar", f"Inspector: all your marks, {k('⌘I')}"],
                ["Back to the library", "Contents, Search, Write, More", "The page", "Pen toolbar, shown after you tap Write"],
                ["Contents and library", "Write, erase, lasso, select text", "More: search, night mode…", "Drawer: books, notes, boards", "The page"]))
        + toc([("Page 2", "Reading: pages, contents, search"), ("Page 3", "Highlights and notes"), ("Page 4", "Handwriting"), ("Page 5", "Markdown notes and boards"), ("Page 6", "Your own books, on all your devices")]),

        "<h1>Reading</h1>" + rows(P(
            [("Scroll and zoom", f"Two fingers to scroll, pinch to zoom, {k('⌘0')} to fit the width"),
             ("Contents", "Click Contents in the toolbar"),
             ("Search this book", f"{k('⌘F')}, then {k('⌘G')} for the next match"),
             ("Go to a page", k("⌃G")),
             ("Go back", k("⌘[")),
             ("Find a book or note", f"{k('⌘P')}, then type part of its name"),
             ("Night mode", k("⌥⌘N"))],
            [("Scroll and zoom", "Swipe to scroll, pinch to zoom, double-tap to zoom in or out"),
             ("Contents", f"Tap Contents {icon('list')} at the top right"),
             ("Search this book", f"Tap Search {icon('search')} at the top right"),
             ("Go to a page", f"More {icon('dots')} › Go to Page…"),
             ("Night mode", f"More {icon('dots')} › Night Mode"),
             ("Open another book", f"Tap Back {icon('back')} at the top left")],
            [("Scroll and zoom", "One finger to scroll, pinch to zoom"),
             ("Contents, other books", f"Tap {icon('list')} at the top left. The drawer has the contents and the library"),
             ("Search this book", f"More {icon('dots')} › Search"),
             ("Go to a page", "Tap the page number in the top bar"),
             ("Go back", "Tap the back arrow in the top bar"),
             ("Night mode", f"More {icon('dots')} › Night mode")]))
        + f"""<div class="try"><p class="h">Try it</p><p>Search this book for “lighthouse” and jump to the passage on page 3.</p>
<p>{P(f"Press {k('⌘[')} to come back here.", "Open the contents and tap Reading to come back here.", "Tap the back arrow in the top bar to come back here.")}</p></div>""",

        "<h1>Highlights and notes</h1>" + rows(P(
            [("Highlight", f"Drag over some text and press {k('H')}. {k('⇧H')} underlines it"),
             ("Note", f"Select text and press {k('N')}, or right-click the page and choose Add Note Here"),
             ("Change or delete", "Click the highlight"),
             ("Bookmark", k("⌘D"))],
            [("Highlight", "Touch and hold a word, drag the handles, then tap Highlight"),
             ("Note", "Select text and tap Add Note, or touch and hold the page and choose Add Note Here"),
             ("Change or delete", "Tap the highlight"),
             ("Bookmark", f"More {icon('dots')} › Add Bookmark")],
            [("Highlight", f"Tap Select text {icon('ibeam')} in the top bar, drag over the text, then pick a color at the bottom"),
             ("Note", "Drag over the text, then tap the note button at the bottom"),
             ("Change or delete", "Tap the highlight"),
             ("Bookmark", f"Tap {icon('list')} at the top left and add one under the contents")]))
        + f"""<div class="try"><p class="h">Try it</p><p>Highlight the last sentence below, then add a note to it.</p>
<div class="sample"><p>A lighthouse stands on a coast or a reef. At night it tells ships where they are by flashing in a fixed rhythm.</p>
<p>Lighthouses near each other use different rhythms. Sailors count the flashes and the seconds between them, then look up the light in a list.</p></div></div>""",

        "<h1>Handwriting</h1>" + P(
            f"<p>Click Local Pen {icon('pointer')} in the pen toolbar, or press {k('I')}, to write with a mouse or trackpad. Press {k('T')} to select text again.</p>"
            f"<p>Number keys switch pens, {k('E')} is the eraser, {k('L')} is the lasso and {k('⌘Z')} undoes. Click the pen you are using to change its color and width.</p><p>If you have a tablet with a stylus, you can write on it instead. See page 6.</p>",
            f"<p>Tap Write {icon('pen')} at the top right. The pen toolbar has your pens, the eraser {icon('eraser')}, the lasso {icon('lasso')} and undo.</p>"
            "<p>On iPad, write with Apple Pencil and scroll with a finger, or turn on Draw with Finger. On iPhone, write with one finger and scroll with two.</p><p>To change a pen, tap it again on iPad. On iPhone, tap the pen and choose Edit Pen…</p>",
            f"<p>Tap Write {icon('pen')} in the top bar and write with a stylus. Fingers only scroll. Tap it again for the eraser {icon('eraser')}. The lasso {icon('lasso')} and undo are next to it.</p>"
            "<p>Tap the pen button for the next pen. Touch and hold it to change color and width.</p><p>Hold the stylus still on the page to open the pen wheel: pens, eraser, a new scratchpad, or a text note.</p>")
        + practice(("Write", "Trace the dotted line."), ("Erase", "Rub out these lines."), ("Move", "Lasso it, drag it into the box."), ("Anything you like", "Try a few different pens.")),

        "<h1>Notes and boards</h1>" + rows(P(
            [("Markdown notes", f"Click one in the sidebar and type. It saves by itself. {k('⇧⌘N')} makes a new one"),
             ("Boards", f"Paper without edges, or with pages if you like. {k('⌃⌘N')}"),
             ("Scratchpads", "Paper on top of the page, for working things out. Right-click › New Scratchpad Here"),
             ("Canvas mode", f"Wider margins to write in. {k('⌥⌘C')}")],
            [("Markdown notes", f"Tap one in the library and type. It saves by itself. Library {icon('plus')} › New Note"),
             ("Boards", f"Paper without edges, or with pages if you like. Library {icon('plus')} › New Board"),
             ("Scratchpads", "Paper on top of the page, for working things out. Touch and hold the page › New Scratchpad Here")],
            [("Markdown notes", f"Open one from the library in the drawer {icon('list')} and type. It saves by itself"),
             ("Boards", f"Paper without edges, or with pages if you like. Add one from the library in the drawer {icon('list')}"),
             ("Scratchpads", "Paper on top of the page, for working things out. There is a button in the top bar"),
             ("Canvas mode", "Wider margins to write in. There is a button in the top bar")]))
        + f"""<p>In a note, type <b>[[</b> and the name of a book or note to link to it. <b>[[UniReader Guide#page=3]]</b> opens page 3 of this book.</p>
<div class="try"><p class="h">Try it</p><p>{P("Open these from the sidebar", "Go back to the library and open these", "Open these from the library")}:</p>
<p><b>Start here</b>: a short checklist to work through.</p><p><b>Writing Markdown</b>: formulas, tables, links, and answers you can hide.</p>
<p><b>Reading notes example</b>: notes taken alongside a book, with links back to it.</p><p><b>How far a lighthouse can be seen</b>: a handwritten board.</p></div>""",

        "<h1>Your own books</h1>" + rows(P(
            [("Add a PDF", f"Drag it into the window, or press {k('⌘O')}"),
             ("New workspace", "File › Workspaces… › New Workspace…"),
             ("Get something back", "File › Recently Deleted…")],
            [("Add a PDF", f"Library {icon('plus')} › Import PDF"),
             ("New workspace", f"In the list of workspaces, {icon('plus')} › New Workspace…"),
             ("Get something back", f"Library {icon('dots')} › Recently Deleted")],
            [("Add a PDF", f"Tap {icon('list')}, then add one from the library. The first time, tap Open Settings and allow access to all files"),
             ("New workspace", "On the start page, tap New and choose where to keep it"),
             ("Get something back", f"More {icon('dots')} › Trash…")]))
        + "<p>A workspace is a folder ending in .unrd that holds your books, notes and handwriting. Keep one for each course or project.</p>"
        + "<h1 style='font-size:23px;margin-top:26px'>On all your devices</h1>" + P(
            "<p><b>Write on a tablet</b>　Click Tablet in the toolbar and start it, then scan the QR code with UniReader on your tablet or phone. What you write appears on the Mac.</p>"
            "<p><b>Sync</b>　Run a UniReader server on a machine you own and connect your devices to it. Changes sync by themselves, and there is no account to create.</p>",
            "<p><b>Write on your Mac</b>　In the list of workspaces, tap Write on Your Mac and scan the QR code on the Mac. What you write appears there.</p>"
            f"<p><b>Sync</b>　Run a UniReader server on a machine you own, then choose {icon('plus')} › Connect to Server… in the list of workspaces. Changes sync by themselves, and there is no account to create.</p>",
            "<p><b>Write on your Mac</b>　On the start page, switch to Connect to Mac and scan the QR code on the Mac. What you write appears there.</p>"
            "<p><b>Sync</b>　Run a UniReader server on a machine you own, then connect to it on the start page. Changes sync by themselves, and there is no account to create.</p>")
        + "<p>Without a server, open a workspace on one device at a time. Otherwise the two copies overwrite each other.</p>",
    ]
