import Foundation

/// 给模型看的说明（英文），每个主题一个常量（清理方案 §2.3 第 7 条）：原来 `MCPServer.instructions` 直接拼 `MCPTools.graphWriting` /
/// `animWriting` / `mathWriting`，服务器连着整个工具目录编不出来；App 内 Agent 面板的上下文也各引一份。
/// 现在 MCP 的 `initialize` 下发 `server`，写笔记工具的字段说明与 Agent 面板上下文引用各个主题。
public enum MCPGuidance {
    /// 笔记里公式怎么写（英文，给模型看）。MCP `instructions`、写笔记工具的正文字段、Agent 面板上下文共用这一段。
    /// 别把公式包进加粗 / 斜体：用户 2026-10-07「不要出现加粗和公式一起用」。
    /// 2026-12-02 起 Mac 的排版器是 RaTeX（KaTeX 兼容），不再列「不认的命令」名单。安卓 0.3.29（2026-12-12 发布）起也用同一个引擎，不再另写安卓的限制。
    /// 2026-11-17 起写入后还有一道实测（`LatexCheck`）：排不出来的公式列给 Agent 当场改；以后要支持哪个命令按需再加。
    /// 2026-12-11 起带上表格合并单元格（引擎 v0.31.0 起支持，写法同 Obsidian 插件 Sheets Extended：只写 `<` 并入左边、只写 `^` 并入上面）。
    public static let math = "Math in notes: $…$ inline, all on one line; $$…$$ on lines of their own for a block; \\(…\\) and \\[…\\] are NOT rendered. Never put a formula inside bold or italic (no **…$x$…**): emphasize the words around it and leave the formula outside the ** or *. The renderer is KaTeX-compatible: anything KaTeX draws works (cases, aligned, array, \\boxed, \\underbrace, \\xrightarrow, \\tag …); one misspelled command or unmatched brace makes the whole formula show as raw source. After every write UniReader test-renders each formula and lists any it cannot draw; rewrite those right away. For a piecewise definition write \\left\\{\\begin{aligned} … \\end{aligned}\\right. and for multi-line equations use aligned. Tables are GFM: a row is split on every | before formulas are read, so inside a table cell never write a bare | in a formula — write absolute values and determinants as \\lvert A \\rvert and norms as \\lVert v \\rVert (not $|A|$ or $||v||$), and write any other literal | in a cell as \\|. Each table row stays on one line; use <br> for a line break inside a cell. Table cells can be merged: a cell containing only < joins the cell to its left, a cell containing only ^ joins the cell above; the merged area must be a rectangle and the header row never merges with the body rows; write a cell that should show a lone < as \\<. Keep existing < / ^ cells as they are (they are merges, not text)."

    /// 笔记里怎么放函数图形（英文，给模型看）。写法与查错由 UniReader 自己的 MCP 工具 `get_graph_reference` / `render_graph`
    /// 给（App 链接了 Grapher NG 的框架，2026-12-07 起不再要另接 grapher-ng 的 MCP）。方案见 `GRAPHER-BLOCK-PLAN.md §7`；
    /// MCP `instructions` 与 Agent 面板上下文共用。
    public static let graphs = "Graphs in Markdown notes (not in PDF text notes): a fenced block whose language is grapher, a few lines of text with one layer per line, draws a function graph the reader can rotate and tune with sliders. Use one when a formula is easier to understand as a picture — a curve and its tangent, a polar curve, a surface with a point and its tangent plane, two surfaces and their intersection — and turn the quantities worth watching into param sliders. Read get_graph_reference before writing one, check the text with render_graph (errors by line, and the picture the note will show), then write it with edit_markdown like any other text, after the paragraph that discusses the formula. Leave an existing grapher block's view: and param lines alone unless asked: the reader saves them by hand."

    /// 写进 MCP 说明与 App 内 Agent 上下文的一句（同 `graphs`）。
    public static let animations = "Step-by-step animations in Markdown notes (not in PDF text notes): a fenced block whose language is anim describes elements (time-sequence lanes, sequence-number windows, arrays, stacks, queues, variables, linked lists, trees, graphs, tables, pointers) and numbered steps of actions; the reader plays it step by step. One-line kits generate correct steps for common topics (stop-and-wait / go-back-N / selective repeat, sorting, CRC, tree traversals, BFS / DFS, Dijkstra) — prefer them. Use one when a process is easier to follow as it unfolds — protocols (stop-and-wait, sliding window, go-back-N, selective repeat), algorithm traces, data structure operations. Read get_anim_reference before writing one, check the text with render_anim (errors by line, and an image), then write it with edit_markdown like any other text."

