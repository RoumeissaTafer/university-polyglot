"""Generate the ER diagram used by the written report.

Run from the repository root:
    python report/generate_er_diagram.py

Build-time tool only; the database does not depend on matplotlib.
"""
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch

TEAL = "#00897B"
NAVY = "#0B1F33"
BLUE = "#E8F0FB"
MINT = "#E5F4F1"
PEACH = "#FDF0E2"
GREY = "#F4F7FA"

fig, ax = plt.subplots(figsize=(14.2, 8.4), dpi=220)
ax.set_xlim(0, 14.2)
ax.set_ylim(0, 8.4)
ax.axis("off")


def box(x, y, w, h, title, lines, fill=GREY, title_color=NAVY, fs=7.4):
    patch = FancyBboxPatch(
        (x, y), w, h,
        boxstyle="round,pad=0.03,rounding_size=0.10",
        linewidth=1.1, edgecolor=TEAL, facecolor=fill, zorder=2,
    )
    ax.add_patch(patch)
    ax.text(x + 0.12, y + h - 0.20, title, fontsize=10.5, weight="bold",
            color=title_color, zorder=3, va="center")
    ax.text(x + 0.12, y + h - 0.43, "\n".join(lines), fontsize=fs,
            color="#243447", zorder=3, va="top", linespacing=1.35)


def arrow(p1, p2, label="", rad=0.0, dashed=False, lx=0, ly=0):
    a = FancyArrowPatch(
        p1, p2, arrowstyle="-|>", mutation_scale=11,
        linewidth=1.15, color=TEAL, zorder=1,
        connectionstyle=f"arc3,rad={rad}",
        linestyle="--" if dashed else "-",
    )
    ax.add_patch(a)
    if label:
        mx, my = (p1[0] + p2[0]) / 2 + lx, (p1[1] + p2[1]) / 2 + ly
        ax.text(mx, my, label, fontsize=7.2, color=NAVY, style="italic",
                ha="center", va="center", zorder=4,
                bbox=dict(boxstyle="round,pad=0.18", fc="white", ec="none", alpha=0.9))


# --------------------------------------------------------------------------
# Reference / catalog layer
# --------------------------------------------------------------------------
box(0.35, 6.55, 2.55, 1.45, "department",
    ["dept_code  PK", "dept_name  UNIQUE", "building, phone",
     "office_addr :: full_address"], BLUE)

box(0.35, 4.35, 2.55, 1.45, "program",
    ["program_code  PK", "title  UNIQUE", "level, ects_total",
     "dept_code  FK"], BLUE)

box(4.05, 6.55, 2.55, 1.45, "course",
    ["course_code  PK", "title  UNIQUE", "credits, study_year",
     "tags  text[]  (GIN)"], MINT)

box(7.35, 5.75, 2.35, 1.30, "prerequisite",
    ["course_code  PK/FK", "requires  PK/FK", "min_grade",
     "DAG checked by trigger"], PEACH, fs=7.0)

box(10.55, 6.55, 3.10, 1.45, "course_offering",
    ["offering_id  PK", "course_code  FK", "instructor_id  FK",
     "term, year, section, capacity", "seats_taken (trigger)"], MINT)

# --------------------------------------------------------------------------
# Person hierarchy
# --------------------------------------------------------------------------
box(4.45, 3.30, 2.55, 1.35, "person  (parent)",
    ["person_id  PK", "full_name, email", "home_addr :: full_address"],
    GREY)

box(2.55, 1.25, 2.55, 1.45, "student",
    ["person_id  PK, INHERITS person", "student_no  UNIQUE", "program_code  FK",
     "cohort_year, status"], BLUE)

box(5.95, 1.25, 2.55, 1.45, "instructor",
    ["person_id  PK, INHERITS person", "staff_no  UNIQUE", "dept_code  FK",
     "office_hours  text[]"], MINT)

# --------------------------------------------------------------------------
# Event / evidence layer
# --------------------------------------------------------------------------
box(9.55, 3.45, 2.75, 1.55, "enrolment",
    ["enrolment_id  PK", "student_id  FK", "offering_id  FK",
     "status, grade, dates", "UNIQUE(student, offering)"], PEACH)

box(12.60, 3.45, 1.45, 1.55, "grade_audit",
    ["audit_id  PK", "enrolment_id", "(no FK)",
     "old/new grade", "changed_by, at"], GREY, fs=6.6)

# --------------------------------------------------------------------------
# Relationships
# --------------------------------------------------------------------------
arrow((1.62, 6.55), (1.62, 5.80), "offers", lx=0.42)
arrow((2.90, 7.20), (4.05, 7.20), "hosts", ly=0.18)
arrow((2.90, 4.90), (3.35, 2.70), "registers", rad=0.05, lx=0.30, ly=0.15)

# person -> children (inheritance): one label, two short arrows
arrow((5.00, 3.30), (4.55, 2.70), "", rad=0.0)
arrow((6.40, 3.30), (6.90, 2.70), "", rad=0.0)
ax.text(5.75, 2.95, "INHERITS", fontsize=7.2, style="italic", color=NAVY,
        ha="center", va="center",
        bbox=dict(boxstyle="round,pad=0.18", fc="white", ec="none", alpha=0.9))

# course -> prerequisite and course -> offering
arrow((6.60, 6.75), (7.35, 6.45), "requires", lx=0.05, ly=0.12)
arrow((6.60, 7.35), (10.55, 7.35), "taught as", ly=0.20)

# instructor -> offering, student -> enrolment, offering -> enrolment
arrow((7.90, 2.70), (10.75, 6.55), "teaches", rad=-0.08, lx=-0.55, ly=-0.15)
arrow((5.10, 2.45), (9.55, 3.90), "has", rad=0.06, lx=-0.35, ly=0.05)
arrow((11.00, 6.55), (11.00, 5.00), "fills", lx=0.38, ly=0.0)

# enrolment -> audit (no FK, evidence survives deletes)
arrow((12.30, 4.10), (12.60, 4.10), "audits", dashed=True, ly=0.22)
ax.text(13.33, 5.35, "no FK:\nevidence survives\nthe row", fontsize=6.6,
        color="#555555", ha="center", va="center", style="italic")

# Caption / legend
ax.text(0.35, 0.55,
        "Foreign keys target the concrete child tables (student, instructor), not person — "
        "PostgreSQL inheritance does not propagate constraints.\n"
        "grade_audit.enrolment_id is deliberately unconstrained; it is an immutable ledger written by trg_grade_audit.",
        fontsize=7.6, color="#44546A", va="top")
ax.text(0.35, 8.15, "University Records — schema univ (10 tables, 3NF; object-relational features marked)",
        fontsize=13, weight="bold", color=NAVY, va="center")
ax.plot([0.35, 1.35], [7.95, 7.95], color=TEAL, linewidth=3)

fig.tight_layout(pad=0.4)
out = Path(__file__).with_name("er-diagram.png")
fig.savefig(out, bbox_inches="tight", facecolor="white")
print(f"wrote {out}")
