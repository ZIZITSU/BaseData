"""Generate the ER diagram (Graphviz) from the live database catalog.

Reads JSON describing tables, columns and foreign keys on stdin (produced by
the query in scripts/er-diagram.sh) and writes a .dot file to stdout. Keys,
columns and cardinalities therefore always match the migrations.

Notation (crow's foot): | exactly one, o zero, < many.
  parent end: exactly one if the FK columns are NOT NULL, else zero or one
  child end:  zero or many
"""

import json
import sys

# Entity kinds come from the design, not the catalog (docs/database.md).
WEAK = {"institution_domain", "sla_policy", "complaint_revision"}
LINK = {"worker_skill", "upvote"}

# Every tenant table references institution; drawing all those edges hides the
# structure, so only the direct "owns" relationships are drawn.
INSTITUTION_EDGES = {"institution_domain", "department", "category", "app_user"}

LABELS = {
    "fk_app_user_department": "employs",
    "fk_category_parent": "sub-category of",
    "fk_category_default_department": "routes to",
    "fk_sla_policy_category": "governed by",
    "fk_worker_skill_user": "has skill",
    "fk_worker_skill_category": "skill in",
    "fk_complaint_complainant": "files",
    "fk_complaint_category": "classifies",
    "fk_complaint_department": "handles",
    "fk_complaint_claimed_by": "claims",
    "fk_complaint_responsible_user": "responsible for",
    "fk_complaint_revision_complaint": "versioned by",
    "fk_complaint_revision_category": "classifies",
    "fk_review_decision_complaint": "reviewed in",
    "fk_review_decision_reviewer": "decides",
    "fk_work_order_complaint": "worked by",
    "fk_work_order_worker": "works on",
    "fk_work_order_assigned_by": "assigns",
    "fk_comment_complaint": "discussed in",
    "fk_comment_author": "writes",
    "fk_upvote_complaint": "supported by",
    "fk_upvote_user": "supports",
    "fk_action_log_complaint": "logged in",
    "action_log_actor_id_fkey": "acts",
}

# Shorter spellings of PostgreSQL type names, to keep the boxes narrow.
SHORT_TYPES = {
    "timestamp with time zone": "timestamptz",
    "character varying": "varchar",
    "character(": "char(",
}

RED, GREY, GREEN = "#B91C1C", "#52525B", "#15803D"


def node(table: dict) -> str:
    name = table["name"]
    colour = GREEN if name in LINK else GREY if name in WEAK else RED
    border = 3 if name in WEAK else 1  # thick outer border marks a weak entity
    rows = []
    for col in table["columns"]:
        keys = " ".join(k for k, on in (("PK", col["pk"]), ("FK", col["fk"])) if on)
        keys_cell = f'<FONT COLOR="{colour}">{keys}</FONT>' if keys else ""  # no empty FONT
        style = "<B>{}</B>" if col["pk"] else "{}"
        nullable = "" if col["not_null"] else " ?"
        col_type = col["type"]
        for long, short in SHORT_TYPES.items():
            col_type = col_type.replace(long, short)
        rows.append(
            f'<TR><TD ALIGN="LEFT">{keys_cell}</TD>'
            f'<TD ALIGN="LEFT">{style.format(col["name"])}</TD>'
            f'<TD ALIGN="LEFT"><FONT COLOR="{GREY}">{col_type}{nullable}</FONT></TD></TR>'
        )
    return (
        f'  {name} [label=<<TABLE BORDER="{border}" CELLBORDER="0" CELLSPACING="0" '
        f'CELLPADDING="4" COLOR="{colour}">'
        f'<TR><TD COLSPAN="3" BGCOLOR="{colour}"><FONT COLOR="white"><B>{name}</B></FONT></TD></TR>'
        + "".join(rows)
        + "</TABLE>>];"
    )


def edge(fk: dict) -> str | None:
    child, parent = fk["table"], fk["ref_table"]
    if parent == "institution" and child not in INSTITUTION_EDGES:
        return None
    tail = "teetee" if fk["not_null"] else "teeodot"
    label = LABELS.get(fk["name"], "")
    return f'  {parent} -> {child} [arrowtail={tail}, arrowhead=crowodot, label="  {label}"];'


def main() -> None:
    data = json.load(sys.stdin)
    print("digraph ER {")
    print('  graph [rankdir=LR, bgcolor="white", pad="0.4", nodesep="0.5", ranksep="1.1",')
    print('         fontname="Poppins", labelloc=t, labeljust=l, fontsize=28,')
    print('         label="ClearIssue: ER diagram (generated from the schema)\\l'
          "PK primary key · FK foreign key · ? nullable · "
          "red: entity · grey, thick border: weak entity · green: M:N link\\l"
          'Line ends: | exactly one · o zero · < many\\l"];')
    print('  node [shape=plaintext, fontname="Poppins", fontsize=12, fontcolor="#1F1A1A"];')
    print('  edge [dir=both, color="#6B5F5F", arrowsize=1.1, fontname="Poppins", fontsize=11,')
    print('        fontcolor="#463C3C"];')
    for table in data["tables"]:
        print(node(table))
    for fk in data["fks"]:
        line = edge(fk)
        if line:
            print(line)
    print("}")


if __name__ == "__main__":
    main()
