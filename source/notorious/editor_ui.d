/// Note + interactive Checklist + Canvas studio editor with PieceTable, Lucide toolbar, and popovers.
module notorious.editor_ui;

import std.algorithm : clamp;
import std.conv : to;
import std.format : format;
import std.string : strip;
import std.uuid : randomUUID;
import dew;
import dui;
import dui.anim;
import dui.color_picker;
import dui.font_size_picker;
import dui.icons_lucide;
import dui.mode_toggle;
import dui.overlay;
import dui.segmented_group;
import dui.split_button;
import text_engine;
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
    PieceTable pieceTable;
    IncrementalAstCache astCache;
    size_t astNodeCount;
    TextEditState bodyEditState;
    TextEditState canvasBlockEditState;
    ColorPickerState colorPicker;
    FontSizePickerState fontSizePicker;

    State!string title = State!string("");
    State!string folder = State!string("Inbox");
    State!string bodyText = State!string("");
    State!string newChecklistText = State!string("");
    State!string canvasQuickText = State!string("");
    State!string activeCanvasTextVal = State!string("");
    State!string status = State!string("");
    State!int fontSize = State!int(14);
    State!bool bold = State!bool(false);
    size_t activeCanvasTextIdx = size_t.max;
    bool dirty;

    void delegate() @safe onBack;
    void delegate() @safe onSaved;
    void delegate(string deletedId) @safe onDeleted;
    void delegate(NoteDoc doc) @safe onPopOutSticky;
    void delegate() @safe onSettingsChanged;
}

private void ensureEditorHelpers(ref EditorState st) @trusted
{
    if (st.bodyEditState is null)
        st.bodyEditState = textEditStateFor("notorious-body", st.bodyText.value.length);
    if (st.canvasBlockEditState is null)
        st.canvasBlockEditState = textEditStateFor("notorious-canvas-block", st.activeCanvasTextVal.value.length);
    if (st.colorPicker is null)
        st.colorPicker = new ColorPickerState();
    if (st.fontSizePicker is null)
        st.fontSizePicker = new FontSizePickerState(st.fontSize.value);
    if (st.pieceTable is null)
        st.pieceTable = new PieceTable(st.bodyText.value);
    if (st.astCache is null)
        st.astCache = new IncrementalAstCache();
}

void selectCanvasTextBlock(ref EditorState st, size_t idx) @trusted
{
    ensureEditorHelpers(st);
    if (st.activeCanvasTextIdx < st.doc.canvasTexts.length)
    {
        if (st.doc.canvasTexts[st.activeCanvasTextIdx].text != st.activeCanvasTextVal.value)
        {
            st.doc.canvasTexts[st.activeCanvasTextIdx].text = st.activeCanvasTextVal.value;
            st.dirty = true;
        }
    }
    if (idx < st.doc.canvasTexts.length)
    {
        st.activeCanvasTextIdx = idx;
        st.activeCanvasTextVal = st.doc.canvasTexts[idx].text;
        st.canvasBlockEditState.setCaret(st.doc.canvasTexts[idx].text.length, false, st.doc.canvasTexts[idx].text);
    }
    else
    {
        st.activeCanvasTextIdx = size_t.max;
        st.activeCanvasTextVal = "";
    }
}

void syncFromDoc(ref EditorState st) @trusted
{
    ensureEditorHelpers(st);
    st.title = st.doc.title;
    st.folder = st.doc.folder.length ? st.doc.folder : "Inbox";
    if (st.doc.mode == NoteMode.canvas && !st.doc.canvasTexts.length && st.doc.bodyText.strip.length)
        convertTextToCanvas(st.doc);
    st.bodyText = st.doc.bodyText;
    st.pieceTable = new PieceTable(st.doc.bodyText);
    st.bodyEditState.setCaret(st.doc.bodyText.length, false, st.doc.bodyText);
    if (st.doc.mode == NoteMode.canvas && st.doc.canvasTexts.length)
    {
        st.activeCanvasTextIdx = 0;
        st.activeCanvasTextVal = st.doc.canvasTexts[0].text;
        st.canvasBlockEditState.setCaret(st.doc.canvasTexts[0].text.length, false, st.doc.canvasTexts[0].text);
    }
    else
    {
        st.activeCanvasTextIdx = size_t.max;
        st.activeCanvasTextVal = "";
    }
    if (st.doc.spans.length && st.doc.spans[0].fontSize >= 8f)
    {
        const sz = clamp(cast(int) st.doc.spans[0].fontSize, 8, 72);
        st.fontSize = sz;
        st.fontSizePicker.customSizeInput = to!string(sz);
    }
    const astRoot = st.astCache.updateAndPrune(st.doc.bodyText, PruneConfig.init);
    st.astNodeCount = astRoot.children.length;
    st.dirty = false;
}

