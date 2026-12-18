/// Document model: text vs canvas modes, formatting spans, undo snapshots.
module notorious.model;

import std.algorithm : canFind, map, joiner;
import std.array : array, appender;
import std.conv : to;
import std.string : splitLines, strip, join;
import std.uuid : randomUUID;
import dew : ColorRgba;

enum NoteMode : string
{
    text = "text",
    doc = "doc",
    canvas = "canvas",
}

struct ChecklistItem
{
    string id;
    string text;
    bool done;
}

enum LineEnding : string
{
    lf = "lf",
    crlf = "crlf",
    cr = "cr",
}

enum TextEncoding : string
{
    utf8 = "utf-8",
    utf8Bom = "utf-8-bom",
}

/// Inline formatting run inside the text body (offsets in UTF-8 code units).
struct TextSpan
{
    size_t start;
    size_t end;
    bool bold;
    float fontSize = 14;
    string fontFamily = "Segoe UI";
}

/// Canvas text object (converted from paragraphs; free placement later).
struct CanvasText
{
    string id;
    string text;
    float x = 24;
    float y = 24;
    float fontSize = 14;
    bool bold;
    string fontFamily = "Segoe UI";
}

/// Non-text diagram primitives — presence blocks reverse conversion to text mode.
struct CanvasShape
{
    string id;
    string kind; // rect, ellipse, line, arrow, …
    float x, y, w, h;
    string label;
}

struct NoteDoc
{
    string id;
    string title = "Untitled";
    string folder = "Inbox";
    bool pinned;
    string[] tags;
    bool isChecklist;
    ChecklistItem[] checklist;
    NoteMode mode = NoteMode.text;
    /// Plain body used in text mode (and kept as recovery snapshot).
    string bodyText;
    TextSpan[] spans;
    CanvasText[] canvasTexts;
    CanvasShape[] shapes;
    ColorRgba background = ColorRgba.rgb(255, 249, 196); // sticky yellow
    LineEnding lineEnding = LineEnding.lf;
    TextEncoding encoding = TextEncoding.utf8;
    string updatedIso;
    /// Freeform desktop position + Z-order for Notorious Table view (`NaN` = auto-place).
    float tableX = float.nan;
    float tableY = float.nan;
    int tableZ = 0;
}

/// Return an independent deep copy of `src` so undo/redo snapshots never alias slices.
NoteDoc cloneNoteDoc(const ref NoteDoc src) @safe nothrow
{
    NoteDoc copy;
    copy.id = src.id;
    copy.title = src.title;
    copy.folder = src.folder;
    copy.pinned = src.pinned;
    copy.tags = src.tags.length ? src.tags.dup : null;
    copy.isChecklist = src.isChecklist;
    copy.checklist = src.checklist.length ? src.checklist.dup : null;
    copy.mode = src.mode;
    copy.bodyText = src.bodyText;
    copy.spans = src.spans.length ? src.spans.dup : null;
    copy.canvasTexts = src.canvasTexts.length ? src.canvasTexts.dup : null;
    copy.shapes = src.shapes.length ? src.shapes.dup : null;
    copy.background = src.background;
    copy.lineEnding = src.lineEnding;
    copy.encoding = src.encoding;
    copy.updatedIso = src.updatedIso;
    copy.tableX = src.tableX;
    copy.tableY = src.tableY;
    copy.tableZ = src.tableZ;
    return copy;
}

/// True when canvas still only has text blocks (safe to reverse to notepad).
bool canRevertToText(const ref NoteDoc doc) @safe pure nothrow
{
    return doc.shapes.length == 0;
}

NoteDoc newNote(string title = "Untitled", string folder = "Inbox", bool asChecklist = false) @safe
{
    NoteDoc n;
    n.id = randomUUID().toString;
    n.title = title;
    n.folder = folder.length ? folder : "Inbox";
    n.bodyText = "";
    n.isChecklist = asChecklist;
    if (asChecklist)
        n.checklist = [ChecklistItem(randomUUID().toString, "", false)];
    n.background = ColorRgba.rgb(255, 249, 196);
    return n;
}

/// Convert a text note into an interactive TickTick-style checklist (idempotent).
void convertNoteToChecklist(ref NoteDoc doc) @safe
{
    if (doc.isChecklist)
        return;
    ChecklistItem[] items;
    foreach (raw; doc.bodyText.splitLines())
    {
        auto t = raw.strip;
        if (!t.length)
            continue;
        bool done = false;
        if (t.length >= 6 && (t[0 .. 6] == "- [x] " || t[0 .. 6] == "- [X] "))
        {
            done = true;
            t = t[6 .. $].strip;
        }
        else if (t.length >= 6 && t[0 .. 6] == "- [ ] ")
        {
            t = t[6 .. $].strip;
        }
        else if (t.length >= 4 && (t[0 .. 4] == "[x] " || t[0 .. 4] == "[X] "))
        {
            done = true;
            t = t[4 .. $].strip;
        }
        else if (t.length >= 4 && t[0 .. 4] == "[ ] ")
        {
            t = t[4 .. $].strip;
        }
        else if (t.length >= 2 && (t[0 .. 2] == "- " || t[0 .. 2] == "* " || t[0 .. 2] == "• "))
        {
            t = t[2 .. $].strip;
        }
        if (t.length)
            items ~= ChecklistItem(randomUUID().toString, t, done);
    }
    if (!items.length)
        items ~= ChecklistItem(randomUUID().toString, "", false);
    doc.checklist = items;
    doc.isChecklist = true;
}

