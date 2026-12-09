"""Build the 15-slide A/B/C defense deck from the original A/B deck.

Run from the repository root:
    python slides/build_deck.py

The script edits a copy, preserves the existing design, adds the Component C
results slide, updates all "A & B" references, and writes
slides/Component_A_B_C_Defense.pptx. Export the PDF with PowerPoint afterwards.
"""
from pathlib import Path

from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.util import Inches, Pt

HERE = Path(__file__).resolve().parent
SRC = HERE / "archive" / "Component_A_B_Defense.pptx"
OUT = HERE / "Component_A_B_C_Defense.pptx"

TEAL = RGBColor(0x00, 0x89, 0x7B)
NAVY = RGBColor(0x0B, 0x1F, 0x33)
GREY = RGBColor(0x5D, 0x6B, 0x7A)
WHITE = RGBColor(0xFF, 0xFF, 0xFF)
BLUE = RGBColor(0xE8, 0xF0, 0xFB)
MINT = RGBColor(0xE5, 0xF4, 0xF1)
PEACH = RGBColor(0xFD, 0xF0, 0xE2)
PALE = RGBColor(0xF4, 0xF7, 0xFA)
BODY = RGBColor(0x17, 0x21, 0x2B)


def replace(shape, old, new):
    for p in shape.text_frame.paragraphs:
        for r in p.runs:
            if old in r.text:
                r.text = r.text.replace(old, new)


def replace_on_slide(slide, old, new):
    hits = 0
    for sh in slide.shapes:
        if sh.has_text_frame:
            before = sh.text_frame.text
            replace(sh, old, new)
            if sh.text_frame.text != before:
                hits += 1
    return hits


def add_text(slide, left, top, width, height, text, size, bold=False,
             color=BODY, align=PP_ALIGN.LEFT, font="Calibri", anchor=MSO_ANCHOR.TOP,
             space_after=0):
    tb = slide.shapes.add_textbox(Inches(left), Inches(top), Inches(width), Inches(height))
    tf = tb.text_frame
    tf.word_wrap = True
    tf.vertical_anchor = anchor
    tf.margin_left = Inches(0.02)
    tf.margin_right = Inches(0.02)
    tf.margin_top = Inches(0.01)
    tf.margin_bottom = Inches(0.01)
    p = tf.paragraphs[0]
    p.alignment = align
    p.space_after = Pt(space_after)
    r = p.add_run()
    r.text = text
    r.font.name = font
    r.font.size = Pt(size)
    r.font.bold = bold
    r.font.color.rgb = color
    return tb


def add_card(slide, left, top, width, height, fill, header, lines,
             header_color=TEAL, body_size=10.5):
    shape = slide.shapes.add_shape(
        MSO_SHAPE.ROUNDED_RECTANGLE, Inches(left), Inches(top), Inches(width), Inches(height)
    )
    shape.fill.solid()
    shape.fill.fore_color.rgb = fill
    shape.line.color.rgb = fill
    tf = shape.text_frame
    tf.word_wrap = True
    tf.vertical_anchor = MSO_ANCHOR.TOP
    tf.margin_left = Inches(0.16)
    tf.margin_right = Inches(0.14)
    tf.margin_top = Inches(0.10)
    tf.margin_bottom = Inches(0.06)

    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.LEFT
    p.space_after = Pt(5)
    r = p.add_run()
    r.text = header
    r.font.name = "Calibri"
    r.font.size = Pt(13.5)
    r.font.bold = True
    r.font.color.rgb = header_color

    for line in lines:
        p = tf.add_paragraph()
        p.alignment = PP_ALIGN.LEFT
        p.space_after = Pt(2.5)
        r = p.add_run()
        r.text = line
        r.font.name = "Calibri"
        r.font.size = Pt(body_size)
        r.font.color.rgb = BODY
    return shape


def add_existing_header(slide, label, title, page):
    # teal top bar
    bar = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, Inches(13.33), Inches(0.08))
    bar.fill.solid()
    bar.fill.fore_color.rgb = TEAL
    bar.line.fill.background()

    add_text(slide, 0.65, 0.30, 12.0, 0.30, label, 11, bold=True, color=TEAL)
    add_text(slide, 0.65, 0.64, 12.0, 0.62, title, 29, bold=True, color=NAVY)
    add_text(slide, 0.65, 7.13, 10.5, 0.22,
             "UEF11 · Polyglot Persistence Capstone · Components A · B · C",
             9, color=GREY)
    add_text(slide, 12.10, 7.10, 0.55, 0.25, str(page), 10, color=GREY,
             align=PP_ALIGN.RIGHT)


