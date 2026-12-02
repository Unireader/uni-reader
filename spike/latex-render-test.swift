// 笔记公式渲染（2026-12-02 起 RaTeX，`NoteLatexRenderer` → 引擎 `RaTeXBridge`）的测试：① 用户报过的、301 工作区笔记普查里
// SwiftMath 排不出来的、SwiftMath 时代靠 `LatexCompat` 替换的写法都能排；② 语法错误排不出来（App 原样显示源码）并带原因；
// ③ 块公式按 display 样式、比行内大；④ 基线；⑤ 中文。替代原先的 `spike/latex-compat-test.swift`（`LatexCompat` 已删）。
// 运行（先按 AGENTS.md 编一次 Debug，要用它的产物）：
//   P=build/dev/Build/Products/Debug; D=/tmp/latex-render; mkdir -p $D && cp spike/latex-render-test.swift $D/main.swift \
//     && { [ -d $D/RaTeX_RaTeX.bundle ] || cp -R $P/RaTeX_RaTeX.bundle $D/; } \
//     && swiftc -I $P -I $P/include $D/main.swift $P/MarkdownEngine.o $P/MarkdownEngineRaTeX.o $P/RaTeX.o $P/libratex_ffi.a -o $D/run \
//     && CFFIXED_USER_HOME=/tmp/latex-render-home $D/run
// RaTeX 的 KaTeX 字体包按 `Bundle.module` 找，要和可执行文件放在同一目录——所以上面要把 bundle 复制过去。
// `CFFIXED_USER_HOME`：桥接层的磁盘缓存按源码当键、与 App 共用，不隔离会读到旧图、也会往 App 的缓存里塞图。
// `LATEX_SAMPLE_DIR=<目录>` 时把 `looks` 的图存成 PNG（样子对不对要人眼看）。
import AppKit
import MarkdownEngine
import MarkdownEngineRaTeX

_ = NSApplication.shared   // bridge 要读 NSApp.keyWindow 判深浅色，NSApp 不能是 nil

var failures = 0, total = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    total += 1
    if ok { print("✅ \(label)") } else { failures += 1; print("❌ \(label) \(detail())") }
}

let bridge = RaTeXBridge()
let theme = MarkdownEditorTheme.default
func render(_ f: String, _ mode: LatexRenderMode = .inline) -> LatexRenderResult? {
    bridge.render(latex: f, mode: mode, fontSize: 18, theme: theme)
}

