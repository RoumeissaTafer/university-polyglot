"""Build report/PROJECT_REPORT.pdf directly from the Markdown source.

Uses ReportLab (no Word dependency). Run:
    python report/build_pdf.py

The DOCX is still produced by build_report.py; this script is the reliable
PDF path for the hand-in copy.
"""
import re
from pathlib import Path

import matplotlib
from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_JUSTIFY, TA_LEFT, TA_RIGHT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import cm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas
from reportlab.platypus import (
    BaseDocTemplate, Frame, Image, KeepTogether, ListFlowable, ListItem,
    NextPageTemplate, PageBreak, PageTemplate, Paragraph, Preformatted,
    Spacer, Table, TableStyle,
)

HERE = Path(__file__).resolve().parent
MD = HERE / "PROJECT_REPORT.md"
OUT = HERE / "PROJECT_REPORT.pdf"

FONT_DIR = Path(matplotlib.__file__).resolve().parent / "mpl-data" / "fonts" / "ttf"
pdfmetrics.registerFont(TTFont("DV", str(FONT_DIR / "DejaVuSans.ttf")))
pdfmetrics.registerFont(TTFont("DV-B", str(FONT_DIR / "DejaVuSans-Bold.ttf")))
pdfmetrics.registerFont(TTFont("DV-I", str(FONT_DIR / "DejaVuSans-Oblique.ttf")))
pdfmetrics.registerFont(TTFont("DV-BI", str(FONT_DIR / "DejaVuSans-BoldOblique.ttf")))
pdfmetrics.registerFont(TTFont("DVM", str(FONT_DIR / "DejaVuSansMono.ttf")))
pdfmetrics.registerFontFamily("DV", normal="DV", bold="DV-B", italic="DV-I", boldItalic="DV-BI")

TEAL = colors.HexColor("#00897B")
NAVY = colors.HexColor("#0B1F33")
GREY = colors.HexColor("#5D6B7A")
PALE = colors.HexColor("#F4F7FA")
BORDER = colors.HexColor("#D9E2EC")
BODY = colors.HexColor("#1F2933")

PAGE_W, PAGE_H = A4
MARGIN_L = 2.05 * cm
MARGIN_R = 2.05 * cm
MARGIN_T = 2.1 * cm
MARGIN_B = 1.9 * cm
CONTENT_W = PAGE_W - MARGIN_L - MARGIN_R

styles = getSampleStyleSheet()
S = {
    "body": ParagraphStyle("body", fontName="DV", fontSize=9.7, leading=13.4,
                           textColor=BODY, alignment=TA_JUSTIFY, spaceAfter=5),
    "h1": ParagraphStyle("h1", fontName="DV-B", fontSize=16, leading=20,
                         textColor=TEAL, spaceBefore=10, spaceAfter=7, keepWithNext=1),
    "h2": ParagraphStyle("h2", fontName="DV-B", fontSize=12.2, leading=15.5,
                         textColor=NAVY, spaceBefore=11, spaceAfter=4, keepWithNext=1),
    "h3": ParagraphStyle("h3", fontName="DV-B", fontSize=10.8, leading=13.5,
                         textColor=NAVY, spaceBefore=8, spaceAfter=3, keepWithNext=1),
    "bullet": ParagraphStyle("bullet", fontName="DV", fontSize=9.7, leading=13.2,
                             textColor=BODY, alignment=TA_JUSTIFY, leftIndent=14,
                             bulletIndent=3, spaceAfter=2.5),
    "caption": ParagraphStyle("caption", fontName="DV-I", fontSize=8.2, leading=10.5,
                              textColor=GREY, alignment=TA_CENTER, spaceAfter=8),
    "table_head": ParagraphStyle("table_head", fontName="DV-B", fontSize=8.0,
                                 leading=9.6, textColor=colors.white),
    "table_cell": ParagraphStyle("table_cell", fontName="DV", fontSize=7.9,
                                 leading=9.6, textColor=BODY),
    "code": ParagraphStyle("code", fontName="DVM", fontSize=7.5, leading=9.4,
                           textColor=NAVY),
}


