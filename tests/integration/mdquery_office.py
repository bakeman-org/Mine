#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build Office packages with non-default part names and verify their indexed text."""
import sqlite3
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED

PACKAGE = "http://schemas.openxmlformats.org/package/2006/"
TRANSITIONAL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
STRICT = "http://purl.oclc.org/ooxml/officeDocument/relationships"
WORD = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
SHEET = "http://purl.oclc.org/ooxml/spreadsheetml/main"
PRESENTATION = "http://schemas.openxmlformats.org/presentationml/2006/main"
DRAWING = "http://schemas.openxmlformats.org/drawingml/2006/main"
MEDIA_TYPE = "application/vnd.openxmlformats-officedocument."


def relationships(entries, ns):
    tags = [
        f'<Relationship Id="{key}" Type="{ns}/{kind}" Target="{target}"{attributes}/>'
        for key, kind, target, attributes in entries
    ]
    return f'<Relationships xmlns="{PACKAGE}relationships">{"".join(tags)}</Relationships>'


def write_package(path, main_part, parts, ns=TRANSITIONAL, large_media=False):
    overrides = [
        f'<Override PartName="/{name}" ContentType="{MEDIA_TYPE}{kind}+xml"/>'
        for name, (kind, _) in parts.items() if kind
    ]
    with ZipFile(path, "w", ZIP_DEFLATED) as package:
        package.writestr("_rels/.rels", relationships([("main", "officeDocument", "/" + main_part, "")], ns))
        for name, (_, text) in parts.items():
            package.writestr(name, text)
        if large_media:
            package.writestr("images/notIndexed.bin", b"ImageOfficeBait" * 150_000, compress_type=ZIP_STORED)
        package.writestr("[Content_Types].xml", f'<Types xmlns="{PACKAGE}content-types">'
                         '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                         '<Default Extension="bin" ContentType="application/octet-stream"/>'
                         f'{"".join(overrides)}</Types>')


def write_word(path, version):
    main = "parts/body.payload"
    write_package(path, main, {
        main: ("wordprocessingml.document.main", f'<w:document xmlns:w="{WORD}" xmlns:r="{TRANSITIONAL}"><w:body>'
               f'<w:p><w:r><w:t>Crème OfficeWord</w:t></w:r><w:r><w:t>Token{version}</w:t></w:r>'
               '<w:del><w:r><w:t>DeletedOfficeBait</w:t></w:r></w:del></w:p>'
               '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>TableWordToken</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
               '<w:sectPr><w:headerReference w:type="default" r:id="heading"/></w:sectPr></w:body></w:document>'),
        "parts/_rels/body.payload.rels": (None, relationships([
            ("heading", "header", "../shared/header.part", ""),
            ("unselected", "header", "../shared/unused.part", ""),
        ], TRANSITIONAL)),
        "shared/header.part": ("wordprocessingml.header",
                               f'<w:hdr xmlns:w="{WORD}"><w:p><w:r><w:t>OfficeHeadingToken</w:t></w:r></w:p></w:hdr>'),
        "shared/unused.part": ("wordprocessingml.header",
                               f'<w:hdr xmlns:w="{WORD}"><w:p><w:r><w:t>UnusedOfficeBait</w:t></w:r></w:p></w:hdr>'),
    })


def write_sheet(path):
    main = "parts/workbook.part"
    write_package(path, main, {
        main: ("spreadsheetml.sheet.main", f'<workbook xmlns="{SHEET}" xmlns:r="{STRICT}">'
               '<sheets><sheet name="OfficeSheetName" sheetId="1" r:id="cells"/></sheets></workbook>'),
        "parts/_rels/workbook.part.rels": (None, relationships([
            ("cells", "worksheet", "../grid/table.payload", ""),
            ("strings", "sharedStrings", "../grid/strings.payload", ""),
        ], STRICT)),
        "grid/strings.payload": ("spreadsheetml.sharedStrings",
                                 f'<sst xmlns="{SHEET}"><si><r><t>Shared</t></r><r><t>OfficeToken</t></r>'
                                 '<rPh sb="0" eb="1"><t>PhoneticOfficeBait</t></rPh></si>'
                                 '<si><t>UnusedOfficeBait</t></si></sst>'),
        "grid/table.payload": ("spreadsheetml.worksheet", f'<worksheet xmlns="{SHEET}"><sheetData><row r="1">'
                               '<c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><r><t>Inline</t></r>'
                               '<r><t>OfficeToken</t></r></is></c><c r="C1"><f>93000+217</f><v>93217</v></c>'
                               '</row></sheetData></worksheet>'),
    }, STRICT)