bool isEditorDirty(const ref EditorState st) @safe
{
    if (st.dirty)
        return true;
    auto wantTitle = st.title.value.length ? st.title.value : "Untitled";
    auto curTitle = st.doc.title.length ? st.doc.title : "Untitled";
    if (wantTitle != curTitle)
        return true;
    auto wantFolder = st.folder.value.strip.length ? st.folder.value.strip : "Inbox";
    auto curFolder = st.doc.folder.length ? st.doc.folder : "Inbox";
    if (wantFolder != curFolder)
        return true;
    if (st.doc.mode != NoteMode.canvas && !st.doc.isChecklist && st.bodyText.value != st.doc.bodyText)
        return true;
    if (st.doc.mode == NoteMode.canvas && st.activeCanvasTextIdx < st.doc.canvasTexts.length)
    {
        if (st.activeCanvasTextVal.value != st.doc.canvasTexts[st.activeCanvasTextIdx].text)
            return true;
    }
    return false;
}

void syncToDoc(ref EditorState st) @trusted
{
    ensureEditorHelpers(st);
    auto wantTitle = st.title.value.length ? st.title.value : "Untitled";
    if (st.doc.title != wantTitle)
    {
        st.doc.title = wantTitle;
        st.dirty = true;
    }
    auto wantFolder = st.folder.value.strip.length ? st.folder.value.strip : "Inbox";
    if (st.doc.folder != wantFolder)
    {
        st.doc.folder = wantFolder;
        st.dirty = true;
    }
    if (st.doc.mode == NoteMode.canvas)
    {
        if (st.activeCanvasTextIdx < st.doc.canvasTexts.length
            && st.doc.canvasTexts[st.activeCanvasTextIdx].text != st.activeCanvasTextVal.value)
        {
            st.doc.canvasTexts[st.activeCanvasTextIdx].text = st.activeCanvasTextVal.value;
            st.dirty = true;
        }
        if (canRevertToText(st.doc))
        {
            import std.array : appender;
            auto ap = appender!string();
            foreach (i, ref ct; st.doc.canvasTexts)
            {
                if (i)
                    ap.put("\n\n");
                ap.put(ct.text);
            }
            st.doc.bodyText = ap.data;
        }
    }
    else if (!st.doc.isChecklist)
    {
        if (st.doc.bodyText != st.bodyText.value)
            st.dirty = true;
        st.doc.bodyText = st.bodyText.value;
        if (st.pieceTable.text() != st.doc.bodyText)
            st.pieceTable = new PieceTable(st.doc.bodyText);
        st.astCache.markDirty();
        const astRoot = st.astCache.updateAndPrune(st.doc.bodyText, PruneConfig.init);
        st.astNodeCount = astRoot.children.length;
    }
}

void pushUndo(ref EditorState st) @trusted
{
    syncToDoc(st);
    st.undo.push(st.doc);
}

bool doUndo(ref EditorState st) @trusted
{
    syncToDoc(st);
    if (!st.undo.popUndo(st.doc))
        return false;
    syncFromDoc(st);
    st.dirty = true;
    st.status = "Undid last change";
    return true;
}

bool doRedo(ref EditorState st) @trusted
{
    syncToDoc(st);
    if (!st.undo.popRedo(st.doc))
        return false;
    syncFromDoc(st);
    st.dirty = true;
    st.status = "Redid change";
    return true;
}

