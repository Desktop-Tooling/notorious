/// Note + interactive Checklist + Canvas editor with format toolbar & Copy-as adapters.
module notorious.editor_ui;

import std.format : format;
import std.string : strip;
import std.uuid : randomUUID;
import dew;
import dui;
import notorious.model;
import notorious.store;
import notorious.markdown;
import notorious.html_export;
import notorious.formats;
import notorious.copy_as;
import notorious.ui_kit;

struct EditorState
{
    NoteStore* store;
    NoteDoc doc;
    UndoStack!NoteDoc undo;
    CopyAsState copyAs;
    State!string title = State!string("");
    State!string folder = State!string("Inbox");
    State!string bodyText = State!string("");
    State!string newChecklistText = State!string("");
    State!string status = State!string("");
    State!int fontSize = State!int(14);
    State!bool bold = State!bool(false);
    void delegate() @safe onBack;
    void delegate() @safe onSaved;
    void delegate(string deletedId) @safe onDeleted;
    void delegate(NoteDoc doc) @safe onPopOutSticky;
}

void syncFromDoc(ref EditorState st) @safe
{
    st.title = st.doc.title;
    st.folder = st.doc.folder.length ? st.doc.folder : "Inbox";
    st.bodyText = st.doc.bodyText;
}

void syncToDoc(ref EditorState st) @safe
{
    st.doc.title = st.title.value.length ? st.title.value : "Untitled";
    st.doc.folder = st.folder.value.strip.length ? st.folder.value.strip : "Inbox";
    if (st.doc.mode != NoteMode.canvas && !st.doc.isChecklist)
        st.doc.bodyText = st.bodyText.value;
}

void pushUndo(ref EditorState st) @safe
{
    syncToDoc(st);
    st.undo.push(st.doc);
}

bool doUndo(ref EditorState st) @safe
{
    syncToDoc(st);
    if (!st.undo.popUndo(st.doc))
        return false;
    syncFromDoc(st);
    st.status = "Undid last change";
    return true;
}

bool doRedo(ref EditorState st) @safe
{
    syncToDoc(st);
    if (!st.undo.popRedo(st.doc))
        return false;
    syncFromDoc(st);
    st.status = "Redid change";
    return true;
}

void switchToCanvas(ref EditorState st) @safe
{
    if (st.doc.mode == NoteMode.canvas)
        return;
    pushUndo(st);
    if (st.doc.isChecklist)
        convertChecklistToNote(st.doc);
    syncToDoc(st);
    convertTextToCanvas(st.doc);
    st.status = "Canvas mode — Undo reverts until you add shapes";
}

void switchToText(ref EditorState st, NoteMode targetMode = NoteMode.text) @safe
{
    if (st.doc.mode == NoteMode.canvas)
    {
        if (!canRevertToText(st.doc))
        {
            st.status = "Locked in canvas: diagram shapes present (Undo may still help)";
            return;
        }
        pushUndo(st);
        if (!convertCanvasToText(st.doc))
        {
            st.status = "Could not convert canvas -> text";
            return;
        }
    }
    st.doc.mode = targetMode;
    syncFromDoc(st);
    st.status = targetMode == NoteMode.doc ? "Doc mode (CentrMark)" : "Plain note mode";
}

void toggleChecklistConversion(ref EditorState st) @safe
{
    pushUndo(st);
    syncToDoc(st);
    if (st.doc.isChecklist)
    {
        convertChecklistToNote(st.doc);
        syncFromDoc(st);
        st.status = "Converted checklist -> note";
    }
    else
    {
        if (st.doc.mode == NoteMode.canvas)
            switchToText(st, NoteMode.text);
        convertNoteToChecklist(st.doc);
        st.status = "Converted note -> checklist";
    }
    if (st.store !is null)
        st.store.save(st.doc);
    if (st.onSaved !is null)
        st.onSaved();
}

