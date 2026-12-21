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

    public static let topics: [Topic] = [markdown, links, math, graphs, animations, exercises, web, imports]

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
        (> [!note] Title, > [!tip], > [!warning] …; > [!note]- Title starts folded and > [!note]+ Title starts open, \
        a triangle beside the title folds / unfolds it — good for answers or long asides); properties = YAML at the top of the \
        note, shown as a panel — aliases: [a, b] there makes [[a]] point to this note.
        Tables: a cell holding only < joins the cell to its left, only ^ the cell above (as in the Obsidian plugin \
        Sheets Extended). Wide tables scroll sideways — no need to shorten them. In the separator row, = instead of - \
        (:==, :=:, ==:, ===) keeps that column's cells on one line (the table scrolls sideways when it does not fit; the user can switch it \
        with "Don't Wrap Column" in the table's right-click menu); \
        this is UniReader's own syntax — other apps show such a table as plain text.
        Pictures: ![[file.png]] or ![alt](path); a bare file name is looked up anywhere in the workspace's notes; \
        ![[file.png|300]] or ![alt|300](path) sets the display width; SVG and animated GIF work. To put a PDF page or part \
        of it into a note use add_markdown_image.
        HTML: <u>, <sup>, <sub>, <br>, <img>, HTML tables, align="center", and <details><summary>Answer</summary>…</details> \
        (folded until clicked — good for answers to exercises).
        Hidden content (for study): ||answer|| inline shows as an eye until clicked (inside a table cell write \\|\\|answer\\|\\|; \
        the text between || must not start or end with a space); the user can also select text and choose Hide / Unhide from the \
        right-click menu; a callout > [!hide] Title shows only its title until \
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

    static let web = Topic(
        id: "web",
        summary: "web pages (HTML lessons): writing them, storing progress, opening one at a page and an anchor",
        body: """
        Web pages (网页) are static HTML lessons kept in the workspace: a folder of HTML, images, CSS, JS, fonts and video, \
        shown in a UniReader tab (and on Android), synced with the workspace. Each page has an id; tools also accept its first \
        8 characters or its exact title. Read-only for the user: they change only through you or by importing the folder again.
        - list_web_pages; read_web_page (no path = the file list, path = one text file); update_web_page (prefer exact-text \
        edits; or whole files, delete, title, start_page); create_web_page (files, or a local folder); delete_web_page \
        (to Recently Deleted). Paths are relative ("lesson/2.html"); links between files are ordinary relative links.
        - Opening: open_web_page shows a page to the user. path = which file (default: where the user left off, or the start \
        page); anchor = an element's id (or <a name>) on that page to scroll to, without # — or write path as \
        "lesson/2.html#loops". An anchor without path is on the start page. If the tab is already open it jumps there without \
        reloading. The result says in anchor_in_source whether the HTML source has that id (ids added by a script are not \
        seen; the page still opens). So when you write a lesson, give each section a stable id (<h2 id="loops">) — then you \
        can send the user straight to it later.
        - Stored data: a page's scripts can keep progress or answers in the workspace (synced): \
        await unireader.set(key, value) / get(key, default) / remove / keys / getAll / clear; unireader.page = { id, title }; \
        the event unireader:change fires when the data changed elsewhere. Check if (window.unireader) first, so the page also \
        works in an ordinary browser. Read or reset it with read_web_page_data / write_web_page_data.
        - Read-only queries of the workspace's exercises from a page: unireader.documents(), exercises({…}), \
        exerciseStatus({…}), exercise(id), exerciseStats({…}), attempts({…}); unireader.watch(callback) calls back when \
        exercises or answers change. Each exercise carries link (opens it in UniReader).
        - The user finds text in a page with ⌘F (the system find bar), and Back / Forward use the page's own history first.
        - External sites open in the user's browser; a page runs from its own origin, so localStorage is per page.
        """)

    /// 从本机文件 / 目录批量导入（2026-12-21，`MCP-PLAN.md §41`）。
    static let imports = Topic(
        id: "import",
        summary: "bringing materials that are already files on this Mac into a workspace: note folders, long notes, question banks, a whole set at once",
        body: """
        When the material is already on disk, pass paths instead of sending the content through the conversation.
        - A folder of Markdown notes: import_markdown (folder; into = where inside the note source, default the folder's own \
        name; subfolders, images and attachments come along, the text is not changed). Notes that already exist with \
        different content are left alone and listed under skipped; overwrite: true replaces them (old copies go to the \
        system Trash). Same content = untouched, so importing again is safe.
        - One long note in a file: create_markdown with source_path (title defaults to the file name); overwrite: true \
        replaces a note of that name.
        - Keep the notes where they are and edit them in place: add_note_source (path) — the folder becomes a note source; \
        changes made outside UniReader show up right away.
        - Many questions in a JSON file: import_exercises with file (an array of exercises, or an object with exercises, \
        passages, group, document_id, chapters — the same format as the tool). No 50-question limit (up to \
        \(MCPImportFiles.maxExercisesPerFile)); the result lists every question. Importing again updates, not copies.
        - A folder of HTML lessons: create_web_page with folder; overwrite: true imports into the page with the same title \
        (keeps its id and stored data) instead of adding a second one.
        - A whole set at once: write a manifest JSON and call import_materials (manifest = its path). Paths in it are \
        absolute or relative to the manifest; each list entry is a path or an object:
          {"workspace": "…", "overwrite": false,
           "notes": ["笔记", {"folder": "讲义", "into": "科目/讲义", "source": "Notes", "overwrite": true}],
           "web_pages": [{"folder": "网页", "each_subfolder": true}, {"folder": "课件", "title": "…", "start_page": "a.html"}],
           "exercises": ["题库/第一章.json", {"file": "题库/真题.json", "group": "真题", "chapters": "none"}]}
          Parts run notes → web pages → exercises; one failing does not stop the rest. Running it again is safe: web pages \
        with the same title are skipped (or re-imported with overwrite), notes with the same content left alone, exercises updated.
        """)
}