// ① 能排。`looks` 另出样张
let looks: [(String, LatexRenderMode)] = [
    (#"\int \frac{1}{x}\,dx = \ln|x|+C \qquad \left(\because\,(\ln|x|)'=\frac{1}{x}\right)"#, .display),   // 用户 2026-12-02
    (#"\int \tan x\,dx = -\int \frac{(\cos x)'\,dx}{\cos x}\ \xlongequal{u=\cos x}\ -\int\frac{du}{u} = -\ln|\cos x|+C"#, .display),
    (#"k = \frac{|y''|}{\left[1 + (y')^2\right]^{\frac{3}{2}}} = \boxed{\frac{2}{3}}"#, .display),
    (#"f(x) = \underbrace{\frac{f(x) - f(-x)}{2}}_{\text{奇}} + \underbrace{\frac{f(x) + f(-x)}{2}}_{\text{偶}}"#, .display),
    (#"\lim_{\substack{x \to x_0 \\ y \to y_0}} f(x, y) = A,\quad \mathring{U}(P_0, \delta)"#, .display),
    (#"\overrightarrow{P_0P}\perp\boldsymbol{n} \iff \overrightarrow{P_0P}\cdot\boldsymbol{n} = 0"#, .inline),
    (#"\begin{vmatrix} 1 & a \\ 1 & b \end{vmatrix} \xrightarrow{\ \text{转置}\ } \begin{vmatrix} 1 & 1 \\ a & b \end{vmatrix}"#, .display),
    (#"\begin{cases} x = \dfrac{3at}{1 + t^3} \\[4pt] y = \dfrac{3at^2}{1 + t^3} \end{cases}\ (a > 0)"#, .display),
    (#"\begin{array}{c|ccc} X & -1 & 0 & 1 \\ \hline P & \frac14 & \frac12 & \frac14 \end{array}"#, .inline),
    (#"V = \dfrac{1}{3}\pi r^2 h,\quad -\frac{1}{2},\quad \sum_j k_j A_{ij},\quad x \text{且} y"#, .inline),
]
let more = [
    #"e^{-x}\big[(a) - 2(b)\big] \Bigl( a \Bigr) a \bigm| b"#, #"\tfrac{a}{b} \cfrac{1}{x} \dbinom{n}{k}"#,
    #"a_1,\dots,a_n,\ a\leqslant b\geqslant c,\ a \lt b \gt c"#, #"\lvert x\rvert + \lVert v\rVert, \left( a \middle| b \right)"#,
    #"\operatorname{sgn} x + \operatorname*{arg\,max}"#, #"\iint_D f + \iiint_V g, a \equiv b \pmod{p}, a \bmod b"#,
    #"a \not= b, x\not\in A, p \implies q \impliedby r, A \nRightarrow B"#, #"\boldsymbol{\alpha}+\mathscr{F}+\varnothing, a\:b, \arctan\space x"#,
    #"x = 1 \tag{1}"#, #"\begin{align} a &= b \\ c &= d \end{align}"#, #"\begin{gather*} a \\ b \end{gather*}"#,
    #"F(n)=\left\{\begin{aligned} &0, && n=0 \\ &1, && n=1 \\ &F(n-1)+F(n-2), && n>1 \end{aligned}\right."#,
    #"\stackrel{\text{def}}{=}\underset{n}{\sim}\overset{L}{=}, \overbrace{a+b}^{n}, \sum\limits_{i=1}^n a_i"#,
    #"\xlongequal[n]{k} \xleftarrow[n]{k}"#,
]
for (f, mode) in looks { check("renders: \(f)", render(f, mode) != nil) }
for f in more { check("renders: \(f)", render(f) != nil) }

// ② 语法错误：排不出来、有原因
for f in [#"\frac{a}{b"#, #"\notACommand x"#, #"\Sigmaxyz"#] {
    let why = RaTeXBridge.parseError(f)
    check("parse error: \(f) → \(why ?? "nil")", render(f) == nil && why != nil)
}
check("能排的没有报错原因", RaTeXBridge.parseError(#"\frac{a}{b}"#) == nil)

// ③ 块公式按 display 样式
if let i = render(#"\sum_{i=1}^n \frac{1}{i}"#, .inline), let d = render(#"\sum_{i=1}^n \frac{1}{i}"#, .display) {
    check("display 比 inline 大", d.size.height > i.size.height * 1.3, "inline \(i.size) display \(d.size)")
} else { check("display 比 inline 大", false, "排不出来") }

// ④ 基线：x 几乎没有下沉，下标、分式比它多，且都在图里
if let x = render("x"), let s = render("x_n"), let fr = render(#"\frac{1}{2}"#) {
    check("基线：x", x.baselineOffset >= 0 && x.baselineOffset < x.size.height * 0.3, "\(x.baselineOffset) / \(x.size)")
    check("基线：下标比 x 低", s.baselineOffset > x.baselineOffset, "\(s.baselineOffset) vs \(x.baselineOffset)")
    check("基线：分式在图中间", fr.baselineOffset > x.baselineOffset && fr.baselineOffset < fr.size.height * 0.7, "\(fr.baselineOffset) / \(fr.size)")
} else { check("基线", false, "排不出来") }

// ⑤ 中文：两个字比一个字宽得多（每个字一个字形，没有丢字）
if let one = render(#"\text{奇}"#), let two = render(#"\text{奇偶}"#) {
    check("中文每个字都画出来", two.size.width > one.size.width * 1.6, "\(one.size) / \(two.size)")
} else { check("中文每个字都画出来", false, "排不出来") }

if let dir = ProcessInfo.processInfo.environment["LATEX_SAMPLE_DIR"] {
    for (n, (f, mode)) in looks.enumerated() {
        if let img = render(f, mode)?.image, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("look-\(n).png"))
        }
    }
}

print(failures == 0 ? "\n全部通过（\(total) 项）" : "\n❌ \(failures) 项失败")
exit(failures == 0 ? 0 : 1)
