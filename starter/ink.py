"""示例工作区里的手写笔迹。书页上的坐标 = 整页 CSS 像素（同 book.py，由 StarterSeed 归一化）；画板上的是画布坐标。

一笔 = {color, width, type, points: [[x, y, 压感]…]}；形状用几个控制点写，Catmull-Rom 连成曲线，带一点手抖。
"""
import math
import random

INK, RED, BLUE = dict(r=20, g=20, b=20, a=.95), dict(r=220, g=40, b=40, a=.95), dict(r=24, g=90, b=210, a=.95)
YELLOW, GRAY = dict(r=255, g=214, b=40, a=.40), dict(r=125, g=139, b=171, a=.9)

GLYPHS = {
    "d": [[(.74, .66), (.45, .55), (.16, .8), (.18, 1.2), (.45, 1.34), (.72, 1.1), (.76, .62)], [(.78, 0), (.76, .7), (.8, 1.34)]],
    "h": [[(.2, 0), (.2, .7), (.18, 1.33)], [(.19, .95), (.42, .64), (.68, .74), (.7, 1.05), (.72, 1.33)]],
    "k": [[(.2, 0), (.2, .7), (.2, 1.34)], [(.7, .6), (.24, 1), (.24, 1), (.76, 1.34)]],
    "m": [[(.08, .66), (.1, 1), (.08, 1.33)], [(.1, .88), (.28, .64), (.43, .85), (.44, 1.33)], [(.45, .86), (.66, .64), (.83, .86), (.85, 1.34)]],
    "2": [[(.15, .35), (.38, .08), (.7, .2), (.68, .55), (.4, .95), (.12, 1.3), (.12, 1.3), (.5, 1.26), (.84, 1.3)]],
    "3": [[(.16, .2), (.45, .06), (.74, .28), (.62, .55), (.4, .65), (.4, .65), (.72, .78), (.78, 1.08), (.5, 1.34), (.14, 1.2)]],
    "4": [[(.6, .05), (.35, .5), (.1, .9), (.1, .9), (.45, .9), (.86, .88)], [(.62, .5), (.62, .95), (.6, 1.36)]],
    "5": [[(.3, .1), (.24, .62), (.24, .62), (.55, .54), (.8, .85), (.68, 1.22), (.4, 1.36), (.12, 1.22)], [(.3, .1), (.55, .1), (.78, .07)]],
    "7": [[(.12, .12), (.45, .1), (.8, .1), (.8, .1), (.58, .6), (.4, 1.34)]],
    "9": [[(.74, .3), (.5, .08), (.2, .28), (.26, .62), (.52, .7), (.74, .4), (.74, .4), (.74, .8), (.6, 1.34)]],
    "=": [[(.06, .72), (.4, .69), (.8, .71)], [(.08, 1.02), (.42, .99), (.82, 1.01)]],
    ".": [[(.2, 1.26), (.26, 1.3), (.22, 1.34), (.17, 1.3), (.2, 1.26)]],
    "√": [[(0, .85), (.14, .75), (.3, 1.36), (.3, 1.36), (.52, -.12), (.52, -.12), (1, -.15), (1.62, -.14)]],
    " ": [],
}
ADVANCE = {" ": .5, ".": .46, "√": .72, "m": 1.0}


