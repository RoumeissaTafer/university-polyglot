"""Build report/PROJECT_REPORT.docx from PROJECT_REPORT.md.

This is a build-time helper, not part of the database runtime. It handles the
small Markdown subset used by the report: headings, paragraphs, bullet and
numbered lists, pipe tables, fenced code, and images.

Usage (from the repository root):
    python report/build_report.py
Then export to PDF with report/export_report_pdf.ps1.
"""
import re
from pathlib import Path

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor

HERE = Path(__file__).resolve().parent
MD = HERE / "PROJECT_REPORT.md"
OUT = HERE / "PROJECT_REPORT.docx"

TEAL = RGBColor(0x00, 0x89, 0x7B)
NAVY = RGBColor(0x0B, 0x1F, 0x33)
GREY = RGBColor(0x44, 0x54, 0x6A)
WHITE = RGBColor(0xFF, 0xFF, 0xFF)


def shade(element, hex_fill):
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    element.get_or_add_pPr().append(shd)


def cell_shade(cell, hex_fill):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    tc_pr.append(shd)


def add_field(paragraph, instr):
    run = paragraph.add_run()
    fld_begin = OxmlElement("w:fldChar")
    fld_begin.set(qn("w:fldCharType"), "begin")
    instr_el = OxmlElement("w:instrText")
    instr_el.set(qn("xml:space"), "preserve")
    instr_el.text = instr
    fld_sep = OxmlElement("w:fldChar")
    fld_sep.set(qn("w:fldCharType"), "separate")
    fld_text = OxmlElement("w:t")
    fld_text.text = "1"
    fld_end = OxmlElement("w:fldChar")
    fld_end.set(qn("w:fldCharType"), "end")
    run._r.append(fld_begin)
    run._r.append(instr_el)
    run._r.append(fld_sep)
    run._r.append(fld_text)
    run._r.append(fld_end)


def set_repeat_table_header(row):
    tr_pr = row._tr.get_or_add_trPr()
    tbl_header = OxmlElement("w:tblHeader")
    tbl_header.set(qn("w:val"), "true")
    tr_pr.append(tbl_header)


def inline_runs(paragraph, text, base_size=None, base_color=None, bold=False):
    """Render **bold**, *italic* and `code` inline."""
    token_re = re.compile(r"(\*\*.+?\*\*|\*[^*]+?\*|`[^`]+?`)")
    parts = token_re.split(text)
    for part in parts:
        if not part:
            continue
        if part.startswith("**") and part.endswith("**") and len(part) > 4:
            run = paragraph.add_run(part[2:-2])
            run.bold = True
        elif part.startswith("*") and part.endswith("*") and len(part) > 2:
            run = paragraph.add_run(part[1:-1])
            run.italic = True
        elif part.startswith("`") and part.endswith("`") and len(part) > 2:
            run = paragraph.add_run(part[1:-1])
            run.font.name = "Consolas"
            run.font.size = Pt((base_size or 10.5) - 1.0)
            run.font.color.rgb = NAVY
            if bold:
                run.bold = True
            continue
        else:
            run = paragraph.add_run(part)
            if bold:
                run.bold = True
        if base_size:
            run.font.size = Pt(base_size)
        if base_color:
            run.font.color.rgb = base_color


def add_code_block(doc, lines):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(3)
    p.paragraph_format.space_after = Pt(6)
    p.paragraph_format.left_indent = Cm(0.25)
    p.paragraph_format.right_indent = Cm(0.25)
    p.paragraph_format.line_spacing = 1.0
    shade(p._p, "F4F7FA")
    for i, line in enumerate(lines):
        run = p.add_run(line)
        run.font.name = "Consolas"
        run.font.size = Pt(8.2)
        run.font.color.rgb = NAVY
        if i < len(lines) - 1:
            run.add_break()
    p_border = OxmlElement("w:pBdr")
    for side in ("top", "left", "bottom", "right"):
        el = OxmlElement(f"w:{side}")
        el.set(qn("w:val"), "single")
        el.set(qn("w:sz"), "4")
        el.set(qn("w:color"), "D9E2EC")
        p_border.append(el)
    p._p.get_or_add_pPr().append(p_border)