/// Convert an interactive checklist back into Markdown `- [ ]` / `- [x]` note text.
void convertChecklistToNote(ref NoteDoc doc) @safe
{
    if (!doc.isChecklist)
        return;
    auto ap = appender!string();
    foreach (i, item; doc.checklist)
    {
        if (!item.text.strip.length && doc.checklist.length > 1)
            continue;
        if (ap.data.length)
            ap.put("\n");
        ap.put(item.done ? "- [x] " : "- [ ] ");
        ap.put(item.text);
    }
    doc.bodyText = ap.data;
    doc.isChecklist = false;
}

size_t checklistDoneCount(const ref NoteDoc doc) @safe pure nothrow
{
    size_t c;
    foreach (ref it; doc.checklist)
        if (it.done)
            c++;
    return c;
}

/// Split body into paragraphs (blank-line separated) for canvas conversion.
string[] paragraphs(string body) @safe
{
    auto lines = body.splitLines;
    string[] paras;
    auto cur = appender!string();
    void flush()
    {
        auto t = cur.data.strip;
        if (t.length)
            paras ~= t;
        cur = appender!string();
    }

    foreach (line; lines)
    {
        if (!line.strip.length)
            flush();
        else
        {
            if (cur.data.length)
                cur.put("\n");
            cur.put(line);
        }
    }
    flush();
    if (!paras.length && body.strip.length)
        paras ~= body.strip;
    return paras;
}

/**
 * Convert notepad body → canvas text objects (stacked).
 * Caller should push undo snapshot first.
 */
void convertTextToCanvas(ref NoteDoc doc) @safe
{
    doc.canvasTexts.length = 0;
    auto paras = paragraphs(doc.bodyText);
    float y = 32;
    foreach (i, p; paras)
    {
        CanvasText ct;
        ct.id = randomUUID().toString;
        ct.text = p;
        ct.x = 32;
        ct.y = y;
        ct.fontSize = 14;
        doc.canvasTexts ~= ct;
        y += 28 + cast(float)(p.splitLines.length) * 18;
    }
    if (!doc.canvasTexts.length)
    {
        CanvasText ct;
        ct.id = randomUUID().toString;
        ct.text = "";
        ct.x = 32;
        ct.y = 32;
        doc.canvasTexts ~= ct;
    }
    doc.mode = NoteMode.canvas;
}

/**
 * Reverse canvas text → notepad body when no shapes exist.
 * Returns false if locked by diagramming content.
 */
bool convertCanvasToText(ref NoteDoc doc) @safe
{
    if (!canRevertToText(doc))
        return false;
    auto ap = appender!string();
    foreach (i, ct; doc.canvasTexts)
    {
        if (i)
            ap.put("\n\n");
        ap.put(ct.text);
    }
    doc.bodyText = ap.data;
    doc.canvasTexts.length = 0;
    doc.mode = NoteMode.text;
    return true;
}

string applyLineEndings(string text, LineEnding le) @safe pure
{
    import std.array : replace;
    auto norm = text.replace("\r\n", "\n").replace("\r", "\n");
    final switch (le)
    {
    case LineEnding.lf:
        return norm;
    case LineEnding.crlf:
        return norm.replace("\n", "\r\n");
    case LineEnding.cr:
        return norm.replace("\n", "\r");
    }
}

unittest
{
    auto n = newNote("t");
    n.bodyText = "Hello\n\nWorld";
    convertTextToCanvas(n);
    assert(n.mode == NoteMode.canvas);
    assert(n.canvasTexts.length == 2);
    assert(canRevertToText(n));
    assert(convertCanvasToText(n));
    assert(n.mode == NoteMode.text);
    assert(n.bodyText.canFind("Hello"));
    n.shapes ~= CanvasShape("1", "rect", 0, 0, 10, 10, "");
    convertTextToCanvas(n);
    assert(!convertCanvasToText(n));
}

unittest
{
    auto n = newNote("Tasks", "Work");
    n.bodyText = "- [x] Ship dew\n- [ ] Ship notorious\nPlain item";
    convertNoteToChecklist(n);
    assert(n.isChecklist);
    assert(n.checklist.length == 3);
    assert(checklistDoneCount(n) == 1);
    assert(n.checklist[0].done && n.checklist[0].text == "Ship dew");
    assert(!n.checklist[1].done && n.checklist[1].text == "Ship notorious");
    convertChecklistToNote(n);
    assert(!n.isChecklist);
    assert(n.bodyText.canFind("- [x] Ship dew"));
    assert(n.bodyText.canFind("- [ ] Plain item"));
}