void switchToCanvas(ref EditorState st) @trusted
{
    if (st.doc.mode == NoteMode.canvas)
        return;
    pushUndo(st);
    if (st.doc.isChecklist)
        convertChecklistToNote(st.doc);
    syncToDoc(st);
    convertTextToCanvas(st.doc);
    if (st.doc.canvasTexts.length)
    {
        st.activeCanvasTextIdx = 0;
        st.activeCanvasTextVal = st.doc.canvasTexts[0].text;
        st.canvasBlockEditState.setCaret(st.doc.canvasTexts[0].text.length, false, st.doc.canvasTexts[0].text);
    }
    st.dirty = true;
    st.status = "Canvas mode — Click any text block to edit inline (Undo reverts until diagram shapes exist)";
}

void switchToText(ref EditorState st, NoteMode targetMode = NoteMode.text) @trusted
{
    const wasCanvas = st.doc.mode == NoteMode.canvas;
    const prevMode = st.doc.mode;
    if (wasCanvas)
    {
        syncToDoc(st);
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
    if (prevMode != targetMode)
        st.dirty = true;
    st.status = targetMode == NoteMode.doc ? "Doc mode" : "Plain note mode";
}

void toggleChecklistConversion(ref EditorState st) @trusted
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

void addChecklistItem(ref EditorState st) @trusted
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

void toggleChecklistItem(ref EditorState st, size_t idx) @trusted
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

void removeChecklistItem(ref EditorState st, size_t idx) @trusted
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

void copyAsHtml(ref EditorState st) @trusted
{
    syncToDoc(st);
    auto html = toHtmlFragment(st.doc);
    auto plain = st.doc.mode != NoteMode.canvas ? st.doc.bodyText : toMarkdown(st.doc);
    if (copyHtml(html, plain))
        st.status = "Copied HTML (no sticky background)";
    else
        st.status = "Clipboard HTML failed; plain text may still be set";
}

void copyAsMarkdown(ref EditorState st) @trusted
{
    syncToDoc(st);
    openCopyAs(st.copyAs);
    st.status = "Copy as…";
}

void saveNoteIfDirty(ref EditorState st) @trusted
{
    if (!isEditorDirty(st))
        return;
    saveNote(st);
}

void saveNote(ref EditorState st) @trusted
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
    st.dirty = false;
    if (st.store !is null)
        st.store.save(st.doc);
    st.status = "Saved";
    if (st.onSaved !is null)
        st.onSaved();
}

void cycleBackground(ref EditorState st) @trusted
{
    pushUndo(st);
    size_t idx = 0;
    foreach (i, c; defaultStickyColors)
    {
        if ((c.light.r == st.doc.background.r && c.light.g == st.doc.background.g && c.light.b == st.doc.background.b)
            || (c.dark.r == st.doc.background.r && c.dark.g == st.doc.background.g && c.dark.b == st.doc.background.b))
        {
            idx = (i + 1) % defaultStickyColors.length;
            break;
        }
    }
    st.doc.background = defaultStickyColors[idx].light;
    st.dirty = true;
    saveNote(st);
    st.status = "Sticky color: " ~ defaultStickyColors[idx].name;
}

/// Insert Markdown prefix/snippet at live caret or wrap selected text cleanly via PieceTable & TextEditState.
private void insertAtCaret(ref EditorState st, string prefix, string placeholder = "", string suffix = "") @trusted
{
    ensureEditorHelpers(st);
    pushUndo(st);
    auto cur = st.bodyText.value;
    if (st.bodyEditState.hasSelection())
    {
        size_t lo, hi;
        st.bodyEditState.selectionRange(lo, hi);
        const sel = lo <= hi && hi <= cur.length ? cur[lo .. hi] : "";
        const replacement = prefix ~ sel ~ suffix;
        st.bodyText = st.bodyEditState.insertText(cur, replacement);
    }
    else
    {
        const insertion = prefix ~ placeholder ~ suffix;
        st.bodyText = st.bodyEditState.insertText(cur, insertion);
    }
    st.doc.bodyText = st.bodyText.value;
    st.pieceTable = new PieceTable(st.doc.bodyText);
    st.astCache.markDirty();
    st.astNodeCount = st.astCache.updateAndPrune(st.doc.bodyText, PruneConfig.init).children.length;
    st.dirty = true;
    st.status = "Formatted";
}

