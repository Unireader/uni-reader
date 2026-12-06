import Foundation

// ```anim 块的写法全文（MCP `get_anim_reference` 原样给 Agent；`ANIM-BLOCK-PLAN.md §3` 以它为准）。
// 示例都要能无错运行：模块测试 `AnimTests` 逐个检查。

extension AnimText {
    public static let examples: [String] = [
        """
        title Go-Back-N: window 4, frame 2 lost
        lanes Sender Receiver
        seq SW 0..7 window=4 at=Sender
        var expected = 0

        step Send frames 0-3 without waiting
          send Sender -> Receiver "0"
          send Sender -> Receiver "1"
          send Sender -> Receiver "2" lost
          timer Sender "T2" start
          send Sender -> Receiver "3"
        step Receiver accepts 0 and 1; 3 is out of order and discarded
          deliver Receiver "0"
          deliver Receiver "1"
          set expected = 2
          discard Receiver "3"
          send Receiver -> Sender "ACK 0"
          send Receiver -> Sender "ACK 1"
        step ACK 1 arrives: window slides to 2-5, send 4 and 5
          slide SW to=2
          send Sender -> Receiver "4"
          send Sender -> Receiver "5"
        step Timer for frame 2 expires: go back and resend 2-5
          timer Sender "T2" expire
          mark SW[2..5] active
          send Sender -> Receiver "2"
          send Sender -> Receiver "3"
          send Sender -> Receiver "4"
          send Sender -> Receiver "5"
        """,
        """
        title Bubble sort, first pass
        array A = [5, 1, 4, 2]
        var i = 0
        step Compare A[0] and A[1]: 5 > 1, swap
          mark A[0..1] active
          swap A[0] A[1]
        step Compare A[1] and A[2]: 5 > 4, swap
          unmark A[0]
          set i = 1
          swap A[1] A[2]
        step Compare A[2] and A[3]: 5 > 2, swap
          unmark A[1]
          set i = 2
          swap A[2] A[3]
        step 5 is in its final place
          unmark A[2]
          mark A[3] done
          say "After one pass the largest value has bubbled to the end."
        """,
        """
        title Stack vs queue
        stack S = []
        queue Q = []
        row S Q
        step Put in 1, 2, 3
          push S 1
          push S 2
          push S 3
          enqueue Q 1
          enqueue Q 2
          enqueue Q 3
        step Take one out: the stack gives 3 (last in), the queue gives 1 (first in)
          pop S
          dequeue Q
        """,
        """
        title Stop-and-wait vs selective repeat
        scene Stop-and-wait
          lanes A B
          step Send frame 0 and wait
            send A -> B "0" lost
            timer A "T0" start
          step Timeout: resend 0
            timer A "T0" expire
            send A -> B "0"
            deliver B "0"
        scene Selective repeat
          lanes A B
          seq W 0..5 window=3 at=A
          step Send 0, 1, 2
            send A -> B "0" lost
            send A -> B "1"
            send A -> B "2"
            timer A "T0" start
          step B buffers 1 and 2; only 0 is resent after its timer expires
            buffer B "1"
            buffer B "2"
            timer A "T0" expire
            send A -> B "0"
            deliver B "0 1 2"
            slide W to=3
        """,
        """
        title Reverse a linked list
        list L = 1 -> 2 -> 3
        pointer prev
        pointer cur -> L[0]
        step 1 now points back to prev (null); move both pointers forward
          link L[0] -> null
          move prev -> L[0]
          move cur -> L[1]
        step 2 points back to 1
          link L[1] -> L[0]
          move prev -> L[1]
          move cur -> L[2]
        step 3 points back to 2; prev is the new head
          link L[2] -> L[1]
          move prev -> L[2]
          move cur -> null
          mark L[2] done
        """,
        """
        title BST: insert 5, then rotate right at 8
        tree T = (8 (3 1 6) (10 _ 14))
        pointer p -> T[8]
        step 5 < 8: go left
          mark T[8] active
          move p -> T[3]
        step 5 > 3: go right
          unmark T[8]
          mark T[3] active
          move p -> T[6]
        step 5 < 6: becomes the left child of 6
          unmark T[3]
          insert T 5 under 6 left
          move p -> null
        step Rotate right at 8: 3 becomes the root
          rotate T 8 right
        """,
        """
        title Breadth-first search from A
        graph G = A-B, A-C, B-D, C-D, D-E
        queue Q = [A]
        step Visit A, put its neighbors B and C in the queue
          dequeue Q
          mark G[A] done
          set G[A] = "d=0"
          mark G[A-B] active
          mark G[A-C] active
          enqueue Q B
          enqueue Q C
        step Visit B: D is new
          dequeue Q
          mark G[B] done
          set G[B] = "d=1"
          mark G[B-D] active
          enqueue Q D
        step Visit C: D is already queued
          dequeue Q
          mark G[C] done
          set G[C] = "d=1"
          mark G[C-D] muted
        """,
        """
        title Edit distance table: "ab" vs "ac"
        grid D rows=[-, a, b] cols=[-, a, c] = [[0, 1, 2], [1, , ], [2, , ]]
        pointer here -> D[1,1]
        step a = a: copy the diagonal
          mark D[0,0] active
          set D[1,1] = 0
        step a ≠ c: 1 + min of the three neighbors
          unmark D[0,0]
          mark D[0..1,1] active
          move here -> D[1,2]
          set D[1,2] = 1
        step Fill the last row the same way
          unmark D[0..1,1]
          move here -> D[2,2]
          set D[2,1] = 1
          set D[2,2] = 1
          mark D[2,2] done
        """,
        """
        title SDN: the controller programs the switches
        graph Net layout=layers dir=down layers=[[Controller], [S1, S2, S3], [H1, H2, H3]] = Controller-S1, Controller-S2, Controller-S3, S1-S2, S2-S3, S1-S3, S1-H1, S2-H2, S3-H3
        bits Rule width=16 = Match:8, Action:8
        step Southbound: the controller installs a flow rule in every switch
          mark Net[Controller] active
          mark Net[Controller-S1] active
          mark Net[Controller-S2] active
          mark Net[Controller-S3] active
          set Rule[Match] = "dst=H3"
          set Rule[Action] = "out→S3"
        step H1 sends to H3: S1 matches the rule and forwards straight to S3
          unmark Net[Controller-S1]
          unmark Net[Controller-S2]
          unmark Net[Controller-S3]
          mark Net[S1-H1] done
          mark Net[S1-S3] done
          mark Net[S3-H3] done
          mark Rule done
        """,
    ]