def add_md_table(doc, header, rows):
    ncols = len(header)
    table = doc.add_table(rows=1, cols=ncols)
    table.style = "Table Grid"
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    table.autofit = True
    hdr = table.rows[0]
    set_repeat_table_header(hdr)
    for i, text in enumerate(header):
        cell = hdr.cells[i]
        cell.text = ""
        p = cell.paragraphs[0]
        p.paragraph_format.space_before = Pt(1)
        p.paragraph_format.space_after = Pt(1)
        inline_runs(p, text.strip(), base_size=8.6, base_color=WHITE, bold=True)
        cell_shade(cell, "00897B")
    for row in rows:
        cells = table.add_row().cells
        for i in range(ncols):
            text = row[i] if i < len(row) else ""
            cell = cells[i]
            cell.text = ""
            p = cell.paragraphs[0]
            p.paragraph_format.space_before = Pt(1)
            p.paragraph_format.space_after = Pt(1)
            inline_runs(p, text.strip(), base_size=8.4)
    doc.add_paragraph().paragraph_format.space_after = Pt(1)


def build_cover(doc):
    # Top rule
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(40)
    p.paragraph_format.space_after = Pt(6)
    run = p.add_run("  ")
    run.font.size = Pt(6)
    pPr = p._p.get_or_add_pPr()
    p_bdr = OxmlElement("w:pBdr")
    bottom = OxmlElement("w:bottom")
    bottom.set(qn("w:val"), "single")
    bottom.set(qn("w:sz"), "24")
    bottom.set(qn("w:color"), "00897B")
    p_bdr.append(bottom)
    pPr.append(p_bdr)

    p = doc.add_paragraph()
    r = p.add_run("ADVANCED DATABASES (UEF11)  ·  FINAL PROJECT")
    r.font.size = Pt(10.5)
    r.font.bold = True
    r.font.color.rgb = TEAL
    p.paragraph_format.space_after = Pt(26)

    p = doc.add_paragraph()
    r = p.add_run("Polyglot Persistence\nCapstone")
    r.font.size = Pt(38)
    r.font.bold = True
    r.font.color.rgb = NAVY
    p.paragraph_format.line_spacing = 1.0
    p.paragraph_format.space_after = Pt(20)

    p = doc.add_paragraph()
    r = p.add_run("University Records — Components A, B and C")
    r.font.size = Pt(17)
    r.font.color.rgb = TEAL
    p.paragraph_format.space_after = Pt(10)

    p = doc.add_paragraph()
    r = p.add_run("PostgreSQL object-relational core  ·  Neo4j prerequisite graph  ·  performance & tuning study")
    r.font.size = Pt(10.5)
    r.font.color.rgb = GREY
    p.paragraph_format.space_after = Pt(58)

    for label, value in [
        ("Université Constantine 2", "2026 / 2027"),
        ("Group members", "______________________________________________________________"),
        ("Repository", "university-polyglot"),
    ]:
        p = doc.add_paragraph()
        p.paragraph_format.space_after = Pt(4)
        r = p.add_run(f"{label}:  ")
        r.font.bold = True
        r.font.size = Pt(10.5)
        r.font.color.rgb = NAVY
        r = p.add_run(value)
        r.font.size = Pt(10.5)
        r.font.color.rgb = GREY

    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(80)
    r = p.add_run("One domain · the right engine per workload · invariants where the data lives · evidence for every claim")
    r.font.size = Pt(9)
    r.font.italic = True
    r.font.color.rgb = TEAL

    doc.add_page_break()


def setup_document():
    doc = Document()
    section = doc.sections[0]
    section.page_width = Cm(21.0)
    section.page_height = Cm(29.7)
    section.top_margin = Cm(2.1)
    section.bottom_margin = Cm(1.9)
    section.left_margin = Cm(2.15)
    section.right_margin = Cm(2.15)
    section.different_first_page_header_footer = True

    style = doc.styles["Normal"]
    style.font.name = "Calibri"
    style.font.size = Pt(10.5)
    style.font.color.rgb = RGBColor(0x1F, 0x29, 0x33)
    style.paragraph_format.space_after = Pt(5)
    style.paragraph_format.line_spacing = 1.12

    for name, size, color, before, after in [
        ("Heading 1", 16, TEAL, 16, 6),
        ("Heading 2", 12.5, NAVY, 12, 4),
        ("Heading 3", 11, NAVY, 9, 3),
    ]:
        st = doc.styles[name]
        st.font.name = "Calibri"
        st.font.size = Pt(size)
        st.font.bold = True
        st.font.color.rgb = color
        st.paragraph_format.space_before = Pt(before)
        st.paragraph_format.space_after = Pt(after)
        st.paragraph_format.keep_with_next = True

    # Header + footer
    header = section.header
    hp = header.paragraphs[0]
    hp.text = ""
    r = hp.add_run("Advanced Databases (UEF11)  ·  Polyglot Persistence Capstone  ·  University Records")
    r.font.size = Pt(8)
    r.font.color.rgb = GREY
    hp.alignment = WD_ALIGN_PARAGRAPH.RIGHT

    footer = section.footer
    fp = footer.paragraphs[0]
    fp.text = ""
    fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = fp.add_run("Page ")
    r.font.size = Pt(8)
    r.font.color.rgb = GREY
    add_field(fp, "PAGE")
    r = fp.add_run(" of ")
    r.font.size = Pt(8)
    r.font.color.rgb = GREY
    add_field(fp, "NUMPAGES")

    return doc


