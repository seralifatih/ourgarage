"""Builds public/downloads/car-maintenance-log.xlsx, the Excel version of the
car maintenance log (same layout as the PDF and the Google Sheets copy).

Run: python scripts/make-xlsx.py

Intervals are left blank on purpose: owners copy them from their own manual.
The one filled-in row per tab is the worked example from the guide.
"""
from datetime import date
from pathlib import Path

from openpyxl import Workbook
from openpyxl.formatting.rule import FormulaRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.worksheet.datavalidation import DataValidation

OUT = Path(__file__).resolve().parent.parent / "public" / "downloads" / "car-maintenance-log.xlsx"

FONT = "Arial"
ACCENT = "0B7D72"
INPUT_FILL = PatternFill("solid", fgColor="FFF8E1")


def cf_fill(color):
    # Conditional formats paint solid fills from bgColor, so set both.
    return PatternFill(fill_type="solid", start_color=color, end_color=color)
HEAD_FILL = PatternFill("solid", fgColor=ACCENT)
EXAMPLE_FONT = Font(name=FONT, size=10, italic=True, color="6B7280")
THIN = Side(style="thin", color="D1D5DB")
BOX = Border(left=THIN, right=THIN, top=THIN, bottom=THIN)
DATE_FMT = "m/d/yyyy"
MILES_FMT = "#,##0"
COST_FMT = '"$"#,##0.00'

LOG_ROWS = 60
DUE_ITEMS = [
    "Oil and filter", "Tire rotation", "Engine air filter", "Cabin air filter",
    "Brake fluid", "Coolant", "Spark plugs", "Transmission fluid",
    "Wiper blades", "Battery check", "Registration", "Inspection",
]
DUE_BLANK = 6


def font(**kw):
    return Font(name=FONT, size=kw.pop("size", 10), **kw)


def title(ws, text, sub):
    ws["A1"] = text
    ws["A1"].font = font(size=16, bold=True, color=ACCENT)
    ws["A2"] = sub
    ws["A2"].font = font(color="4B5563")


def header(ws, row, labels):
    for col, label in enumerate(labels, 1):
        c = ws.cell(row=row, column=col, value=label)
        c.font = font(bold=True, color="FFFFFF")
        c.fill = HEAD_FILL
        c.alignment = Alignment(wrap_text=True, vertical="center")
        c.border = BOX
    ws.row_dimensions[row].height = 30


def date_validation(cells):
    dv = DataValidation(type="date", operator="greaterThan", formula1="1", allow_blank=True,
                        showErrorMessage=True, errorStyle="stop",
                        error="Enter a date, for example 3/14/2026.", errorTitle="Date")
    dv.add(cells)
    return dv


def build_log(wb):
    ws = wb.active
    ws.title = "Service Log"
    title(ws, "Car Maintenance Log", "Fill in one row per service, the same day. Shaded cells are for you to edit. From ourgarage.app")

    details = ["Vehicle", "Year / make / model", "Plate", "VIN", "Oil type (from manual)"]
    for i, label in enumerate(details):
        r = 4 + i
        ws.cell(row=r, column=1, value=label).font = font(bold=True)
        ws.merge_cells(start_row=r, start_column=2, end_row=r, end_column=3)
        c = ws.cell(row=r, column=2)
        c.fill = INPUT_FILL
        c.border = BOX
        c.font = font()
        ws.cell(row=r, column=3).border = BOX

    head = 10
    header(ws, head, ["Date", "Odometer (miles)", "Service performed", "Parts / fluids", "Shop or DIY", "Cost"])
    example = [date(2026, 3, 14), 48210, "Oil and filter, tire rotation", "0W-20 full synthetic, 5 qt; OEM filter", "Main Street Auto", 89.40]
    fmts = [DATE_FMT, MILES_FMT, None, None, None, COST_FMT]
    for r in range(head + 1, head + 1 + LOG_ROWS):
        for col, fmt in enumerate(fmts, 1):
            c = ws.cell(row=r, column=col)
            c.fill = INPUT_FILL
            c.border = BOX
            c.font = font()
            c.alignment = Alignment(wrap_text=col in (3, 4), vertical="top")
            if fmt:
                c.number_format = fmt
    for col, value in enumerate(example, 1):
        c = ws.cell(row=head + 1, column=col, value=value)
        c.font = EXAMPLE_FONT
    ws.cell(row=head + 1, column=7, value="Example row: replace with your own").font = EXAMPLE_FONT

    total_row = head + 1 + LOG_ROWS
    ws.cell(row=total_row, column=5, value="Total cost").font = font(bold=True)
    c = ws.cell(row=total_row, column=6, value=f"=SUM(F{head + 1}:F{total_row - 1})")
    c.font = font(bold=True)
    c.number_format = COST_FMT

    ws.add_data_validation(date_validation(f"A{head + 1}:A{total_row - 1}"))

    for col, width in zip("ABCDEFG", [12, 14, 34, 34, 20, 12, 32]):
        ws.column_dimensions[col].width = width
    ws.freeze_panes = ws.cell(row=head + 1, column=1)
    ws.print_title_rows = f"{head}:{head}"
    ws.page_setup.orientation = "landscape"
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = 0
    ws.sheet_properties.pageSetUpPr.fitToPage = True


