#!/usr/bin/env python3
"""Packages/UniReaderKit 里外面用不到的 `public`（清理方案第 55 项；`scripts/lint-rules.sh` 的 `public-unused` 调它）。

规矩（`Packages/UniReaderKit/Package.swift` 开头）：只给 App / 服务器真正要用的东西加 `public`，测试用 `@testable import`。

外面 = 本模块之外的一切会 import 它的代码：App（Sources/、iOS 版 ios/Sources/）、服务器（server/Sources、server/Tests）、包里别的模块与工具、
别的模块的测试、界面测试（Tests/UniReaderTests）、spike（有的把 UniCore 源码编成小模块再 import）。
本模块自己的测试用 `@testable import`，不算。

按名字判断（保守：名字在外面出现过就算用到，哪怕是别的类型的同名成员）：
  - 类型 / 函数 / 属性：名字（整词；一行几个的任一个）在外面出现过 → 该 public；
  - init：所在类型（含 extension 里写的）的名字在外面出现过 → 该 public；subscript 与运算符不查；
  - 外层类型不 public 了，成员的 public 也该去掉；
  - 该 public 的声明那一行（与枚举的 case）里提到的类型也该 public（反复做到不再变）。
编译器要求必须 public、名字却没在外面出现的（协议要求的实现、public 函数默认参数里调的 init），在那一行末尾写 `// public：<原因>`，这里就不查。

用法：python3 scripts/check-public.py      有就逐条列出、退出码 1；没有退出码 0
"""
import re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
PKG = ROOT / "Packages/UniReaderKit"
MODULES = ["UniStore", "UniSync", "UniSyncClient", "UniCore", "UniAnim"]

MODS = r'(?:(?:static|class|final|override|mutating|nonmutating|convenience|required|indirect|lazy|dynamic|nonisolated|weak|unowned)\s+)*'
DECL = re.compile(r'^(\s*(?:@[\w.]+(?:\([^)]*\))?\s+)*)public\s+((?:private|fileprivate|internal)\(set\)\s+)?' + MODS +
                  r'(func|var|let|init|subscript|struct|class|enum|protocol|typealias|actor)\b(.*)$')
TYPE_KINDS = {"struct", "class", "enum", "protocol", "actor"}


def swift_files(*dirs):
    out = []
    for d in dirs:
        p = ROOT / d
        if p.is_file():
            out.append(p)
        elif p.is_dir():
            out += sorted(p.rglob("*.swift"))
    return out


def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)


def decl_name(kind, rest):
    rest = rest.strip()
    if kind in ("init", "subscript"):
        return kind
    m = re.match(r'([A-Za-z_]\w*)', rest)
    if m:
        return m.group(1)
    return None   # 运算符等


def all_names(d):
    """一行声明的全部名字：`let a = 1, b = 2` 这种一行几个的都算。"""
    if d["kind"] in ("var", "let"):
        rest = DECL.match(d["text"]).group(4)
        return re.findall(r'(?:^|,)\s*([A-Za-z_]\w*)\s*[:=]', rest) or [d["name"]]
    return [d["name"]]