void addChecklistItem(ref EditorState st) @safe
{
    auto txt = st.newChecklistText.value.strip;
    if (!txt.length)
        return;
    pushUndo(st);
    st.doc.isChecklist = true;
    st.doc.checklist ~= ChecklistItem(randomUUID().toString, txt, false);
    st.newChecklistText = "";
    if (st.store !is null)
        st.store.save(st.doc);
    st.status = "Added task";
    if (st.onSaved !is null)
        st.onSaved();
}

void toggleChecklistItem(ref EditorState st, size_t idx) @safe
{
    if (idx >= st.doc.checklist.length)
        return;
    pushUndo(st);
    st.doc.checklist[idx].done = !st.doc.checklist[idx].done;
    if (st.store !is null)
        st.store.save(st.doc);
    st.status = st.doc.checklist[idx].done ? "Completed item" : "Reopened item";
    if (st.onSaved !is null)
        st.onSaved();
}

void removeChecklistItem(ref EditorState st, size_t idx) @safe
{
    if (idx >= st.doc.checklist.length)
        return;
    pushUndo(st);
    st.doc.checklist = st.doc.checklist[0 .. idx] ~ st.doc.checklist[idx + 1 .. $];
    if (st.store !is null)
        st.store.save(st.doc);
    st.status = "Removed item";
    if (st.onSaved !is null)
        st.onSaved();
}

void copyAsHtml(ref EditorState st) @safe
{
    syncToDoc(st);
    auto html = toHtmlFragment(st.doc);
    auto plain = st.doc.mode != NoteMode.canvas ? st.doc.bodyText : toMarkdown(st.doc);
    if (copyHtml(html, plain))
        st.status = "Copied HTML (no sticky background)";
    else
        st.status = "Clipboard HTML failed; plain text may still be set";
}

void copyAsMarkdown(ref EditorState st) @safe
{
    syncToDoc(st);
    openCopyAs(st.copyAs);
    st.status = "Copy as…";
}

void saveNote(ref EditorState st) @safe
{
    syncToDoc(st);
    if (st.doc.mode != NoteMode.canvas && !st.doc.isChecklist && (st.bold.value || st.fontSize.value != 14))
    {
        TextSpan sp;
        sp.start = 0;
        sp.end = st.doc.bodyText.length;
        sp.bold = st.bold.value;
        sp.fontSize = cast(float) st.fontSize.value;
        st.doc.spans = [sp];
    }
    if (st.store !is null)
        st.store.save(st.doc);
    st.status = "Saved";
    if (st.onSaved !is null)
        st.onSaved();
}

void cycleBackground(ref EditorState st) @safe
{
    static immutable ColorRgba[] palette = [
        ColorRgba.rgb(255, 249, 196),
        ColorRgba.rgb(200, 230, 255),
        ColorRgba.rgb(220, 255, 220),
        ColorRgba.rgb(255, 220, 230),
        ColorRgba.rgb(245, 245, 248),
    ];
    pushUndo(st);
    size_t idx = 0;
    foreach (i, c; palette)
        if (c.r == st.doc.background.r && c.g == st.doc.background.g && c.b == st.doc.background.b)
        {
            idx = (i + 1) % palette.length;
            break;
        }
    st.doc.background = palette[idx];
    st.status = "Sticky color updated";
}

private void appendSnippet(ref EditorState st, string snippet) @safe
{
    pushUndo(st);
    auto cur = st.bodyText.value;
    if (cur.length && cur[$ - 1] != '\n')
        cur ~= "\n";
    st.bodyText = cur ~ snippet;
    st.doc.bodyText = st.bodyText.value;
    st.status = "Inserted snippet";
}