def add_results_table(slide):
    rows, cols = 4, 4
    left, top, width, height = 0.65, 1.42, 12.05, 2.30
    table_shape = slide.shapes.add_table(rows, cols, Inches(left), Inches(top),
                                         Inches(width), Inches(height))
    table = table_shape.table
    table.columns[0].width = Inches(4.35)
    table.columns[1].width = Inches(2.55)
    table.columns[2].width = Inches(2.55)
    table.columns[3].width = Inches(2.60)

    data = [
        ["Workload (same SQL before/after)", "Before", "After", "Result"],
        ["Q1 · section roster (offering + status)", "20.34 ms · Seq Scan",
         "0.26 ms · Index Scan", "77.6× faster"],
        ["Q2 · failing grades, SPRING 2026", "48.16 ms · Seq Scan",
         "25.09 ms · Bitmap Heap", "1.92× faster"],
        ["Q3 · catalogue tag search", "0.17 ms · Seq Scan",
         "0.07 ms · Seq Scan*", "no change at 120 rows"],
    ]
    for ri, row in enumerate(data):
        table.rows[ri].height = Inches(0.50)
        for ci, text in enumerate(row):
            cell = table.cell(ri, ci)
            cell.margin_left = Inches(0.08)
            cell.margin_right = Inches(0.06)
            cell.margin_top = Inches(0.02)
            cell.margin_bottom = Inches(0.02)
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            cell.fill.solid()
            if ri == 0:
                cell.fill.fore_color.rgb = TEAL
            else:
                cell.fill.fore_color.rgb = PALE if ri % 2 else WHITE
            tf = cell.text_frame
            tf.word_wrap = True
            p = tf.paragraphs[0]
            p.alignment = PP_ALIGN.LEFT
            r = p.add_run()
            r.text = text
            r.font.name = "Calibri"
            r.font.size = Pt(11)
            r.font.bold = (ri == 0) or (ci == 3 and ri > 0)
            r.font.color.rgb = WHITE if ri == 0 else (TEAL if ci == 3 else BODY)


def add_component_c_slide(prs):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    add_existing_header(
        slide,
        "COMPONENT C · PERFORMANCE & TUNING",
        "Decision #3 — indexes that pay for themselves",
        14,
    )
    add_results_table(slide)

    add_card(slide, 0.65, 3.92, 5.85, 1.55, BLUE,
             "THREE INDEXES · 1,840 kB",
             ["btree (offering_id, status)  ·  1,176 kB",
              "partial btree (grade) WHERE grade < 10  ·  648 kB",
              "GIN (tags)  ·  16 kB"])

    add_card(slide, 6.80, 3.92, 5.90, 1.55, PEACH,
             "THE TRADE-OFF",
             ["+22.36 ms per 5,000 inserts  =  +4.47 µs/enrolment (+43%)",
              "1.8 MB storage, maintained on every write",
              "Accepted: Q1 is a hot roster path, Q2 a repeated report"])

    banner = slide.shapes.add_shape(
        MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.65), Inches(5.72),
        Inches(12.05), Inches(1.02)
    )
    banner.fill.solid()
    banner.fill.fore_color.rgb = NAVY
    banner.line.fill.background()
    tf = banner.text_frame
    tf.word_wrap = True
    tf.margin_left = Inches(0.18)
    tf.margin_right = Inches(0.18)
    tf.margin_top = Inches(0.09)
    tf.margin_bottom = Inches(0.06)
    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.LEFT
    p.space_after = Pt(2)
    r = p.add_run()
    r.text = "* GIN is the right index for array containment, but at 120 courses PostgreSQL keeps the seq scan."
    r.font.name = "Calibri"
    r.font.size = Pt(11)
    r.font.color.rgb = WHITE
    p = tf.add_paragraph()
    p.alignment = PP_ALIGN.LEFT
    r = p.add_run()
    r.text = "Measured with EXPLAIN (ANALYZE, BUFFERS) on a clean rebuild; forced GIN path 0.084 ms proves the index. Reported honestly, not hidden."
    r.font.name = "Calibri"
    r.font.size = Pt(11)
    r.font.color.rgb = WHITE

    slide.notes_slide.notes_text_frame.text = (
        "Component C tunes the same PostgreSQL database, not a new engine. "
        "On 162,871 enrolments, the roster query falls from 20.34 ms to 0.26 ms "
        "(77.6x) with a composite B-tree, and the failing-grade report falls from "
        "48.16 ms to 25.09 ms with a partial B-tree. The GIN index is correct for "
        "tags, but on a 120-row catalogue the planner rightly keeps the sequential "
        "scan; the forced GIN path proves it works. The trade-off is measured: "
        "+4.47 microseconds per enrolment and 1.8 MB of storage. Do not claim a "
        "GIN speed-up that the planner did not choose."
    )
    return slide


