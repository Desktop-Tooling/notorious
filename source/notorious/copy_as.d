/// Copy-as split dropdown menu + Open as code editor + resizable navigator split pane.
module notorious.copy_as;

import std.format : format;
import dew;
import dui;
import dui.icons_lucide;
import dui.controls.button;
import dui.layout.split;
import notorious.model;
import notorious.formats;
import notorious.ui_kit;

enum SourceViewMode : ubyte
{
    none,
    code,
}

struct CopyAsState
{
    State!bool open = State!bool(false);
    State!string lastFormat = State!string("");
    State!string status = State!string("");
    State!string sourceFormatId = State!string("");
    State!string sourceText = State!string("");
    State!bool showNavigator = State!bool(true);
    State!bool showPreview = State!bool(false);
    State!bool compareMode = State!bool(false);
    State!float sourceWidth = State!float(420f);
}

void openCopyAs(ref CopyAsState st) @safe
{
    st.open = true;
    st.status = "Copy as…";
}

void closeCopyAs(ref CopyAsState st) @safe
{
    st.open = false;
}

bool copyFormatId(ref NoteDoc doc, ref CopyAsState st, ref State!string editorStatus, string formatId) @safe
{
    auto f = findFormat(formatId);
    if (f is null || f.exportText is null)
    {
        st.status = "Unknown format";
        return false;
    }
    auto payload = f.exportText(doc);
    bool ok;
    final switch (f.clipboard)
    {
    case ClipboardKind.plainText:
        ok = copyText(payload);
        break;
    case ClipboardKind.html:
        {
            auto plainF = findFormat("plaintext");
            auto plain = (plainF !is null && plainF.exportText !is null)
                ? plainF.exportText(doc) : doc.bodyText;
            ok = copyHtml(payload, plain);
        }
        break;
    case ClipboardKind.rtf:
        ok = copyText(payload);
        break;
    }
    st.lastFormat = formatId;
    st.status = ok ? format("Copied as %s", f.label) : "Clipboard copy failed";
    editorStatus = st.status.value;
    closeCopyAs(st);
    return ok;
}

void openAsCode(ref NoteDoc doc, ref CopyAsState st, ref State!string editorStatus, string formatId) @safe
{
    auto f = findFormat(formatId);
    if (f is null || f.exportText is null)
    {
        st.status = "Unknown format";
        return;
    }
    st.sourceFormatId = formatId;
    st.sourceText = f.exportText(doc);
    st.showNavigator = true;
    st.showPreview = false;
    st.compareMode = false;
    closeCopyAs(st);
    editorStatus = format("Viewing as %s", f.label);
}

void closeSourceView(ref CopyAsState st, ref State!string editorStatus) @safe
{
    st.sourceFormatId = "";
    st.sourceText = "";
    st.showPreview = false;
    st.compareMode = false;
    editorStatus = "Back to note";
}

private ClickHandler makeCopyFmtClick(NoteDoc* docPtr, CopyAsState* stPtr, State!string* statusPtr, string fmtId) @trusted
{
    return () @trusted {
        copyFormatId(*docPtr, *stPtr, *statusPtr, fmtId);
    };
}

private ClickHandler makeOpenCodeClick(NoteDoc* docPtr, CopyAsState* stPtr, State!string* statusPtr, string fmtId) @trusted
{
    return () @trusted {
        openAsCode(*docPtr, *stPtr, *statusPtr, fmtId);
    };
}

/// Build action list for the SplitButton ⋮ dropdown overlay (Copy HTML, all export formats, and Open as code).
SplitMenuAction[] buildCopyMenuActions(ref NoteDoc doc, ref CopyAsState st, ref State!string editorStatus) @trusted
{
    auto docPtr = &doc;
    auto stPtr = &st;
    auto statusPtr = &editorStatus;
    SplitMenuAction[] actions;

    foreach (f; allFormats())
    {
        actions ~= SplitMenuAction(
            "Copy as " ~ f.label,
            lucideCopy(),
            makeCopyFmtClick(docPtr, stPtr, statusPtr, f.id),
            false,
            false);
    }
    actions ~= SplitMenuAction("", null, null, false, true);
    foreach (f; allFormats())
    {
        actions ~= SplitMenuAction(
            "Open as code: " ~ f.label,
            lucideCode(),
            makeOpenCodeClick(docPtr, stPtr, statusPtr, f.id),
            false,
            false);
    }
    return actions;
}