def curve(pts, step=3.0):
    p = lambda i: pts[max(0, min(len(pts) - 1, i))]
    out = []
    for i in range(len(pts) - 1):
        a, b, d, e = p(i - 1), p(i), p(i + 1), p(i + 2)
        n = max(3, int(math.dist(b, d) / step))
        for k in range(0 if i == 0 else 1, n + 1):
            t = k / n
            f = lambda j: .5 * (2 * b[j] + (d[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * d[j] - e[j]) * t * t + (3 * b[j] - a[j] - 3 * d[j] + e[j]) * t ** 3)
            out.append((f(0), f(1)))
    n = len(out)
    return [[round(x, 2), round(y, 2), round(.34 + .28 * math.sin(math.pi * (.12 + .85 * i / max(1, n - 1))) + .02 * math.sin(i * 1.7), 3)]
            for i, (x, y) in enumerate(out)]


class Sheet:
    def __init__(self, seed):
        self.strokes, self.rnd = [], random.Random(seed)

    def add(self, pts, color, width, kind="ballpoint"):
        self.strokes.append(dict(color=color, width=width, type=kind, points=curve(pts)))

    def line(self, a, b, color, width, kind="ballpoint", n=4, shake=.8):
        r = self.rnd.uniform
        self.add([(a[0] + (b[0] - a[0]) * i / n + r(-shake, shake), a[1] + (b[1] - a[1]) * i / n + r(-shake, shake)) for i in range(n + 1)], color, width, kind)

    def word(self, text, x, y, size, color, width):
        r = self.rnd.uniform
        for ch in text:
            for g in GLYPHS[ch]:
                self.add([(x + (px + r(-.012, .012)) * size, y + (py + r(-.012, .012)) * size) for px, py in g], color, width)
            x += size * (ADVANCE.get(ch, .98) + .05)
        return x


def page4():
    """「手写」那一页：要擦掉的几道线、要挪进方框的星。"""
    s = Sheet(4)
    for i, y in enumerate((580, 606, 632)):
        s.add([(78 + j * 26, y + (7 if j % 2 else -7) + s.rnd.uniform(-1.5, 1.5)) for j in range(9)], (RED, BLUE, INK)[i], 6)
    tip = lambda i: (396 + 30 * math.sin(math.pi * .8 * i), 602 - 30 * math.cos(math.pi * .8 * i))
    pts = []
    for i in range(6):
        pts += [tip(i), tip(i)]
    s.add(pts, BLUE, 6)
    return s.strokes


def board(scale):
    """画板「灯塔能看多远」：地球的弧面、灯塔、船、擦着海面的那条光线，和算式。

    画板第一次打开时画布原点在屏幕正中、不缩放，所以整幅画以原点为中心；手机和平板上用小一号的（scale），一屏看得全。
    """
    s = Sheet(11)
    sea = lambda x: 60 + .0014 * x * x
    beam = [(-296, 58), (-60, 56), (190, 60)]
    s.add([beam[0], (-150, 57), (0, 58), beam[2]], YELLOW, 24, "marker")
    s.add([(x, sea(x)) for x in range(-400, 331, 40)], INK, 5, "fountain")
    # 灯塔：塔身、灯室、两道红条
    base, top = sea(-300) + 4, 74
    s.add([(-326, base), (-320, 130), (-314, top)], INK, 4)
    s.add([(-272, base - 4), (-279, 130), (-285, top)], INK, 4)
    s.line((-322, top), (-277, top - 1), INK, 4)
    s.add([(-311, top), (-312, 46), (-312, 46), (-300, 30), (-287, 46), (-287, 46), (-288, top)], INK, 4)
    for y in (106, 142):
        for d in (0, 5, 10):
            s.line((-317 - (y - 90) * .05, y + d), (-282 + (y - 90) * .05, y + d - 1), RED, 5, n=3, shake=.6)
    # 船：船身和桅杆
    deck = sea(205) - 22
    s.add([(162, deck), (176, deck + 22), (176, deck + 22), (232, deck + 24), (232, deck + 24), (250, deck - 2), (250, deck - 2), (205, deck), (162, deck)], INK, 4)
    s.line((205, deck), (205, 62), INK, 4)
    s.add([(207, 66), (240, 88), (240, 88), (207, 94)], BLUE, 4)
    # 光线擦过海面的那一点
    s.add([(3 * math.cos(t), 59 + 3 * math.sin(t)) for t in [i * .8 for i in range(9)]], RED, 6)
    # 标注：h 和 d
    s.line((-346, top - 26), (-352, base - 8), RED, 3)
    s.word("h", -386, 128, 26, RED, 4)
    for a, b in (((-288, 6), (-160, 4)), ((-100, 4), (-6, 6))):
        s.line(a, b, RED, 3)
    s.add([(-276, -3), (-290, 6), (-275, 14)], RED, 3)
    s.add([(-18, -4), (-4, 6), (-19, 14)], RED, 3)
    s.word("d", -142, -14, 26, RED, 4)
    s.word("d=3.57√h", -110, -176, 44, BLUE, 5)
    x = s.word("h=49m", -110, -86, 30, INK, 4)
    s.word("d=25km", x + 34, -86, 30, INK, 4)
    for t in s.strokes:
        t["points"] = [[round((x + 35) * scale, 2), round((y - 54) * scale, 2), p] for x, y, p in t["points"]]
        t["width"] = round(t["width"] * (.35 + .65 * scale), 2)
    return s.strokes