Widget buildEditor(ref EditorState st) @trusted
{
    Widget[] kids;
    kids ~= HStack(
        VStack(FieldBox(st.title, "Note title…", 34)).flexGrow(1),
        VStack(FieldBox(st.folder, "Folder", 34)).width(128),
        StyledButton(st.doc.pinned ? "Pinned" : "Pin",
            st.doc.pinned ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
            st.doc.pinned = !st.doc.pinned;
            saveNote(st);
        }),
        StyledButton("Save", ButtonVariant.accent, () @safe { saveNote(st); }),
        StyledButton("Undo", ButtonVariant.secondary, () @safe { doUndo(st); }),
        StyledButton("Redo", ButtonVariant.secondary, () @safe { doRedo(st); }),
    ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));

    const edPaneW = contentWidth() >= 960f ? (contentWidth() - 540f) : (contentWidth() - 240f);
    kids ~= ButtonWrap(
        [
            StyledButton("Plain", st.doc.mode == NoteMode.text && !st.doc.isChecklist ? ButtonVariant.accent : ButtonVariant.bordered,
                () @safe { switchToText(st, NoteMode.text); }),
            StyledButton("Doc", st.doc.mode == NoteMode.doc && !st.doc.isChecklist ? ButtonVariant.accent : ButtonVariant.bordered,
                () @safe { switchToText(st, NoteMode.doc); }),
            StyledButton("Canvas", st.doc.mode == NoteMode.canvas ? ButtonVariant.accent : ButtonVariant.bordered,
                () @safe { switchToCanvas(st); }),
            StyledButton(st.doc.isChecklist ? "Convert -> Note" : "Convert -> Checklist",
                st.doc.isChecklist ? ButtonVariant.accent : ButtonVariant.secondary,
                () @safe { toggleChecklistConversion(st); }),
            StyledButton("Bg Color", ButtonVariant.bordered, () @safe { cycleBackground(st); }),
            StyledButton("Pop out sticky", ButtonVariant.secondary, () @safe {
                saveNote(st);
                if (st.onPopOutSticky !is null)
                    st.onPopOutSticky(st.doc);
            }),
            StyledButton("Copy HTML", ButtonVariant.secondary, () @safe { copyAsHtml(st); }),
            StyledButton("Copy as…", ButtonVariant.secondary, () @safe {
                syncToDoc(st);
                openCopyAs(st.copyAs);
                st.status = "Copy as…";
            }),
            StyledButton("Delete", ButtonVariant.destructive, () @safe {
                if (st.store !is null && st.doc.id.length)
                {
                    auto delId = st.doc.id;
                    st.store.remove(delId);
                    if (st.onDeleted !is null)
                        st.onDeleted(delId);
                }
            }),
        ],
        [
            "Plain", "Doc", "Canvas",
            st.doc.isChecklist ? "Convert -> Note" : "Convert -> Checklist",
            "Bg Color", "Pop out sticky", "Copy HTML", "Copy as…", "Delete"
        ],
        edPaneW
    );

    if (st.doc.mode != NoteMode.canvas && !st.doc.isChecklist)
    {
        kids ~= ButtonWrap(
            [
                StyledButton("+ Heading", ButtonVariant.plain, () @safe { appendSnippet(st, "# Section\n"); }),
                StyledButton("+ Bullet", ButtonVariant.plain, () @safe { appendSnippet(st, "- Item\n"); }),
                StyledButton("+ Task", ButtonVariant.plain, () @safe { appendSnippet(st, "- [ ] Task\n"); }),
                StyledButton("+ Code", ButtonVariant.plain, () @safe { appendSnippet(st, "```\n\n```\n"); }),
                StyledButton("Bold", st.bold.value ? ButtonVariant.accent : ButtonVariant.bordered,
                    () @safe { st.bold = !st.bold.value; }),
                StyledButton("A−", ButtonVariant.bordered, () @safe {
                    if (st.fontSize.value > 10)
                        st.fontSize = st.fontSize.value - 1;
                }),
                Label(format("%s pt", st.fontSize.value), LabelStyle.secondary),
                StyledButton("A+", ButtonVariant.bordered, () @safe {
                    if (st.fontSize.value < 36)
                        st.fontSize = st.fontSize.value + 1;
                }),
                Label(st.doc.lineEnding == LineEnding.lf ? "LF · UTF-8" : "CRLF · UTF-8", LabelStyle.caption),
            ],
            ["+ Heading", "+ Bullet", "+ Task", "+ Code", "Bold", "A−", "14 pt", "A+", "LF · UTF-8"],
            edPaneW
        );
    }

    if (st.copyAs.sourceFormatId.value.length)
    {
        kids ~= Container(buildSourceEditor(st.doc, st.copyAs, st.status))
            .flexGrow(1).width(Length.percent(100));
    }
    else if (st.doc.isChecklist)
    {
        Widget[] chkRows;
        foreach (i, item; st.doc.checklist)
        {
            const idx = i;
            chkRows ~= HStack(
                CheckBox(item.text.length ? item.text : "(empty task)", item.done)
                    .flexGrow(1)
                    .onClick(() @safe { toggleChecklistItem(st, idx); }),
                StyledButton("Remove", ButtonVariant.plain, () @safe { removeChecklistItem(st, idx); }),
            ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
        }
        auto addBar = HStack(
            VStack(FieldBox(st.newChecklistText, "Add checklist item…", 34)).flexGrow(1),
            StyledButton("Add Item", ButtonVariant.accent, () @safe { addChecklistItem(st); }),
        ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
        kids ~= Card(
            HStack(
                Label(format("Checklist (%s/%s done)", checklistDoneCount(st.doc), st.doc.checklist.length), LabelStyle.headline),
                Spacer(),
                Label("Tip: Convert -> Note turns items back into Markdown - [ ] lines", LabelStyle.caption),
            ).width(Length.percent(100)),
            addBar,
            ScrollArea_("checklist-items", LongCol(chkRows, 6)),
        ).flexGrow(1);
    }
    else if (st.doc.mode != NoteMode.canvas)
    {
        kids ~= boundTextArea(st.bodyText, "Write your note (Markdown / plain text)…")
            .background(st.doc.background)
            .fontSize(cast(float) st.fontSize.value)
            .bold(st.bold.value)
            .width(Length.percent(100))
            .flexGrow(1);
    }
    else
    {
        Widget[] canvasKids;
        foreach (ref ct; st.doc.canvasTexts)
        {
            auto label = ct.text.length ? ct.text : "(empty text)";
            canvasKids ~= Text(label).fontSize(ct.fontSize).bold(ct.bold);
        }
        if (st.doc.shapes.length)
            canvasKids ~= Label(format("%s shape(s) — text reverse locked", st.doc.shapes.length), LabelStyle.caption);
        kids ~= Canvas(canvasKids)
            .showGrid(true)
            .background(st.doc.background)
            .width(Length.percent(100))
            .flexGrow(1)
            .padding(16)
            .spacing(8);
    }

    if (st.copyAs.open.value)
        kids ~= buildCopyAsModal(st.doc, st.copyAs, st.status);

    kids ~= HStack(
        Label(st.status.value.length ? st.status.value : "Ready", LabelStyle.caption),
        Spacer(),
        Label(format("%s chars", st.doc.isChecklist ? st.doc.checklist.length : st.bodyText.value.length), LabelStyle.caption),
    ).width(Length.percent(100));

    return VStack(kids)
        .spacing(8)
        .padding(12)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

void handleEditorShortcut(ref EditorState st, KeyEvent ev) @safe
{
    if (ev.phase != KeyPhase.Down)
        return;
    if (ev.ctrl && ev.shift && (ev.key == "c" || ev.key == "C"))
    {
        syncToDoc(st);
        openCopyAs(st.copyAs);
        st.status = "Copy as…";
        return;
    }
    if (ev.ctrl && !ev.shift && (ev.key == "c" || ev.key == "C"))
    {
        copyAsHtml(st);
        return;
    }
    if (ev.ctrl && (ev.key == "z" || ev.key == "Z"))
    {
        doUndo(st);
        return;
    }
    if (ev.ctrl && (ev.key == "y" || ev.key == "Y"))
    {
        doRedo(st);
        return;
    }
    if (ev.ctrl && (ev.key == "s" || ev.key == "S"))
    {
        saveNote(st);
        return;
    }
}