def esc(text):
    return (text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def inline(text):
    """Markdown inline -> ReportLab paragraph markup."""
    text = esc(text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"(?<!\*)\*([^*]+?)\*(?!\*)", r"<i>\1</i>", text)
    text = re.sub(r"`([^`]+?)`", r'<font face="DVM" size="8.4" color="#0B1F33">\1</font>', text)
    return text


def cover(story):
    story.append(Spacer(1, 2.0 * cm))
    story.append(Paragraph("ADVANCED DATABASES (UEF11) · FINAL PROJECT",
                           ParagraphStyle("kicker", fontName="DV-B", fontSize=10.5,
                                          textColor=TEAL, leading=13)))
    story.append(Spacer(1, 0.45 * cm))
    story.append(Paragraph("Polyglot Persistence<br/>Capstone",
                           ParagraphStyle("title", fontName="DV-B", fontSize=34,
                                          leading=39, textColor=NAVY)))
    story.append(Spacer(1, 0.45 * cm))
    story.append(Paragraph("University Records — Components A, B and C",
                           ParagraphStyle("subtitle", fontName="DV", fontSize=15.5,
                                          leading=20, textColor=TEAL)))
    story.append(Spacer(1, 0.25 * cm))
    story.append(Paragraph(
        "PostgreSQL object-relational core  ·  Neo4j prerequisite graph  ·  performance &amp; tuning study",
        ParagraphStyle("tagline", fontName="DV", fontSize=9.6, leading=13, textColor=GREY)))
    story.append(Spacer(1, 2.1 * cm))
    meta = [
        ("Université Constantine 2", "2026 / 2027"),
        ("Group members", "______________________________________________________________"),
        ("Repository", "university-polyglot"),
    ]
    for label, value in meta:
        story.append(Paragraph(
            f'<font color="#0B1F33"><b>{label}:</b></font>  <font color="#5D6B7A">{value}</font>',
            ParagraphStyle("meta", fontName="DV", fontSize=10, leading=17)))
    story.append(Spacer(1, 3.2 * cm))
    story.append(Paragraph(
        "One domain · the right engine per workload · invariants where the data lives · evidence for every claim",
        ParagraphStyle("cover_note", fontName="DV-I", fontSize=8.8, textColor=TEAL)))
    story.append(PageBreak())


def table_widths(header, ncols):
    first = header[0].lower() if header else ""
    if ncols == 2:
        return [CONTENT_W * 0.55, CONTENT_W * 0.45]
    if ncols == 3 and first.startswith("requirement"):
        return [CONTENT_W * 0.42, CONTENT_W * 0.12, CONTENT_W * 0.46]
    if ncols == 4 and first == "#":
        return [CONTENT_W * 0.05, CONTENT_W * 0.32, CONTENT_W * 0.27, CONTENT_W * 0.36]
    if ncols == 4 and first == "index":
        return [CONTENT_W * 0.30, CONTENT_W * 0.31, CONTENT_W * 0.25, CONTENT_W * 0.14]
    if ncols == 4 and first == "state":
        return [CONTENT_W * 0.30, CONTENT_W * 0.55, CONTENT_W * 0.15]
    if ncols == 4 and first.startswith("workload"):
        return [CONTENT_W * 0.34, CONTENT_W * 0.22, CONTENT_W * 0.22, CONTENT_W * 0.22]
    if ncols == 6:
        return [CONTENT_W * 0.05, CONTENT_W * 0.30, CONTENT_W * 0.11,
                CONTENT_W * 0.30, CONTENT_W * 0.11, CONTENT_W * 0.13]
    return [CONTENT_W / ncols] * ncols


def make_table(header, rows):
    ncols = len(header)
    widths = table_widths(header, ncols)
    data = [[Paragraph(inline(c), S["table_head"]) for c in header]]
    for row in rows:
        data.append([Paragraph(inline(c), S["table_cell"]) for c in row])
    t = Table(data, colWidths=widths, repeatRows=1, hAlign="LEFT")
    style = [
        ("BACKGROUND", (0, 0), (-1, 0), TEAL),
        ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
        ("GRID", (0, 0), (-1, -1), 0.45, BORDER),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 3.5),
        ("RIGHTPADDING", (0, 0), (-1, -1), 3.5),
        ("TOPPADDING", (0, 0), (-1, -1), 3),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3),
    ]
    for i in range(1, len(data)):
        if i % 2 == 0:
            style.append(("BACKGROUND", (0, i), (-1, i), PALE))
    t.setStyle(TableStyle(style))
    return t


def code_block(lines):
    text = "\n".join(lines)
    p = Preformatted(text, S["code"], maxLineLength=110)
    t = Table([[p]], colWidths=[CONTENT_W], hAlign="LEFT")
    t.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, -1), PALE),
        ("BOX", (0, 0), (-1, -1), 0.4, BORDER),
        ("LEFTPADDING", (0, 0), (-1, -1), 7),
        ("RIGHTPADDING", (0, 0), (-1, -1), 7),
        ("TOPPADDING", (0, 0), (-1, -1), 5),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 5),
    ]))
    return t