    public static let reference: String = """
    # UniReader ```anim blocks — step-by-step animations in Markdown notes

    A fenced code block whose language is `anim` is drawn as a step-by-step animation the reader can play, pause \
    and step through (prev / next / slider). You describe WHAT exists and WHAT HAPPENS in each step; layout, colors \
    and motion are automatic. Never give coordinates or colors.

    ## Shape of a block
    ```
    title <text>                 (optional, first line)
    <element declarations>       (what is on screen at step 0)
    step <caption>               (each step: one caption line, then its actions)
      <action>
      ...
    step <caption>
      ...
    ```
    One statement per line. `#` starts a comment (outside quotes). Indentation is for readability only. \
    Names: letters, digits, `_` or CJK; no spaces. Text with spaces goes in "double quotes". \
    Step 0 is the initial picture (no caption). Keep steps small: one idea per step, 3–12 steps in total.

    ## Elements (declare before the first `step`)
    | declaration | draws |
    |---|---|
    | `lanes A B [C …]` | time-sequence diagram: one vertical line per party, time flows down; messages are slanted arrows. One per scene. |
    | `seq NAME 0..7 window=4 [mod=8] [at=LANE]` | sequence-number strip with a window bracket; numbers outside the window are dimmed. `at=` puts it under a lane's name; `mod=` shows numbers modulo N. |
    | `array NAME = [3, 1, 4]` | a row of cells with indexes below |
    | `stack NAME = [a, b]` | vertical stack, last item on top |
    | `queue NAME = [a, b]` | horizontal queue, front on the left |
    | `var NAME = VALUE` | a small "name = value" box |
    | `text "…"` | a line of explanatory text |
    | `list NAME = a -> b -> c` | linked list; arrows follow each node's next (a null next shows ∅) |
    | `tree NAME [dir=down\\|up\\|right\\|left] = (8 (3 1 6) (10 _ 14))` | tree in bracket form: `(value child child …)`; `_` is an empty child, so `(10 _ 14)` has only a right child. Binary trees: first child = left, second = right. `dir=` is where it grows: `down` (root on top, default), `up` (root at the bottom), `right` (root on the left), `left`. |
    | `btree NAME [order=3] [leaves=linked] = (30 (10\\|20) (40\\|50))` | B-tree / B+ tree: same bracket form as `tree`, with a node's keys joined by `\\|`. A node with n keys has n + 1 children hung between its keys (B-tree), or n children hung under each key (B+ tree as in Chinese textbooks: each branch key is the largest key of its subtree). `order=` only checks key counts (B-tree ≤ m − 1; with `leaves=linked` ≤ m). `leaves=linked` draws arrows between the leaves left to right. Keys are addressed by value: `B[25]` = the 25 nearest the root, `B[25/2]` = the one on level 2 (root = 0, for B+ trees where index keys repeat leaf keys); `B[@25]` = the whole node holding 25; `B[@<30]` / `B[@>30]` = the child left / right of key 30 (an empty node has no key of its own). |
    | `graph NAME [layout=circle\\|layers] [dir=right\\|left\\|down\\|up] [layers=[[A], [B, C], [D]]] = A-B:4, B-C, A->C` | graph: `-` undirected, `->` directed, `:w` weight, a lone `D` adds a node. `layers` puts nodes in breadth-first layers from the first node; `dir=` says where the layers go (`right` = first layer leftmost, the default; `down` = first layer on top, for network structures like SDN: controller / switches / hosts). `layers=[[…], […]]` places every node yourself, one list per layer in order (implies `layout=layers`; nodes listed there but in no edge are added). Edges between non-neighbours of one layer arc around the nodes between them. Long names make pill-shaped nodes. |
    | `grid NAME [rows=[…]] [cols=[…]] = 3x4` or `= [[1, 2], [3, 4]]` | 2-D table (DP tables), optional row / column headers; empty cells allowed (`[1, , 3]`) |
    | `sheet NAME` | a worksheet for hand calculations written row by row (long division, base conversion, binary arithmetic): one character per cell in aligned columns, plus rules, bring-down arrows and row notes (see the sheet actions). Lines `write` / `rule` / `arrow` / `label` / `mark` placed before the first `step` are the starting picture. |
    | `bits NAME [width=32] = 版本:4, 首部长度:4, 总长度:16, 选项:*` | header / format diagram: rows of `width` bits (bit numbers on top, byte offsets on the left), each field a box as wide as its bits; a field spanning whole rows is one tall box (128-bit addresses). `name:N=value` gives a starting value; `name:*` is variable length (dashed) filling the rest of the row, `name:*24` variable but drawn 24 bits wide. Names may contain spaces. Packet headers, instruction formats, page table entries. |
    | `packet NAME [unit=B] = 首部:20, 数据:100` / `packet NAME` | a packet as one horizontal bar of parts (`name:length`; width grows with the length, the length is shown under the part with the unit). `insert` / `remove` animate encapsulation, `group` draws a labeled bracket under parts (TCP segment ⊂ IP datagram ⊂ frame). |
    | `pointer NAME -> TARGET` / `pointer NAME` | a labeled arrow to an array index (may be one past the end), a list node, a tree node, a btree node, a graph node or a grid cell |
    | `row X Y …` | put already declared elements side by side on one row |
    Elements are stacked top to bottom in declaration order.

    ## Actions (inside a step)
    Targets: `A` (whole element), `A[2]` (one cell), `A[1..3]` (a range), a var name, or a message's `as=` name. \
    For a `seq`, indexes are the sequence numbers themselves (`SW[2..5]`). Lists use positions (`L[0]`); trees use node \
    VALUES (`T[8]`, first match); graphs use node names and edges (`G[A]`, `G[A-B]`, `G[A->B]`); grids and sheets use \
    `D[row,col]` and ranges like `D[0..2,1]` (0-based). `bits` fields go by name (`H[总长度]`; a name with spaces only by number) or by number (`H[3]`, `H[6..11]`, 0-based); \
    `packet` parts by position (`P[0]`, `P[1..3]`).
    | action | effect |
    |---|---|
    | `mark TARGET STATE` | color state, kept until changed: `normal`, `active` (blue, "looking at this"), `done` (green), `wrong` (red), `muted` (gray), `new` (orange) |
    | `unmark TARGET` | back to normal |
    | `set TARGET = VALUE` | change a var or array cell |
    | `swap A[i] A[j]` | exchange two cells (animated as the values trading places) |
    | `push S v` / `pop S` | stack |
    | `enqueue Q v` / `dequeue Q` | queue (new cells are orange for one step) |
    | `say "…"` | a highlighted remark shown only during this step |
    | `insert L 2 x` / `remove L 2` | list: insert at / remove the node at position 2 (links are kept consistent) |
    | `link L[2] -> L[0]` / `link L[2] -> null` | list: change where a node's next points (reversal, cycles) |
    | `insert T 5 under 6 left\\|right` / `insert T 5` | tree: add a child (without a side: append as the last child; without `under`: the root of an empty tree) |
    | `remove T 14` | tree: remove that node and its subtree |
    | `rotate T 8 left\\|right` | binary tree rotation at node 8 (the animation shows nodes moving to their new places) |
    | `swap T[8] T[3]` | tree: exchange two node values (heaps; BST deletion swaps a node with its successor) |
    | `splice T 8` | tree: remove only node 8 (at most one child), its child takes its place (BST deletion) |
    | `label T[8] "-1"` | tree: a small note at the node's top right (balance factor, height); `""` clears it |
    | `color T[8] red\\|black\\|none` | tree: red-black node color (solid fill, white text); `mark` still works and draws a thick ring |
    | `set G[A] = "d=3"` / `set G[A-B] = 7` | graph: a small label under a node / an edge weight |
    | `insert B 25` / `insert B 25 into 20` / `remove B 25` | btree: the first key of an empty tree / put 25 in order into the node holding 20 (`into <30` for an empty node) / take a key out of its node (an emptied node stays, drawn dashed, until a merge or borrow fixes it) |
    | `split B 20 at 30` / `split B 20 at 30 copy` | btree: split the node holding 20 at its key 30 — keys left of 30 stay, keys right of it form a new right sibling, 30 moves up into the parent (no parent: a new root). `copy` = the B+ way: 30 stays as the left half's last key and a copy goes up (a new root gets both halves' largest keys) |
    | `merge B 20 40` | btree: merge the node holding 20 with its right sibling holding 40; the parent key between them comes down (B+ parent: the left node's index is dropped). A root left with one child is replaced by it |
    | `borrow B 20 left\\|right` | btree: the node holding 20 borrows through the parent: the parent key comes down, the sibling's nearest key goes up (with the sibling's nearest subtree, for branch nodes) |
    | `mark B[25] active` / `mark B[@25] wrong` / `label B[@25] "…"` / `set B[25] = 26` / `swap B[25] B[24]` | btree: color one key / a whole node, a note at a node's top right, change a key, exchange two keys (they fly) |
    | `set D[1,2] = 5` | grid cell (a range fills every cell in it) |
    | `write S[2,5] "1101"` | sheet: write characters from row 2, column 5 rightwards (0-based; a space leaves that cell alone) |
    | `rule S[2,5..8]` / `rule S[1,5..13] above` | sheet: a line under (or above) those columns of a row — the subtraction line, or the division bar |
    | `arrow S[1..3,9]` | sheet: a dashed arrow down column 9 from row 1 to row 3 (bringing a digit down) |
    | `label S[0] "← quotient"` | sheet: a note after the end of a row; bits: a note after row 0 (the raw bytes, say `"45 00 00 3C"`) |
    | `set H[总长度] = 60` / `mark H[6..11] active` | bits: show a value in a field (name above, value below) / color fields |
    | `insert P 0 "TCP首部:20"` / `remove P 0` / `set P[1] = "数据:1480"` | packet: add a part at a position / take one out / change one (a bracket whose end part is removed disappears) |
    | `group P[1..3] "IP 数据报 140 B"` | packet: a labeled bracket under parts 1–3 (nested brackets stack downward) |
    | `move p -> A[3]` / `move p -> null` | move a pointer (it slides); `mark p wrong` recolors it |
    | `send A -> B "label" [as=NAME] [lost] [state=STATE] [arrive=next]` | a message from lane A to B. Several sends in one step leave one after another (pipelining). `lost` = crosses out half way. `arrive=next` = still in flight at the end of this step, arrives in the next. |
    | `slide SEQ to=N` / `slide SEQ by=N` | move the window |
    | `timer LANE "T0" start\\|stop\\|expire` | a timer bar beside the lane; `expire` draws a timeout |
    | `deliver LANE "label"` / `discard LANE "label"` / `buffer LANE "label"` | receiver-side event beside the lane (green ✓ / red ✕ / orange ▣) |
    | `note LANE "label" [state=STATE]` | any other remark beside a lane |
    Timing in a diagram: everything on one lane happens in order; an event on a lane in the same step as an incoming \
    message happens after that message arrives. So write events in the order they happen and the picture follows.

    ## Comparing: several scenes in one block
    ```
    title …
    scene <name>
      <elements>
      step …
    scene <name>
      …
    ```
    Scenes share one set of playback controls and advance together by step number; a scene with fewer steps stays on \
    its last step. Side by side when wide enough, otherwise stacked. Make step N of every scene describe the same moment.

    ## Kits: one line, steps worked out for you
    `kit NAME options…` expands into a whole scene (elements and every step) computed by the algorithm itself, so the \
    result is always correct. Prefer a kit whenever the user's question matches one; write steps by hand only for \
    things no kit covers. A kit gives the block a title if it has none; inside `scene` it fills that scene (compare \
    protocols by putting one kit in each scene). Captions follow the system language; add `lang=zh` or `lang=en` to choose.
    | kit | options | shows |
    |---|---|---|
    | `stopwait` / `gbn` / `sr` | `frames=6` `window=4` `lose=2,5` (first transmission of those frames is lost) `loseack=3` (first ACK for 3 is lost) `timeout=2` (rounds) `mod=8` | stop-and-wait, go-back-N, selective repeat on a time-sequence diagram with sender / receiver windows, timers, retransmissions |
    | `bubble` / `selection` / `insertion` / `quick` | `A=[5, 1, 4, 2]` (2–8 values; numbers compare as numbers) | every comparison and swap with pointers; quicksort uses the last element as pivot |
    | `crc` | `data=101001 gen=1101` | the textbook long division (a sheet): quotient on top, one XOR per step with its line, digits brought down, the remainder as FCS |
    | `preorder` / `inorder` / `postorder` / `levelorder` | `T=(8 (3 1 6) (10 _ 14))` (distinct values) | the visiting order on the tree and the output sequence |
    | `bfs` / `dfs` | `G="A-B, A-C, B-D"` `from=A` | queue / stack, discovered edges, visiting order (neighbors in the order the edges are written) |
    | `dijkstra` | `G="A-B:4, A-C:2, C-B:1"` `from=A` (weights ≥ 0) | distances under each node, relaxations, the shortest-path tree |
    | `page` | `alg=fifo\\|lru\\|opt\\|clock` `refs=7,0,1,2,0,3` (≤ 20) `frames=3` | OS page replacement: the textbook table (accesses × frames, faults marked √), why each page is evicted, the fault rate |
    | `disk` | `alg=fcfs\\|sstf\\|scan\\|cscan\\|look\\|clook` `start=100` `requests=55,58,39` `dir=up\\|down` `max=199` | OS disk scheduling: the head moving over the sorted tracks, total and average seek length (C-SCAN / C-LOOK count the return jump) |
    | `cache` | `map=direct\\|full\\|set` `lines=8` `ways=2` `blocks=0,4,8,0` `replace=lru\\|fifo` | cache mapping: line / set index (b mod …), tag, hit or miss, which block is replaced, the hit rate |
    | `base` | `n=156` `to=2` (2–16) | base conversion by repeated division (a sheet), remainders read bottom to top |
    | `mul` | `method=orig\\|booth` `x=-0.1101` `y=0.1011` (binary fractions, or binary integers like `x=-1101 y=1011` — both the same kind; ≤ 8 bits) | fixed-point multiplication as the textbook table (a sheet; integers write the sign bits with a comma, `11,0011`): sign-magnitude one-bit multiplication, or Booth (two's complement, double sign bits, extra bit, n+1 additions and n shifts) |
    | `div` | `method=restore\\|nonrestore\\|comp` `x=0.1011` `y=0.1101` (\\|x\\| < \\|y\\|; restore ≤ 6 bits, others ≤ 8) | fixed-point division as the textbook table: sign-magnitude restoring, sign-magnitude non-restoring (add/subtract alternately), two's-complement non-restoring with the last bit set to 1; quotient and remainder × 2⁻ⁿ |
    | `kmp` | `P=ababaa` `nextval=yes\\|no` | KMP next / nextval arrays (1-based, as in most Chinese textbooks), every i / j move explained |
    | `hash` | `keys=19,14,23` `size=13` `p=13` `probe=linear\\|quadratic` | hash table with open addressing: collisions, probe counts, successful ASL |
    | `heap` | `A=[53, 17, 78, 9]` (distinct, ≤ 15) `type=max\\|min` `sort=no\\|yes` | building a heap by sifting down (tree and array together), optionally heap sort |
    | `bst` | `insert=[50, 30, 70]` `delete=[…]` `init=[…]` (whole numbers, distinct, ≤ 15 in the tree) `replace=succ\\|pred` | binary search tree: every comparison on the way down, then the three deletion cases (leaf / one child / two children replaced by the in-order successor or predecessor) |
    | `avl` | same options as `bst` | AVL tree with each node's balance factor at its top right: after an insert or delete the factors are updated bottom-up, the minimal unbalanced subtree is found, the case (LL / RR / LR / RL) is explained with pointers A / B / C, each rotation is its own step (the subtree that changes parent is highlighted), then the new factors and subtree height; deletions keep checking upward |
    | `rbt` | `insert=[10, 20, 30]` `init=[…]` | red-black tree insertion: new node red; parent black → done; uncle red → recolor and move up; uncle black → LL / RR / LR / RL rotations, then recolor (pointers z / p / u / g) |
    | `btree` | `order=3` (3–7) `insert=[…]` `delete=[…]` `search=[…]` `init=[…]` (whole numbers, distinct, ≤ 30 in the tree) `replace=pred\\|succ` | m-order B-tree: search level by level (which subtree and why); insert into a leaf, split at key ⌈m/2⌉ when a node passes m − 1 keys, splits carried up to a new root; delete: a key in a branch node is swapped with its predecessor (or successor), then a leaf short of ⌈m/2⌉ − 1 keys borrows from a sibling (right first) or merges with one, carried up until the root may disappear |
    | `bplus` | `order=3` (3–7) `insert=[…]` `search=[…]` `init=[…]` | m-order B+ tree as Chinese textbooks define it (n keys, n children, each branch key = its subtree's largest, linked leaves): insert (index keys updated when a new largest key arrives, a node passing m keys splits into ⌈(m+1)/2⌉ + rest, carried up); search both from the root (always down to a leaf) and sequentially along the leaf chain |
    | `bsearch` | `A=[7, 10, 13]` (sorted) `key=13` | binary search with low / high / mid pointers |
    | `tcp` | `ssthresh=16` `rounds=20` `timeout=12` `dup=17` | TCP congestion control: cwnd per round (slow start / congestion avoidance colors), timeout and 3-duplicate-ACK reactions |
    | `header` | `proto=ipv4\\|ipv6\\|tcp\\|udp` `hex="45 00 00 3c …"` (optional) | header format field by field (a `bits` diagram) with what each field means; with `hex=` every field is decoded from the bytes (lengths × 4, flags DF / MF, offset × 8, protocol / port names, dotted and compressed IPv6 addresses) and the IPv4 header checksum is verified |
    | `encap` | `data=100` `transport=tcp\\|udp` `net=ipv4\\|ipv6` `mode=both\\|encap` | layer-by-layer encapsulation (a `packet`): data → segment → IP datagram → Ethernet frame (padding to 64 bytes when short) → preamble, with brackets for each layer's unit; then decapsulation at the receiver |
    | `ipclass` | — | IPv4 address classes A–E as format diagrams, one class per step (leading bits, first-byte range, default mask, number of networks and hosts), then special and private addresses |
    | `ipaddr` | `ip=172.16.37.200/20` (or `ip=… mask=255.255.240.0`, or a plain `ip=` to go by its class) | one address worked as the textbook does: bytes to binary, the class from the leading bits, the mask, AND → network address, host bits all 1 → broadcast, usable hosts 2ʰ − 2 and their range |
    | `supernet` | `nets=172.18.129.0/24,172.18.130.0/24,…` (2–8) | route aggregation: the networks in binary, the common prefix bit by bit, the aggregate /n and how many extra addresses it covers |
    | `subnet` | `net=192.168.1.0/24` and `n=4` (subnets) or `hosts=50` (per subnet) | subnetting: how many bits to borrow, the new prefix and mask, every subnet's network, host range and broadcast (≤ 16 subnets) |
    | `lpm` | `dst=192.168.1.37` `routes="192.168.1.0/24 R1, 192.168.1.32/27 R2, 0.0.0.0/0 R3"` (≤ 8) | longest prefix match: each route's prefix against the destination bit by bit, the longest match and its next hop (or drop) |
    | `frag` | `total=4000` (or `data=3980`) `mtu=1500` `header=20` `df=0\\|1` `id=…` | IP fragmentation: data per fragment (multiple of 8), each fragment's total length / MF / offset in a table, the datagram split into fragments with their own headers; `df=1` shows the drop + ICMP |
    ```
    title Frame 2 lost: three protocols
    scene Stop-and-wait
      kit stopwait frames=3 lose=2
    scene Go-back-N
      kit gbn frames=6 window=3 lose=2
    scene Selective repeat
      kit sr frames=6 window=3 lose=2
    ```
    render_anim on a block with kits also returns the expanded text, which you can paste and edit if the user wants \
    something the kit does not do.

    ## Checking
    Call render_anim with the text before writing it into a note: it lists errors by line and returns an image \
    (one step, or a contact sheet of all steps). Fix every error — a line with an error is skipped.

    ## Examples
    \(examples.map { "```anim\n\($0)\n```" }.joined(separator: "\n\n"))
    """
}