def parse_and_build():
    doc = setup_document()
    build_cover(doc)

    lines = MD.read_text(encoding="utf-8").splitlines()
    i = 0
    first_heading = True
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()

        if not stripped:
            i += 1
            continue

        # Fenced code
        if stripped.startswith("```"):
            i += 1
            code = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i])
                i += 1
            i += 1
            add_code_block(doc, code)
            continue

        # Image
        m = re.match(r"!\[(.*?)\]\((.*?)\)", stripped)
        if m:
            path = (HERE / m.group(2)).resolve()
            p = doc.add_paragraph()
            p.alignment = WD_ALIGN_PARAGRAPH.CENTER
            p.paragraph_format.space_before = Pt(4)
            p.paragraph_format.space_after = Pt(2)
            p.add_run().add_picture(str(path), width=Cm(16.5))
            i += 1
            continue

        # Table
        if stripped.startswith("|") and stripped.endswith("|"):
            block = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                block.append(lines[i].strip())
                i += 1
            header = [c.strip() for c in block[0].strip("|").split("|")]
            rows = []
            for row_line in block[1:]:
                if re.match(r"^\|[\s:\-|]+\|$", row_line):
                    continue
                rows.append([c.strip() for c in row_line.strip("|").split("|")])
            add_md_table(doc, header, rows)
            continue

        # Headings
        if stripped.startswith("# "):
            text = stripped[2:].strip()
            if first_heading:
                first_heading = False
            p = doc.add_heading(text, level=1)
            i += 1
            continue
        if stripped.startswith("## "):
            doc.add_heading(stripped[3:].strip(), level=2)
            i += 1
            continue
        if stripped.startswith("### "):
            doc.add_heading(stripped[4:].strip(), level=3)
            i += 1
            continue

        # Horizontal rule
        if stripped == "---":
            i += 1
            continue

        # Bullets
        if stripped.startswith("- "):
            p = doc.add_paragraph(style="List Bullet")
            p.paragraph_format.space_after = Pt(3)
            inline_runs(p, stripped[2:].strip())
            i += 1
            continue

        # Numbered list
        m = re.match(r"^(\d+)\.\s+(.*)$", stripped)
        if m:
            p = doc.add_paragraph(style="List Number")
            p.paragraph_format.space_after = Pt(3)
            inline_runs(p, m.group(2))
            i += 1
            continue

        # Figure caption
        if stripped.startswith("*Figure"):
            p = doc.add_paragraph()
            p.alignment = WD_ALIGN_PARAGRAPH.CENTER
            p.paragraph_format.space_after = Pt(10)
            r = p.add_run(stripped.strip("*"))
            r.font.size = Pt(8.5)
            r.font.italic = True
            r.font.color.rgb = GREY
            i += 1
            continue

        # Normal paragraph: join consecutive plain lines
        para = [stripped]
        i += 1
        while i < len(lines):
            nxt = lines[i].strip()
            if (not nxt or nxt.startswith(("#", "|", "```", "- ", "!["))
                    or re.match(r"^\d+\.\s+", nxt) or nxt == "---"):
                break
            para.append(nxt)
            i += 1
        p = doc.add_paragraph()
        p.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY
        inline_runs(p, " ".join(para))

    props = doc.core_properties
    props.title = "Polyglot Persistence Capstone — University Records"
    props.subject = "Advanced Databases (UEF11) final project, Components A, B and C"
    props.author = "University Records group"
    props.keywords = "PostgreSQL, Neo4j, PL/pgSQL, RLS, EXPLAIN ANALYZE, polyglot persistence"

    doc.save(OUT)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    parse_and_build()
