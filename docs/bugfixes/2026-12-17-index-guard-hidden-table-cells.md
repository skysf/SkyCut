# 2026-12-17 The index guard counted links GitHub drops from table cells, and lists emptied to a heading

## Symptom

Codex reviewed PR #616 (AGENTS.md slimmed into a short index; report `CXSLIM1`) and found five inputs that
`checks/docs-index-drift.sh` passed although a reader would lose an index or a list:

1. A row of three cells under the two-cell header of AGENTS.md 「Where to look」, such as
   `| Plans | decisions | [Plans](docs/plans/INDEX.md) |`. GitHub's renderer drops the third cell and the link with it, so the
   plans index is unreachable from AGENTS.md. A pipe inside a link label in a folder `INDEX.md` table does the same.
2. `docs/bugfixes/TEMPLATE.md` listed again as an entry of AGENTS.md's 「根目录文档」, and both root docs' entries removed
   from AGENTS.md: both passed.
3. `docs/must-read.md` or `docs/testing/checks.md` cut down to its heading, or the must-read table to its intro and header:
   both passed.
4. In an index, a table's delimiter row didn't count toward the five lines besides entries.
5. An emptied scenario file left the self-test above its floor of 100, so a whole group could vanish unnoticed.

Running the stricter table rule on the real files found one live case of (1)'s kind. The must-read table's
linkage row had had a single cell since 2026-11-17 (commit `d8e27e2b`): its first cell, the search words
`TimelineLinkage`, `TimelineLinkageLanding`, `perform(deletesContent:)`, `host`, `LinkageCueFollow`, was lost in an edit.
GitHub padded the row with an empty cell, so nothing looked broken, and a search for those names found no row.

## Root cause

- The guard reads a line as text, and the renderer reads a table as cells. GitHub splits every row at each pipe first, inline
  code and link labels included. It keeps as many cells as the header has, drops the extra ones and pads short rows. The
  guard checked a table's shape only in index sections. Tables in free sections and in the must-read table, the two that
  route readers, had no shape rules at all. And a link's label was never checked for a pipe.
- Entries were kept in two registries, one for the case index and one for the other indexes, so a doc listed in both
  went unseen. AGENTS.md's index section accepted any path, and the inventory loop skipped files outside `docs/`, so the
  root docs were never required.
- The scan required links only in AGENTS.md and the case index. The two lists moved out of AGENTS.md got no such floor.
- In the separator's case, the counting code simply forgot that line: it came from the guard of 2026-11-13, and this PR
  applied it to every folder index. The self-test's only floor was its total.

## Fix

In PR #616's fix round:

- `checks/docs-index-drift/lines.sh` gives every table in every index file the same shape:
  - the delimiter row has as many cells as the header;
  - every row has exactly as many cells and ends in a pipe;
  - no pipe sits inside inline code in a row, and none in a link's label or target (`[cell_link]`);
  - the rows are followed by a blank line or a heading.

  In an index, the delimiter row now counts as one of the five non-entry lines. Each `FREE_FILES` index reports its table
  rows with a link and its check lines.
- `judge.sh` keeps one registry for every kind of index (`[dup_entry]`). AGENTS.md's index sections may list only the
  root's files (`[root_only]`), and every root file but AGENTS.md must be listed there.
- `docs-index-drift.sh` requires each `FREE_FILES` index to hold its list (`config.sh`: rows for the must-read table, checks
  for the check list; `[empty_list]`).
- `self-test.sh` fails when a scenario group runs no scenario.
- `docs/must-read.md`: the linkage row's first cell is back, as it read before 2026-11-17.

## Verification

- `checks/docs-index-drift.sh --self-test` runs 262 scenarios (238 before), every one of Codex's inputs among them.
- Reverse verification: each of the 13 new checks was removed from a copy of the guard, the self-test went red on its
  scenarios, and the rule was restored. The counts per rule are in the docs-index-drift entry of
  [检查细目](../testing/check-catalog.md).
- With the group check taken out, an emptied `scenarios-order.sh` left a green self-test; with it, red.
- On a copy of the real tree with the linkage row's old text, the guard says `[table_row] docs/must-read.md 第 21 行`.
  With the row restored, it is green.

## Lessons

- A guard that reads Markdown line by line has to model the renderer's own first step. For tables, that step is the cell
  split, which comes before any inline parsing. The long-term rule is in
  [文档索引怎么写](../architecture/doc-indexes.md) section 6, "Every table, in any index file".
- When a list moves out of a guarded file, its floor moves with it. A heading or an intro alone passes every shape rule.
- Uniqueness needs one registry across every kind of file that can list a doc.
