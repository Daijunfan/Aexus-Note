# MarginNote 精读论文样本：Cognitive Knowledge Graphs & Spaced Retrieval

## 1. 引言 (Introduction)

Modern knowledge tools fail when note-taking, document annotation, and structural diagramming live in isolated silos. By unifying spatial outlines with {{c1::FSRS-4.5::adaptive spaced repetition algorithm}} scheduling, learners retain conceptual hierarchies long after finishing a reading pass.

## 2. 跨进程一致性模型 (Cross-Process Consistency)

When external CLI workflows mutate records concurrently with a native desktop workspace, {{c2::SQLite WAL mode::write-ahead logging}} allows readers and writers to proceed without exclusive full-file locks while `PRAGMA data_version` signals stale snapshots cleanly.

### 2.1 关键设计原则

1. **Non-Overlapping Inspection**: Card inspectors must dock in split or sheet layouts without covering primary reader/board controls.
2. **Minimum Pane Legibility**: Any split pane below {{c3::280pt::minimum readable pane width}} automatically switches to stacked or tabbed presentation.
3. **Symmetrical Backlinks**: Every excerpt maintains bidirectional links to synthesized notes and visual mind maps.