def header_footer(canv, doc):
    canv.saveState()
    canv.setFillColor(GREY)
    canv.setFont("DV", 7.5)
    canv.drawRightString(PAGE_W - MARGIN_R, PAGE_H - 1.25 * cm,
                         "Advanced Databases (UEF11)  ·  Polyglot Persistence Capstone  ·  University Records")
    canv.setStrokeColor(BORDER)
    canv.setLineWidth(0.4)
    canv.line(MARGIN_L, PAGE_H - 1.45 * cm, PAGE_W - MARGIN_R, PAGE_H - 1.45 * cm)
    canv.drawString(MARGIN_L, 1.15 * cm, "University Records — Components A, B and C")
    canv.restoreState()


class NumberedCanvas(canvas.Canvas):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._saved_page_states = []

    def showPage(self):
        self._saved_page_states.append(dict(self.__dict__))
        self._startPage()

    def save(self):
        total = len(self._saved_page_states)
        for state in self._saved_page_states:
            self.__dict__.update(state)
            if self._pageNumber > 1:
                self.setFillColor(GREY)
                self.setFont("DV", 7.5)
                self.drawRightString(PAGE_W - MARGIN_R, 1.15 * cm,
                                     f"Page {self._pageNumber} of {total}")
            canvas.Canvas.showPage(self)
        canvas.Canvas.save(self)


def build():
    doc = BaseDocTemplate(
        str(OUT), pagesize=A4,
        leftMargin=MARGIN_L, rightMargin=MARGIN_R,
        topMargin=MARGIN_T, bottomMargin=MARGIN_B,
        title="Polyglot Persistence Capstone — University Records",
        author="University Records group",
        subject="Advanced Databases (UEF11) final project, Components A, B and C",
    )
    frame_cover = Frame(MARGIN_L, MARGIN_B, CONTENT_W, PAGE_H - MARGIN_T - MARGIN_B, id="cover")
    frame_body = Frame(MARGIN_L, MARGIN_B, CONTENT_W, PAGE_H - MARGIN_T - MARGIN_B, id="body")
    doc.addPageTemplates([
        PageTemplate(id="cover", frames=[frame_cover]),
        PageTemplate(id="body", frames=[frame_body], onPage=header_footer),
    ])

    story = []
    cover(story)
    story.append(NextPageTemplate("body"))

    lines = MD.read_text(encoding="utf-8").splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if not stripped:
            i += 1
            continue

        if stripped.startswith("```"):
            i += 1
            code = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i])
                i += 1
            i += 1
            story.append(Spacer(1, 2))
            story.append(code_block(code))
            story.append(Spacer(1, 7))
            continue

        m = re.match(r"!\[(.*?)\]\((.*?)\)", stripped)
        if m:
            path = (HERE / m.group(2)).resolve()
            from PIL import Image as PILImage
            with PILImage.open(path) as im:
                w, h = im.size
            width = CONTENT_W
            height = width * h / w
            story.append(Image(str(path), width=width, height=height))
            i += 1
            continue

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
            story.append(Spacer(1, 2))
            story.append(make_table(header, rows))
            story.append(Spacer(1, 7))
            continue

        if stripped.startswith("# "):
            text = stripped[2:].strip()
            story.append(Paragraph(inline(text), S["h1"]))
            i += 1
            continue
        if stripped.startswith("## "):
            story.append(Paragraph(inline(stripped[3:].strip()), S["h2"]))
            i += 1
            continue
        if stripped.startswith("### "):
            story.append(Paragraph(inline(stripped[4:].strip()), S["h3"]))
            i += 1
            continue

        if stripped == "---":
            i += 1
            continue

        if stripped.startswith("- "):
            story.append(Paragraph(inline(stripped[2:].strip()), S["bullet"], bulletText="•"))
            i += 1
            continue

        m = re.match(r"^(\d+)\.\s+(.*)$", stripped)
        if m:
            story.append(Paragraph(inline(m.group(2)), S["bullet"], bulletText=f"{m.group(1)}."))
            i += 1
            continue

        if stripped.startswith("*Figure"):
            story.append(Paragraph(inline(stripped.strip("*")), S["caption"]))
            i += 1
            continue

        para = [stripped]
        i += 1
        while i < len(lines):
            nxt = lines[i].strip()
            if (not nxt or nxt.startswith(("#", "|", "```", "- ", "!["))
                    or re.match(r"^\d+\.\s+", nxt) or nxt == "---"):
                break
            para.append(nxt)
            i += 1
        story.append(Paragraph(inline(" ".join(para)), S["body"]))

    doc.build(story, canvasmaker=NumberedCanvas)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    build()