private ClickHandler makeToggleChecklistClick(EditorState* stp, size_t idx) @trusted
{
    return () @trusted { toggleChecklistItem(*stp, idx); };
}

private ClickHandler makeRemoveChecklistClick(EditorState* stp, size_t idx) @trusted
{
    return () @trusted { removeChecklistItem(*stp, idx); };
}

private ClickHandler makeCanvasSelectTextClick(EditorState* stp, size_t idx) @trusted
{
    return () @trusted {
        selectCanvasTextBlock(*stp, idx);
        if (idx < stp.doc.canvasTexts.length)
            stp.status = format("Editing canvas block %s", idx + 1);
    };
}

private ClickHandler makeCanvasDeleteTextClick(EditorState* stp, size_t idx) @trusted
{
    return () @trusted {
        if (idx >= stp.doc.canvasTexts.length || stp.doc.canvasTexts.length <= 1)
            return;
        pushUndo(*stp);
        stp.doc.canvasTexts = stp.doc.canvasTexts[0 .. idx] ~ stp.doc.canvasTexts[idx + 1 .. $];
        const nextIdx = stp.doc.canvasTexts.length ? (idx < stp.doc.canvasTexts.length ? idx : stp.doc.canvasTexts.length - 1) : size_t.max;
        stp.activeCanvasTextIdx = size_t.max;
        selectCanvasTextBlock(*stp, nextIdx);
        stp.dirty = true;
        saveNote(*stp);
    };
}

private ClickHandler makeCanvasDeleteShapeClick(EditorState* stp, size_t idx) @trusted
{
    return () @trusted {
        if (idx >= stp.doc.shapes.length)
            return;
        pushUndo(*stp);
        stp.doc.shapes = stp.doc.shapes[0 .. idx] ~ stp.doc.shapes[idx + 1 .. $];
        stp.dirty = true;
        saveNote(*stp);
    };
}