def write_slides(path):
    main = "presentation/manual.payload"

    def slide(first, second):
        return (f'<p:sld xmlns:p="{PRESENTATION}" xmlns:a="{DRAWING}"><p:cSld><p:spTree>'
                f'<p:sp><p:txBody><a:p><a:r><a:t>{first}</a:t></a:r><a:r><a:t>{second}</a:t></a:r>'
                '</a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>')

    write_package(path, main, {
        main: ("presentationml.presentation.main", f'<p:presentation xmlns:p="{PRESENTATION}" xmlns:r="{TRANSITIONAL}">'
               '<p:sldIdLst><p:sldId id="256" r:id="first"/><p:sldId id="258" r:id="outside"/>'
               '<p:sldId id="257" r:id="second"/></p:sldIdLst></p:presentation>'),
        "presentation/_rels/manual.payload.rels": (None, relationships([
            ("second", "slide", "../views/file-a.xml", ""),
            ("first", "slide", "../views/file-z.xml", ""),
            ("outside", "slide", "https://example.invalid/ExternalOfficeBait", ' TargetMode="External"'),
        ], TRANSITIONAL)),
        "views/file-a.xml": ("presentationml.slide", slide("Later", "SlideToken")),
        "views/file-z.xml": ("presentationml.slide", slide("First", "SlideToken")),
    }, large_media=True)


def check_office(seed, query, directory, cache):
    word = directory / "report.docx"
    sheet = directory / "totals.xlsx"
    slides = directory / "briefing.pptx"
    write_word(word, 24)
    write_sheet(sheet)
    write_slides(slides)
    assert slides.stat().st_size > 2 * 1024 * 1024
    (directory / "invalid.docx").write_text("OfficeWordToken24", encoding="utf-8")

    assert set(seed("OfficeWordToken24")) == {word}
    assert set(query("creme officewordtoken24", "cd")) == {word}
    assert set(query("TableWordToken*OfficeHeadingToken")) == {word}
    assert set(query("SharedOfficeToken*InlineOfficeToken*93217")) == {sheet}
    assert set(query("OfficeSheetName")) == {sheet}
    assert set(query("FirstSlideToken*LaterSlideToken")) == {slides}
    assert query("LaterSlideToken*FirstSlideToken") == {}
    assert query("OfficeBait") == {}

    with sqlite3.connect(cache / "mine/org.mine.Spotlight/content-v1.sqlite3") as index:
        stored = dict(index.execute("SELECT path,body FROM documents WHERE path IN (?,?,?)",
                                    tuple(map(str, (word, sheet, slides)))))
        assert stored[str(word)] == "Crème OfficeWordToken24\nTableWordToken\nOfficeHeadingToken"
        assert stored[str(sheet)] == "OfficeSheetName\nSharedOfficeToken\tInlineOfficeToken\t93217"
        assert stored[str(slides)] == "FirstSlideToken\nLaterSlideToken"

    stamp = word.stat()
    folder_stamp = directory.stat().st_mtime_ns
    write_word(word, 25)
    assert word.stat().st_size == stamp.st_size
    assert directory.stat().st_mtime_ns == folder_stamp
    assert query("OfficeWordToken24") == {}
    assert set(query("OfficeWordToken25")) == {word}
    print("MDQuery extracted DOCX, XLSX and PPTX bodies, reused their index and refreshed an in-place edit")