    /// 习题（`EXERCISE-PLAN.md §3.2`）：用户说「识别习题 / 把这几页的题导进来」等时 Agent 该用哪几个工具。
    /// MCP 说明与 App 内 Agent 面板上下文共用这一段（清理方案 T8 / MS B8：原来两份长文，已经不一致——一边有 `exercise_link`、
    /// 「只看没做过的」，另一边没有）。
    public static let exercises = "Exercises (习题) are questions saved for the user to practice (练习 / 错题本 / 收藏): single / multiple choice, fill in the blank (type fill, one entry in blanks per blank) and subjective questions (type subjective — calculation, proof, short answer; answer = the reference answer). When the user says 习题册, 练习册 or 练习库 they mean these Exercises in UniReader (the 习题 part of the sidebar), not a file or a PDF. To recognize the exercises on some pages: look at each page with render_page (and read_pages for the text), transcribe every question exactly without rewording, and save them with import_exercises (page, number, stem, options or blanks, plus answer + answer_source only when the answer is printed or you are sure). The first time you import into a book (list_exercises shows no questions in it yet), ask the user how to group its questions into chapters: by the PDF's table of contents (chapters \"toc\"), their own way (printed headings, question groups, any number of levels: give each question its chapter path, top level first, and pass chapters \"none\"), or not at all (chapters \"none\"). Later imports follow the book's grouping: for table-of-contents or ungrouped books leave chapters out (a book whose chapters the user removed stays flat); for a book grouped the user's own way keep giving every question its chapter, reusing the existing level names. Regroup existing questions with update_exercises chapter when the user asks. English reading comprehension and cloze go in as one passage plus its questions: put the passage in passages ({id, type reading or cloze, title, text}; in a cloze passage write each blank as {{21}} with its printed number) and give each question passage = that id (a cloze blank is a single-choice question whose number is the blank number; its stem may be empty). If the user already answered on the page — usually by highlighting an option (list_annotations, kinds highlight) or by circling / writing (render_page with include_marks) — pass it as user_answer (user_blanks for fill). Fill in answers later from an answer key with list_exercises + update_exercises. To grade the user's fill-in or subjective answers: list_exercise_attempts (ungraded_only, or the exercise_ids you were given), render_exercise_answer for handwriting, compare with the reference answer, then grade_exercise_attempts with correct + short feedback in the user's language. When the user asks to clear (清除 / 重置) their practice records — some questions, a book, a chapter, the mistakes, a tag — use clear_exercise_records (by exercise_ids, or in bulk with the list_exercises filters; dry_run first and tell the user the count before a large batch). Each exercise can also carry the user's own note (题目笔记, note in list_exercises — not a text note on the PDF); change it with update_exercises note only when the user asks. When the user asks to star (收藏 / 加星) or unstar questions, find them with list_exercises (filter starred lists the starred ones) and pass update_exercises starred true / false. Questions can carry free-form tags (tags in list_exercises, e.g. 真题 or 模拟): import_exercises tags adds tags (only when the user asks or the page itself says so, such as a section headed 历年真题), update_exercises tags replaces the whole set (send the existing tags plus the new one to add), and list_exercises tag lists one tag's questions. To see a question as printed (figures, tables, parts on the next page) use render_exercise. To take the user to questions — one question, a book, a chapter, the mistakes or starred ones, a tag, only the ones not done or a redo round of the ones wrong last time — use open_exercises; to give a clickable link instead (e.g. in a Markdown note), use exercise_link from list_exercises as it is — it is short, so copy it rather than writing ids by hand; append &redo=1 to open the question without the user's earlier answer so they can do it again (questions they got wrong open that way by default, &redo=0 shows the answer). get_current_view on the practice tab gives the current question and the answer showing for it. Questions that do not come from a PDF (ones you wrote, found elsewhere, or the user gave you) are saved with import_exercises group \"<name>\" and no document: they live in named groups next to the books (list_exercises returns groups; list or open one with group), have no page and no original image, and chapter is a path inside the group; ask the user for the group name when they did not say. update_exercises group moves such a question to another group, or — only when the user asks — unlinks a PDF question from its PDF. Deleting a PDF keeps its questions in a group named after the book."