Widget buildEditor(ref EditorState st, bool isDark = false,
    OverlayManager* overlays = null, AnimationRegistry* anims = null,
    ClickHandler onOpenColorOverlay = null,
    ClickHandler onOpenCopyOverlay = null,
    ClickHandler onOpenFontOverlay = null) @trusted
{
    ensureEditorHelpers(st);
    auto stp = &st;
    Widget[] kids;

    // Row 1: Title | Folder | Ghost Pin | Save | Undo | Redo
    kids ~= HStack(
        VStack(FieldBox(st.title, "Note title…", 34, null, null, "editor-title")).flexGrow(1),
        VStack(FieldBox(st.folder, "Folder", 34, null, null, "editor-folder")).width(116),
        GhostIconButton(st.doc.pinned ? lucidePin() : lucidePinOff(), () @trusted {
            stp.doc.pinned = !stp.doc.pinned;
            stp.dirty = true;
            saveNote(*stp);
        }, st.doc.pinned, 28, 15),
        GhostIconButton(lucideSave(), () @trusted { saveNote(*stp); }, false, 28, 15),
        GhostIconButton(lucideUndo2(), () @trusted { doUndo(*stp); }, false, 28, 15),
        GhostIconButton(lucideRedo2(), () @trusted { doRedo(*stp); }, false, 28, 15),
    ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));

    // Row 2: Mode SegmentedGroup (Plain | Doc | Canvas) | Note<->Checklist slider | ColorPicker | SplitButton Copy | Sticky | Delete
    size_t modeIdx = 0;
    if (st.doc.mode == NoteMode.doc)
        modeIdx = 1;
    else if (st.doc.mode == NoteMode.canvas)
        modeIdx = 2;

    SegmentedGroupStyle segStyle;
    segStyle.uniformWidth = false;
    segStyle.itemPaddingX = 5f;
    segStyle.segmentGap = 2f;
    segStyle.fontSize = 11.5f;

    auto modeGroup = SegmentedButtonGroup(
        "editor-mode",
        [
            SegmentItem("Plain", lucideType(), true),
            SegmentItem("Doc", lucideFileText(), true),
            SegmentItem("Canvas", lucidePaintbrush(), true),
        ],
        modeIdx,
        (size_t i) @trusted {
            if (stp.doc.isChecklist && i != 2)
                toggleChecklistConversion(*stp);
            if (i == 0)
                switchToText(*stp, NoteMode.text);
            else if (i == 1)
                switchToText(*stp, NoteMode.doc);
            else
                switchToCanvas(*stp);
        },
        segStyle,
        anims);

    auto checklistSlider = ModeToggleSlider(
        "note-checklist-slider",
        "Note", lucideFileText(),
        "Checklist", lucideSquareCheck(),
        st.doc.isChecklist,
        (bool wantChecklist) @trusted {
            if (wantChecklist != stp.doc.isChecklist)
                toggleChecklistConversion(*stp);
        },
        anims);

    auto colorBtn = ColorPickerTrigger(
        st.doc.background,
        isDark,
        onOpenColorOverlay !is null ? onOpenColorOverlay : () @trusted { cycleBackground(*stp); });

    auto copySplit = SplitButton(
        lucideCopy(),
        "Copy",
        () @trusted { copyAsHtml(*stp); },
        onOpenCopyOverlay !is null ? onOpenCopyOverlay : () @trusted {
            syncToDoc(*stp);
            openCopyAs(stp.copyAs);
            stp.status = "Copy as…";
        },
        ButtonVariant.bordered,
        overlays !is null && overlays.activeId == "copy-menu");

    auto popOutBtn = GhostIconButton(lucideExternalLink(), () @trusted {
        saveNoteIfDirty(*stp);
        if (stp.onPopOutSticky !is null)
            stp.onPopOutSticky(stp.doc);
    }, false, 28, 15);

    auto delBtn = GhostIconButton(lucideTrash(), () @trusted {
        if (stp.store !is null && stp.doc.id.length)
        {
            auto delId = stp.doc.id;
            stp.store.remove(delId);
            if (stp.onDeleted !is null)
                stp.onDeleted(delId);
        }
    }, false, 28, 15);

    kids ~= HStack(
        modeGroup,
        checklistSlider,
        colorBtn,
        Spacer(),
        copySplit,
        popOutBtn,
        delBtn,
    ).spacing(4).alignItems(AlignItems.Center).width(Length.percent(100));

    // Row 3: Standard Lucide WYSIWYG toolbar + compound [A- | 14 pt ▾ | A+] FontSizeControl
    if (st.doc.mode != NoteMode.canvas && !st.doc.isChecklist)
    {
        auto fontCtrl = FontSizeControl(
            st.fontSize.value,
            (int sz) @trusted {
                stp.fontSize = sz;
                stp.fontSizePicker.customSizeInput = to!string(sz);
                if (stp.onSettingsChanged !is null)
                    stp.onSettingsChanged();
            },
            onOpenFontOverlay !is null ? onOpenFontOverlay : () @trusted {
                const next = clamp(stp.fontSize.value + 2, 8, 72);
                stp.fontSize = next;
            },
            overlays !is null && overlays.activeId == "font-menu");

        kids ~= HStack(
            GhostIconButton(lucideHeading(), () @trusted { insertAtCaret(*stp, "# ", "Heading"); }, false, 26, 14),
            GhostIconButton(lucideBold(), () @trusted { insertAtCaret(*stp, "**", "bold", "**"); }, st.bold.value, 26, 14),
            GhostIconButton(lucideItalic(), () @trusted { insertAtCaret(*stp, "*", "italic", "*"); }, false, 26, 14),
            GhostIconButton(lucideList(), () @trusted { insertAtCaret(*stp, "- ", "List item"); }, false, 26, 14),
            GhostIconButton(lucideListTodo(), () @trusted { insertAtCaret(*stp, "- [ ] ", "Task"); }, false, 26, 14),
            GhostIconButton(lucideCode(), () @trusted { insertAtCaret(*stp, "`", "code", "`"); }, false, 26, 14),
            GhostIconButton(lucideQuote(), () @trusted { insertAtCaret(*stp, "> ", "Quote"); }, false, 26, 14),
            GhostIconButton(lucideLink(), () @trusted { insertAtCaret(*stp, "[", "title", "](https://)"); }, false, 26, 14),
            Separator(true),
            fontCtrl,
            Spacer(),
            Label(st.doc.lineEnding == LineEnding.lf ? "LF · UTF-8" : "CRLF · UTF-8", LabelStyle.caption),
        ).spacing(4).alignItems(AlignItems.Center).width(Length.percent(100));
    }

    const noteBg = resolveStickyThemeColor(st.doc.background, isDark);
    const noteFg = contrastTextFor(noteBg);

    if (st.copyAs.sourceFormatId.value.length)
    {
        kids ~= Container(buildSourceEditor(st.doc, st.copyAs, st.status, (float _) @trusted {
            if (stp.onSettingsChanged !is null)
                stp.onSettingsChanged();
        }))
            .flexGrow(1).width(Length.percent(100));
    }
    else if (st.doc.isChecklist)
    {
        Widget[] chkRows;
        foreach (i, item; st.doc.checklist)
        {
            chkRows ~= HStack(
                CheckBox(item.text.length ? item.text : "(empty task)", item.done)
                    .flexGrow(1)
                    .onClick(makeToggleChecklistClick(stp, i)),
                GhostIconButton(lucideTrash(), makeRemoveChecklistClick(stp, i), false, 26, 13),
            ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));
        }
        auto addBar = HStack(
            VStack(FieldBox(st.newChecklistText, "Add checklist item (Enter)…", 34,
                () @trusted { addChecklistItem(*stp); }, null, "checklist-add-input")).flexGrow(1),
            StyledButton("Add", ButtonVariant.accent, () @trusted { addChecklistItem(*stp); }),
        ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
        kids ~= Card(
            HStack(
                Label(format("Checklist (%s/%s done)", checklistDoneCount(st.doc), st.doc.checklist.length), LabelStyle.headline),
                Spacer(),
                Label("Convert back to Note anytime via slider above", LabelStyle.caption),
            ).width(Length.percent(100)),
            addBar,
            ScrollArea_("checklist-items", LongCol(chkRows, 6)),
        ).flexGrow(1);
    }
    else if (st.doc.mode != NoteMode.canvas)
    {
        kids ~= boundTextArea(st.bodyText, "Write your note (Markdown / plain text)…", 160f,
                st.bodyEditState, "notorious-body")
            .background(noteBg)
            .color(noteFg)
            .fontSize(cast(float) st.fontSize.value)
            .bold(st.bold.value)
            .width(Length.percent(100))
            .flexGrow(1);
    }
    else
    {
        if (st.doc.canvasTexts.length && st.activeCanvasTextIdx >= st.doc.canvasTexts.length)
            selectCanvasTextBlock(st, 0);

        Widget[] canvasKids;
        foreach (i, ct; st.doc.canvasTexts)
        {
            const bool editing = i == st.activeCanvasTextIdx;
            const float blockFs = ct.fontSize > 0 ? ct.fontSize : cast(float) st.fontSize.value;
            if (editing)
            {
                Widget[] hdr = [
                    Label(format("Text Block %s (editing)", i + 1), LabelStyle.caption).color(noteFg),
                    Spacer(),
                ];
                if (st.doc.canvasTexts.length > 1)
                    hdr ~= GhostIconButton(lucideTrash(), makeCanvasDeleteTextClick(stp, i), false, 22, 12);

                canvasKids ~= hintSurface(
                    VStack(
                        HStack(hdr).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
                        boundTextArea(st.activeCanvasTextVal, "Edit text block…", 88f,
                                st.canvasBlockEditState, "canvas-block-" ~ ct.id)
                            .background(noteBg)
                            .color(noteFg)
                            .fontSize(blockFs)
                            .bold(ct.bold)
                            .width(Length.percent(100))
                    ).spacing(4).padding(8).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                    SurfaceRole.highlightTarget, true, 6f);
            }
            else
            {
                auto label = ct.text.length ? ct.text : "(empty text block — click to edit)";
                canvasKids ~= hintSurface(
                    HStack(
                        Text(label).fontSize(blockFs).bold(ct.bold).color(noteFg).wrap(true).flexGrow(1),
                        Label("Click to edit", LabelStyle.caption).color(noteFg),
                    )
                        .spacing(8)
                        .paddingXY(10, 8)
                        .width(Length.percent(100))
                        .alignItems(AlignItems.Center)
                        .focusable(true)
                        .touchFriendly(true)
                        .cursor(CursorShape.Pointer)
                        .onClick(makeCanvasSelectTextClick(stp, i)),
                    SurfaceRole.none, true, 6f);
            }
        }
        foreach (j, sh; st.doc.shapes)
        {
            canvasKids ~= hintSurface(
                HStack(
                    Icon(lucideLayers(), 14),
                    Text(format("[%s] %s", sh.kind, sh.label)).fontSize(12).color(noteFg).flexGrow(1),
                    GhostIconButton(lucideTrash(), makeCanvasDeleteShapeClick(stp, j), false, 22, 12)
                ).spacing(6).paddingXY(10, 6).width(Length.percent(100)).alignItems(AlignItems.Center),
                SurfaceRole.card, true, 6f);
        }
        auto canvasToolbar = HStack(
            VStack(FieldBox(st.canvasQuickText, "Canvas note text…", 30, () @trusted {
                auto t = stp.canvasQuickText.value.strip;
                if (!t.length) return;
                pushUndo(*stp);
                stp.doc.canvasTexts ~= CanvasText(randomUUID().toString, t, 28,
                    cast(float)(28 + stp.doc.canvasTexts.length * 28), cast(float) stp.fontSize.value);
                stp.canvasQuickText = "";
                selectCanvasTextBlock(*stp, stp.doc.canvasTexts.length - 1);
                stp.dirty = true;
                saveNote(*stp);
            }, null, "canvas-add-text")).flexGrow(1),
            StyledButton("+ Text Block", ButtonVariant.secondary, () @trusted {
                auto t = stp.canvasQuickText.value.strip;
                pushUndo(*stp);
                stp.doc.canvasTexts ~= CanvasText(randomUUID().toString,
                    t.length ? t : "Canvas text", 28,
                    cast(float)(28 + stp.doc.canvasTexts.length * 28), cast(float) stp.fontSize.value);
                stp.canvasQuickText = "";
                selectCanvasTextBlock(*stp, stp.doc.canvasTexts.length - 1);
                stp.dirty = true;
                saveNote(*stp);
            }),
            StyledButton("+ Box Shape", ButtonVariant.bordered, () @trusted {
                pushUndo(*stp);
                stp.doc.shapes ~= CanvasShape(randomUUID().toString, "rect", 32, 32, 160, 64, "Diagram Node");
                stp.dirty = true;
                saveNote(*stp);
            }),
        ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center);

        kids ~= VStack(
            canvasToolbar,
            Canvas(
                ScrollArea_("canvas-items",
                    VStack(canvasKids).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            )
                .showGrid(true)
                .background(noteBg)
                .width(Length.percent(100))
                .flexGrow(1)
                .padding(12)
                .spacing(8)
        ).spacing(6).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }

    if (st.copyAs.open.value)
        kids ~= buildCopyAsModal(st.doc, st.copyAs, st.status);

    kids ~= HStack(
        Label(st.status.value.length ? st.status.value : "Ready", LabelStyle.caption),
        Spacer(),
        Label(format("%s chars · %s ast nodes",
            st.doc.isChecklist ? st.doc.checklist.length : st.bodyText.value.length,
            st.astNodeCount), LabelStyle.caption),
    ).width(Length.percent(100));

    return VStack(kids)
        .spacing(8)
        .padding(12)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

void handleEditorShortcut(ref EditorState st, KeyEvent ev) @trusted
{
    if (ev.phase != KeyPhase.Down)
        return;
    ensureEditorHelpers(st);
    if (ev.ctrl && ev.shift && (ev.key == "c" || ev.key == "C"))
    {
        syncToDoc(st);
        openCopyAs(st.copyAs);
        st.status = "Copy as…";
        return;
    }
    if (ev.ctrl && !ev.shift && (ev.key == "c" || ev.key == "C"))
    {
        if (st.bodyEditState !is null && st.bodyEditState.hasSelection())
        {
            size_t lo, hi;
            st.bodyEditState.selectionRange(lo, hi);
            const cur = st.bodyText.value;
            const sel = lo <= hi && hi <= cur.length ? cur[lo .. hi] : "";
            if (copyText(sel))
                st.status = "Copied selected text";
            return;
        }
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