def main():
    prs = Presentation(SRC)

    # ---------------------------------------------------------------- slide 1
    s = prs.slides[0]
    replace_on_slide(s, "University Records — Components A & B",
                     "University Records — Components A, B & C")
    replace_on_slide(s, "PostgreSQL object-relational core  +  Neo4j prerequisite graph",
                     "PostgreSQL object-relational core  +  Neo4j graph  +  tuning study")
    replace_on_slide(s, "One domain · two engines · verified on the standard Docker lab",
                     "One domain · two engines · three components · verified on the standard Docker lab")
    s.notes_slide.notes_text_frame.text = (
        "Open with the one-sentence story: one university domain, two engines, "
        "three components. A is the system of record; B is the graph read model "
        "for curriculum reachability; C measures and tunes A. Everything in this "
        "deck was executed on the standard course lab."
    )

    # ---------------------------------------------------------------- slide 2
    s = prs.slides[1]
    replace_on_slide(s, "One domain. Two workloads. One system.",
                     "One domain. Three components. One system.")
    replace_on_slide(s, "RECORD KEEPING — PostgreSQL (A)",
                     "RECORD KEEPING — PostgreSQL (A & C)")
    replace_on_slide(s, "~163k enrolments in the verified build",
                     "~163k enrolments, measured and tuned in C")
    replace_on_slide(
        s,
        "Source of truth: A     |     Traversal engine: B     |     Same course codes, students, grades and thresholds",
        "Source of truth: A     |     Traversal engine: B     |     Tuning study: C",
    )
    s.notes_slide.notes_text_frame.text = (
        "Do not present A, B and C as three projects. They are one system about "
        "students, programs, courses and grades. PostgreSQL owns facts, invariants "
        "and tuning; Neo4j serves variable-length curriculum questions. B is fed "
        "one-way from A; C only measures and indexes A."
    )

    # ---------------------------------------------------------------- slide 4
    replace_on_slide(prs.slides[3], "163,249 verified", "162,871 verified")
    # ---------------------------------------------------------------- slide 8
    replace_on_slide(prs.slides[7], "163,249 enrolments", "162,871 enrolments")

    # ------------------------------------------------- new slide 14 (C study)
    c_slide = add_component_c_slide(prs)

    # `add_slide` appends; move the C slide before the conclusion so the story
    # ends with the review/limits slide.
    sld_id_list = prs.slides._sldIdLst
    c_id = list(sld_id_list)[-1]
    sld_id_list.remove(c_id)
    sld_id_list.insert(13, c_id)

    # Conclusion is now slide 15; update its page number and status lines.
    conclusion = prs.slides[14]
    replace_on_slide(conclusion,
                     "UEF11 · Polyglot Persistence Capstone · Components A · B · C",
                     "UEF11 · Polyglot Persistence Capstone · Components A · B · C")
    replace_on_slide(conclusion, "14", "15")
    replace_on_slide(conclusion,
                     "Cross-engine data and answer compatibility",
                     "Cross-engine compatibility + 77.6× roster speed-up")
    replace_on_slide(conclusion,
                     "Component C: EXPLAIN ANALYZE + B-tree/GIN before/after study",
                     "C complete: 77.6× roster, 1.92× failing grades, 1.8 MB indexes")
    replace_on_slide(conclusion,
                     "Written report and final end-to-end defense rehearsal",
                     "Written report complete; final end-to-end defense rehearsal remains")
    replace_on_slide(conclusion,
                     "Optional: Citus distribution bonus",
                     "Citus bonus: pruning win; tuned single-node still wins")
    conclusion.notes_slide.notes_text_frame.text = (
        "Close on judgement, not tool count. The strongest decisions are the "
        "concurrency-safe operation, the engine-enforced security model, the native "
        "graph model backed by cross-engine checks, and the measured C trade-off. "
        "The optional Citus bonus is measured too: per-shard pruning beat an "
        "un-indexed single-node scan (5.15x), but cross-shard work was only parity "
        "and the tuned single node remained faster. Be honest about limitations: B "
        "is eventually consistent, Citus uses PG17 in an isolated profile, and the "
        "GIN index is not chosen at the current catalogue size. The report is "
        "complete; the remaining work is the live rehearsal."
    )

    # ---------------------------------------------- footers on every slide
    for slide in prs.slides:
        replace_on_slide(slide, "Components A & B", "Components A · B · C")

    prs.save(OUT)
    print(f"wrote {OUT} ({len(prs.slides)} slides)")


if __name__ == "__main__":
    main()