    /// MCP `initialize` 下发的整段说明（随 `MCPServer` 的 `instructions`）。
    public static let server = """
    UniReader is a PDF and Markdown note reader with per-workspace libraries. Pages are 1-based. \
    Call get_state first to learn which workspace and tab the user is looking at. \
    get_skill explains what UniReader supports and how to write for it, by topic — e.g. topic markdown lists the \
    Markdown extensions notes understand, topic links how to link notes, PDF pages and exercises; read a topic before \
    writing that kind of content. \
    get_current_view returns the active PDF position or the active Markdown note's live text and revision. \
    There are two different kinds of notes; keep them apart. A text note (批注 / 文字笔记 in the UI) is pinned to a spot \
    on a PDF page — what the user makes with right-click › Add Note Here, or by selecting text and adding a note; \
    use add_note / list_annotations / delete_annotations. A Markdown note (Markdown 笔记) is a separate .md file \
    opened in its own tab; use the *_markdown tools. When the user just says "note" (笔记) without saying which, \
    go by the active tab: a PDF tab means a text note on that document, a Markdown note tab means a Markdown note. \
    For Markdown notes: list_markdown_notes gives note_ref values; read_markdown reads any note by line range \
    (with line numbers), by search, or as a heading outline; edit_markdown changes part of a note by exact \
    old_text replacement or line insertion — prefer it over update_markdown, which replaces the whole text; \
    create_markdown makes a new note (in the built-in Notes folder or a referenced folder such as an Obsidian vault) — \
    use it instead of writing .md files yourself; rename_markdown renames a note or moves it to another folder or \
    note source, move_markdown_folder renames or moves a whole folder, delete_markdown moves a note to the system \
    Trash. Renaming or moving rewrites the [[wiki links]] in other notes that pointed at the old name or path \
    automatically and lists them (relinked) — do not edit those links again; links that still broke (and links \
    to a deleted note) are only reported: change those only if the user asks. \
    markdown_links shows a note's links and backlinks (or every broken link); open_markdown shows a note to the user; \
    add_markdown_image puts a PDF page or a region of it into a note as an image. \
    Never edit files inside a .unrd package directly. \
    To find something anywhere in the workspace — PDF pages, Markdown notes, annotations, exercises, agent contexts — \
    use search first (one call, ranked, ignores line breaks and spaces); then follow up with read_pages, search_text \
    (highlight rectangles inside one PDF), read_markdown or list_annotations. \
    update_annotations changes existing text notes, highlights, bookmarks and image-note captions in place; \
    update_document renames a document in the library or changes its group. \
    A PDF without a usable outline can get custom contents stored in the workspace (the PDF file is not changed): \
    get_document returns them as toc (toc_source tells which), set_toc writes the whole list. \
    Review points (回顾点) mark spots in PDFs for periodic review, each with a tag, a remark and a period number \
    (no dates): list_reviews / add_reviews / update_reviews (advance = reviewed, move later) / delete_reviews. \
    Boards (画板笔记) are handwritten whiteboards: list_boards lists them, render_board shows one as an image so you \
    can read the handwriting, open_board shows it to the user. \
    One workspace is one subject; its notes, PDF pages and annotations are linked by what is written in notes and \
    annotations: [[note name]], [[book title]], [[book title#page=12]] (a page of a PDF in the library) and \
    unireader:// links. links shows what a note, page, book or annotation links to and what links to it (or every \
    link with all); to connect things, write such a link into a note with edit_markdown when the user asks. \
    Agent contexts (Agent 上下文) are handoff summaries of earlier conversations saved in the workspace so any agent \
    can continue that work: when the user asks to continue earlier work or mentions a saved context, find it with \
    list_agent_contexts and read it with read_agent_context; save one with save_agent_context only when the user asks. \
    Memories (Agent 记忆) are short long-term facts agents saved in the workspace for later conversations: read them \
    with list_memories at the start of a task. \(AgentMemoryText.instructions) \
    The schedule (日程, calendar + to-dos) holds the user's plans and daily items, per workspace: list_schedule reads it \
    (today and the next two weeks, overdue items, items with no day, and the user's notes on how finished items went); \
    when the user asks you to plan their study, check their progress first, then write the plan with add_schedule_items \
    as one plan (one concrete task per item, on a day, with [[book title#page=N]] links in detail); reschedule, tick off \
    or rewrite items with update_schedule_items; delete_schedule removes items or whole plans (to the Trash); \
    open_schedule shows a day or an item to the user. \
    Web pages (网页) are static HTML lessons (HTML, images, CSS, JS) stored in the workspace: list_web_pages, \
    read_web_page (file list, or one text file), update_web_page (exact-text edits / whole files / delete), \
    create_web_page (write a new lesson, or import a local folder), open_web_page shows one to the user \
    (at a page, and at an anchor = an element id on it; get_skill topic web), \
    delete_web_page moves them to Recently Deleted; \
    pages can store progress with window.unireader, read or change it with read_web_page_data / write_web_page_data. \
    To count things — documents, pages read, annotations, notes, exercises (done, right, wrong, mistakes, starred, \
    tags), practice per day, schedule progress, memories, conversations — call workspace_stats instead of reading \
    whole lists. \
    \(math) \
    \(graphs) \
    \(animations) \
    Most PDF tools default to the document in the key window when no target is given. \
    document_id is a stable UUID inside a workspace; file paths may change. \
    read_pages returns the OCR text UniReader has cached for a page, or the PDF's own text where there is none \
    (empty with a hint when neither exists); copy quotes for add_highlight / add_note from it. \
    \(exercises)
    """
}
