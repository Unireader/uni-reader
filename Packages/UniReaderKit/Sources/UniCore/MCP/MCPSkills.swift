import Foundation

/// MCP `get_skill`：外部 Agent 按主题查「UniReader 能做什么、东西该怎么写才认得」（2026-12-12 用户要：
/// 「mcp 还需要有个 skill 功能，外部的 agent 通过这个 skill 可以知道有哪些功能特性，比如 markdown 支持的拓展」）。
/// `initialize` 的说明只放一句指路，细节在这里按需取，免得每次连上都塞一大段。
/// 已有的主题说明（公式、函数图形、分步动画、习题）直接引 `MCPGuidance`，不另写一份。英文（给模型看）。
public enum MCPSkills {
    public struct Topic: Equatable {
        public let id: String
        /// 一句话：总览里列的那一行。
        public let summary: String
        public let body: String
    }

    public static let topics: [Topic] = [markdown, links, math, graphs, animations, exercises]

    public static func topic(_ id: String) -> Topic? { topics.first { $0.id == id.lowercased() } }

    /// 不给主题时回的：UniReader 有哪些东西 + 各主题一句话。
    public static var overview: String {
        """
        UniReader keeps one subject per workspace: PDFs (read, highlight, bookmark, text notes and image notes pinned on pages, \
        handwriting, custom contents, review points), Markdown notes (.md files, Obsidian-compatible), handwritten boards, \
        exercises (questions to practice, mistakes, starred, tags), a schedule (plans and daily to-dos), web pages (HTML lessons), \
        agent memories and handoff contexts, and full-text / semantic search over all of it. \
        Things link to each other through links written in notes and annotations.

        Topics — call get_skill with topic to read one before writing that kind of content:
        """ + "\n" + topics.map { "- \($0.id): \($0.summary)" }.joined(separator: "\n")
    }

    static let markdown = Topic(
        id: "markdown",
        summary: "what Markdown notes support: Obsidian extensions, tables with merged cells, pictures, HTML, custom blocks",
        body: """
        Markdown notes (separate .md files; Obsidian's dialect) — PDF text notes and image captions use the same renderer, \
        except embeds and custom blocks, which are for Markdown notes only.

        Standard: headings, **bold**, *italic*, ~~strikethrough~~, ==highlight==, lists, task lists (- [ ] / - [x], clickable), \
        block quotes, tables with alignment, fenced code (colouring for 20+ languages), footnotes ([^1] … [^1]: text, numbered \
        in order of reference) and reference links ([text][label] … [label]: url), bare web addresses become links.
        Obsidian: [[wiki links]] and links to PDF pages (see topic links); ![[note]] or ![[note#heading]] alone on its own line \
        shows that note (or section) inside this one; #tags; %%comments%% (hidden when reading); callouts \
        (> [!note] Title, > [!tip], > [!warning] …); properties = YAML at the top of the \
        note, shown as a panel — aliases: [a, b] there makes [[a]] point to this note.
        Tables: a cell holding only < joins the cell to its left, only ^ the cell above (as in the Obsidian plugin \
        Sheets Extended). Wide tables scroll sideways — no need to shorten them. In the separator row, = instead of - \
        (:==, :=:, ==:, ===) keeps that column's cells on one line (the table scrolls sideways when it does not fit); \
        this is UniReader's own syntax — other apps show such a table as plain text.
        Pictures: ![[file.png]] or ![alt](path); a bare file name is looked up anywhere in the workspace's notes; \
        ![[file.png|300]] or ![alt|300](path) sets the display width; SVG and animated GIF work. To put a PDF page or part \
        of it into a note use add_markdown_image.
        HTML: <u>, <sup>, <sub>, <br>, <img>, HTML tables, align="center", and <details><summary>Answer</summary>…</details> \
        (folded until clicked — good for answers to exercises).
        Hidden content (for study): ||answer|| inline shows as an eye until clicked (inside a table cell write \\|\\|answer\\|\\|; \
        the text between || must not start or end with a space); a callout > [!hide] Title shows only its title until \
        clicked. Only the view changes; the note opens with everything hidden again.
        Math: $…$ and $$…$$ (topic math). Custom blocks: ```grapher function graphs (topic graphs), ```anim step-by-step \
        animations (topic animations).
        Links to exercises show whether the user got the question right, wrong or has not done it yet (topic links).

        Write notes with create_markdown / edit_markdown (prefer edit_markdown for changes), never by editing files inside \
        the .unrd package. UniReader never rewrites a note on its own, so what you write stays as written.
        """)

    static let links = Topic(
        id: "links",
        summary: "how to link notes, PDF pages, annotations and exercises so UniReader opens and connects them",
        body: """
        Links are how a workspace's things connect; links lists what links where.
        - [[note name]], [[note name#heading]], [[note name|shown text]]: a Markdown note, by name (or by an alias in its \
        properties). Renaming or moving a note rewrites these links in other notes automatically.
        - [[book title]], [[book title#page=12]] (also #p=12): a PDF in the library, or one of its pages (1-based); a page link \
        shows as p.12. If the title contains [ ] or |, use the unireader:// link instead.
        - unireader:// links reach anything exactly; never build them by hand — take the ready-made link field from the tool \
        results: documents, pages and annotations (link), Markdown notes (link), exercises (exercise_link from list_exercises).
        - An exercise link is short: unireader://open?wsid=<workspace id>&ex=<first 8 characters of the id>. Copy it as it \
        is. Append &redo=1 to open the question without the user's earlier answer so they can do it again (&redo=0 shows it; \
        by default questions the user got wrong open without the answer). In notes, an exercise link shows a mark in front: \
        right, wrong, answered but not graded, or not done yet — so a table of past exam questions doubles as a checklist.
        - Write links as Markdown links with the text the reader should see: [2024 #21](unireader://open?wsid=…&ex=…).
        """)

    static let math = Topic(id: "math", summary: "how to write formulas so they render", body: MCPGuidance.math)

    static let graphs = Topic(
        id: "graphs", summary: "```grapher blocks: function graphs the reader can rotate and tune",
        body: MCPGuidance.graphs + "\n\nThe full syntax with examples: get_graph_reference; check a block with render_graph.")

    static let animations = Topic(
        id: "animations", summary: "```anim blocks: step-by-step animations of protocols, algorithms and data structures",
        body: MCPGuidance.animations + "\n\nThe full syntax with examples: get_anim_reference; check a block with render_anim.")

    static let exercises = Topic(
        id: "exercises", summary: "saving, answering, grading and opening exercises (习题)", body: MCPGuidance.exercises)
}