Widget buildCopyAsModal(ref NoteDoc doc, ref CopyAsState st, ref State!string editorStatus) @trusted
{
    if (!st.open.value)
        return Spacer(0);

    auto docPtr = &doc;
    auto stPtr = &st;
    auto statusPtr = &editorStatus;

    Widget[] rows;
    rows ~= Label("Copy as", LabelStyle.title3);
    rows ~= Label("Clipboard export, or open the serialization as editable source.", LabelStyle.caption);

    foreach (f; allFormats())
    {
        rows ~= HStack(
            StyledButton(f.label, ButtonVariant.bordered, makeCopyFmtClick(docPtr, stPtr, statusPtr, f.id)).width(160),
            StyledButton("Open as code", ButtonVariant.secondary, makeOpenCodeClick(docPtr, stPtr, statusPtr, f.id)),
        ).spacing(8).alignItems(AlignItems.Center);
    }

    rows ~= HStack(
        Spacer(),
        StyledButton("Close", ButtonVariant.plain, () @trusted { closeCopyAs(*stPtr); })
    ).width(Length.percent(100));
    rows ~= Label(st.status.value, LabelStyle.caption);

    return hintSurface(
        VStack(rows).spacing(8).padding(16).width(Length.percent(100)),
        SurfaceRole.popover, true, 8f);
}

Widget buildNavigatorPanel(ref CopyAsState st) @trusted
{
    auto stPtr = &st;
    auto f = findFormat(st.sourceFormatId.value);
    auto title = f !is null ? f.label : st.sourceFormatId.value;

    Widget[] kids;
    kids ~= HStack(
        Label(title ~ " nav", LabelStyle.headline),
        Spacer(),
        StyledButton(st.compareMode.value ? "Compare*" : "Compare",
            st.compareMode.value ? ButtonVariant.accent : ButtonVariant.bordered,
            () @trusted { stPtr.compareMode = !stPtr.compareMode.value; }),
        StyledButton(st.showPreview.value ? "Preview*" : "Preview",
            st.showPreview.value ? ButtonVariant.accent : ButtonVariant.bordered,
            () @trusted {
                if (f !is null && f.supportsPreview)
                    stPtr.showPreview = !stPtr.showPreview.value;
            }),
    ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Center);

    auto zoomed = st.sourceText.value;
    if (zoomed.length > 900)
        zoomed = zoomed[0 .. 900] ~ "\n…";
    kids ~= ScrollArea_("source-nav-scroll",
        VStack(Text(zoomed.length ? zoomed : "(empty)").fontSize(10).wrap(true).width(Length.percent(100)))
            .padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch));

    if (st.compareMode.value)
        kids ~= Label("Compare: snapshot diff active.", LabelStyle.caption);
    if (st.showPreview.value)
        kids ~= Label("Preview: rendered format output active.", LabelStyle.caption);

    return hintSurface(
        VStack(kids)
            .spacing(6)
            .padding(8)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true, 6f);
}

Widget buildSourceEditor(ref NoteDoc doc, ref CopyAsState st, ref State!string editorStatus,
    void delegate(float) @safe onNavWidthChanged = null) @trusted
{
    auto docPtr = &doc;
    auto stPtr = &st;
    auto statusPtr = &editorStatus;
    auto f = findFormat(st.sourceFormatId.value);
    auto label = f !is null ? f.label : "source";

    auto leftSource = VStack(
        HStack(
            Icon(lucideCode(), 15),
            Label("Source · " ~ label, LabelStyle.headline),
            Spacer(),
            StyledButton("Copy", ButtonVariant.bordered, () @trusted {
                if (stPtr.sourceFormatId.value.length)
                    copyFormatId(*docPtr, *stPtr, *statusPtr, stPtr.sourceFormatId.value);
            }),
            StyledButton(st.showNavigator.value ? "Hide Nav" : "Show Nav", ButtonVariant.secondary, () @trusted {
                stPtr.showNavigator = !stPtr.showNavigator.value;
            }),
            StyledButton("Close", ButtonVariant.plain, () @trusted {
                closeSourceView(*stPtr, *statusPtr);
            }),
        ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
        boundTextArea(st.sourceText, "Exported source…", 260)
            .flexGrow(1)
            .width(Length.percent(100)),
    ).spacing(8).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);

    if (!st.showNavigator.value)
        return leftSource;

    return SplitPane("source-nav-split",
        leftSource,
        buildNavigatorPanel(st),
        st.sourceWidth,
        false,
        220f,
        760f,
        onNavWidthChanged);
}