def parse_module(mod):
    """返回 [(file, lineno, kind, name, enclosing_types(list of decl ids), text)]；decl id = (file, lineno)。"""
    decls = []
    for f in swift_files(f"Packages/UniReaderKit/Sources/{mod}"):
        lines = f.read_text().split("\n")
        stack = []   # (decl id or None, depth at which the type body opened)
        depth = 0
        in_block_comment = False
        in_multiline_string = False
        for i, line in enumerate(lines, 1):
            code = line
            # 粗略去掉注释与字符串，只为数大括号
            if in_multiline_string:
                if '"""' in code:
                    in_multiline_string = False
                    code = code.split('"""', 1)[1]
                else:
                    continue
            if code.count('"""') % 2 == 1:
                in_multiline_string = True
                code = code.split('"""', 1)[0]
            if in_block_comment:
                if '*/' in code:
                    in_block_comment = False
                    code = code.split('*/', 1)[1]
                else:
                    continue
            code = re.sub(r'/\*.*?\*/', '', code)
            if '/*' in code:
                in_block_comment = True
                code = code.split('/*', 1)[0]
            code = re.sub(r'//.*$', '', code)
            code = re.sub(r'"(?:\\.|[^"\\])*"', '""', code)
            m = DECL.match(line)
            this = None
            if m:
                kind, rest = m.group(3), m.group(4)
                this = (str(f), i)
                encl = [s[0] for s in stack if s[0] is not None]
                decls.append(dict(id=this, file=f, line=i, kind=kind, name=decl_name(kind, rest), encl=encl, text=line,
                                  owner=stack[-1][2] if stack else None))
            elif re.match(r'^\s*(indirect\s+)?case\s+\w', code) and stack and stack[-1][0] is not None:
                # 枚举的 case 跟着枚举的访问级别走：只拿来算「签名里提到的类型」，不是能去掉的 public
                decls.append(dict(id=(str(f), i), file=f, line=i, kind="case", name=None, encl=[s[0] for s in stack if s[0] is not None], text=line))
            # 类型体：这一行声明了类型、并且有 { → 进栈
            opens, closes = code.count('{'), code.count('}')
            is_type = bool(m) and m.group(3) in TYPE_KINDS
            tname = decls[-1]["name"] if is_type else None
            if not is_type:
                tm = re.match(r'^\s*(?:@[\w.]+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|final|indirect)\s+)*(struct|class|enum|protocol|actor|extension)\s+([\w.]+)', code)
                is_type = bool(tm)
                tname = tm.group(2).split(".")[-1] if tm else None
            if is_type and opens > 0:
                stack.append((this, depth + 1, tname))
            depth += opens - closes
            while stack and depth < stack[-1][1]:
                stack.pop()
    return decls


def external_text(mod):
    dirs = ["Sources", "ios/Sources", "server/Sources", "server/Tests", "Tests/UniReaderTests", "spike", "Packages/UniReaderKit/Tools"]
    dirs += [f"Packages/UniReaderKit/Sources/{m}" for m in MODULES if m != mod]
    dirs += [f"Packages/UniReaderKit/Tests/{t}" for t in ("UniStoreTests", "UniSyncTests", "UniSyncClientTests", "UniCoreTests", "UniAnimTests")
             if t != f"{mod}Tests"]
    return "\n".join(strip_comments(p.read_text(errors="ignore")) for p in swift_files(*dirs))


def analyze():
    removable = []
    for mod in MODULES:
        decls = parse_module(mod)
        ext = external_text(mod)
        words = set(re.findall(r'[A-Za-z_]\w*', ext))
        by_id = {d["id"]: d for d in decls}
        types = {d["name"]: d for d in decls if d["kind"] in TYPE_KINDS | {"typealias"} and d["name"]}

        keep = set()
        for d in decls:
            if d["name"] is None or d["kind"] == "subscript":
                keep.add(d["id"])
            elif d["kind"] == "init":
                # 所在类型（含 extension 里的）的名字在外面出现过就留：外面可能写 `.init(...)` 让编译器推断，按名字认不出来
                if d.get("owner") is None or d["owner"] in words:
                    keep.add(d["id"])
            elif any(n in words for n in all_names(d)):
                keep.add(d["id"])
        # 成员留着 → 外层类型都得留；留着的声明那一行里提到的类型也得留；外层类型去掉了 → 成员去掉。做到不再变。
        changed = True
        while changed:
            changed = False
            for d in decls:
                if d["id"] not in keep:
                    continue
                for e in d["encl"]:
                    if e in by_id and e not in keep:
                        keep.add(e); changed = True
                for w in re.findall(r'[A-Z]\w*', d["text"].split("{")[0] + " " + d["text"]):
                    t = types.get(w)
                    if t and t["id"] not in keep:
                        keep.add(t["id"]); changed = True
            for d in decls:
                if d["id"] in keep and any(e in by_id and e not in keep for e in d["encl"]):
                    keep.discard(d["id"]); changed = True
        for d in decls:
            if d["id"] not in keep and d["kind"] != "case" and "// public：" not in d["text"]:
                removable.append((mod, d))
    return removable



def main():
    rem = analyze()
    for mod, d in rem:
        print(f"{d['file'].relative_to(ROOT)}:{d['line']}  {d['kind']} {d['name']}（{mod} 外面没用到）")
    return 1 if rem else 0


if __name__ == "__main__":
    sys.exit(main())