def build_due(wb):
    ws = wb.create_sheet("What's Due Next")
    title(ws, "What's Due Next", "Copy each interval from your owner's manual. Next due and Status work themselves out. Whichever comes first wins.")

    ws["A4"] = "Current odometer (miles)"
    ws["A5"] = "Warn this many days ahead"
    ws["A6"] = "Warn this many miles ahead"
    for r, value in ((4, None), (5, 30), (6, 500)):
        ws.cell(row=r, column=1).font = font(bold=True)
        c = ws.cell(row=r, column=2, value=value)
        c.fill = INPUT_FILL
        c.border = BOX
        c.font = font()
        c.number_format = MILES_FMT if r != 5 else "0"
    ws["C4"] = "Update this every few weeks so the mileage check stays accurate."
    ws["C5"] = "Your choice: how early \"Due soon\" shows up."
    for ref in ("C4", "C5"):
        ws[ref].font = font(color="6B7280", italic=True)

    head = 8
    header(ws, head, ["Item", "Every (miles)", "Every (months)", "Last done (date)", "Last done (miles)",
                      "Next due (date)", "Next due (miles)", "Status"])
    first = head + 1
    last = head + len(DUE_ITEMS) + DUE_BLANK
    for i, r in enumerate(range(first, last + 1)):
        name = DUE_ITEMS[i] if i < len(DUE_ITEMS) else None
        cells = {
            1: (name, None, True),
            2: (None, MILES_FMT, True),
            3: (None, "0", True),
            4: (None, DATE_FMT, True),
            5: (None, MILES_FMT, True),
            # IFERROR / ISNUMBER keep a typo in an input from spreading #VALUE! into Status.
            6: (f'=IF(OR(C{r}="",D{r}=""),"",IFERROR(EDATE(D{r},C{r}),""))', DATE_FMT, False),
            7: (f'=IF(OR(B{r}="",E{r}=""),"",IF(AND(ISNUMBER(B{r}),ISNUMBER(E{r})),E{r}+B{r},""))', MILES_FMT, False),
            # Each limit sits behind its own IF: Excel's AND/OR evaluate every
            # argument, so F-TODAY() on a blank F would turn the cell into #VALUE!.
            8: (f'=IF(AND(F{r}="",G{r}=""),"",'
                f'IF(OR(IF(F{r}="",FALSE,F{r}<=TODAY()),IF(OR(G{r}="",$B$4=""),FALSE,$B$4>=G{r})),"Due",'
                f'IF(OR(IF(F{r}="",FALSE,F{r}-TODAY()<=$B$5),IF(OR(G{r}="",$B$4=""),FALSE,G{r}-$B$4<=$B$6)),"Due soon","OK")))',
                None, False),
        }
        for col, (value, fmt, editable) in cells.items():
            c = ws.cell(row=r, column=col, value=value)
            c.border = BOX
            c.font = font(bold=col == 8)
            if editable:
                c.fill = INPUT_FILL
            if fmt:
                c.number_format = fmt

    # Worked example from the guide, on the oil row.
    for col, value in ((2, 7500), (3, 12), (4, date(2026, 3, 14)), (5, 48210)):
        ws.cell(row=first, column=col, value=value).font = EXAMPLE_FONT
    ws.cell(row=first, column=9, value="Example: replace with your manual's interval and your last oil change").font = EXAMPLE_FONT

    ws.add_data_validation(date_validation(f"D{first}:D{last}"))

    rng = f"H{first}:H{last}"
    ws.conditional_formatting.add(rng, FormulaRule(formula=[f'H{first}="Due"'], fill=cf_fill("FDE2E1"), font=Font(color="B42318", bold=True)))
    ws.conditional_formatting.add(rng, FormulaRule(formula=[f'H{first}="Due soon"'], fill=cf_fill("FEF3C7"), font=Font(color="92400E", bold=True)))
    ws.conditional_formatting.add(rng, FormulaRule(formula=[f'H{first}="OK"'], fill=cf_fill("DCFCE7"), font=Font(color="166534", bold=True)))

    notes = last + 2
    ws.cell(row=notes, column=1, value="How it works").font = font(bold=True)
    for i, text in enumerate([
        "Next due (date) = last done date + months. Next due (miles) = last done miles + miles.",
        "Status says Due when either limit is reached, and Due soon inside the warning window above.",
        "Leave a column blank if your manual gives only one limit for that item.",
        "Use the severe schedule in your manual if your driving fits it.",
    ], 1):
        ws.cell(row=notes + i, column=1, value=text).font = font(color="4B5563")

    for col, width in zip("ABCDEFGHI", [24, 13, 13, 15, 15, 15, 15, 11, 40]):
        ws.column_dimensions[col].width = width
    ws.freeze_panes = ws.cell(row=first, column=2)
    ws.page_setup.orientation = "landscape"
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = 0
    ws.sheet_properties.pageSetUpPr.fitToPage = True


def main():
    wb = Workbook()
    build_log(wb)
    build_due(wb)
    # The file ships without cached values; make Excel compute everything on open.
    wb.calculation.fullCalcOnLoad = True
    wb.properties.title = "Car Maintenance Log"
    wb.properties.creator = "OurGarage (ourgarage.app)"
    OUT.parent.mkdir(parents=True, exist_ok=True)
    wb.save(OUT)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
