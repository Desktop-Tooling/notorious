/// Frameless sticky note window UI and vector brand mark for Notorious.
module notorious.sticky_ui;

import std.algorithm : max;
import std.format : format;
import std.uuid : randomUUID;
import dew;
import dui;
import notorious.model;
import notorious.store;
import notorious.editor_ui;
import notorious.ui_kit;

/// Multi-slot vector glyph for Notorious (24x24 viewBox matching `notorious-glyph.svg`).
static immutable IconGlyph iconNotoriousGlyph = IconGlyph("notorious", 24f, [
    // Back tilted cream sheet outline
    IconLayer(IconColorSlot.fg, false, 1.35f, true, ColorRgba.init, [
        IconPrim.moveTo(3.2f, 4.0f),
        IconPrim.lineTo(15.2f, 1.8f),
        IconPrim.lineTo(17.4f, 6.0f),
        IconPrim.lineTo(5.6f, 16.0f),
        IconPrim.close(),
    ]),
    // Front amber sticky note body with folded bottom-right corner
    IconLayer(IconColorSlot.accent, true, 0f, true, ColorRgba.init, [
        IconPrim.moveTo(5.5f, 5.2f),
        IconPrim.lineTo(21.5f, 5.2f),
        IconPrim.lineTo(21.5f, 16.5f),
        IconPrim.lineTo(16.2f, 22.0f),
        IconPrim.lineTo(5.5f, 22.0f),
        IconPrim.close(),
    ]),
    // Nib & calligraphic ink accent
    IconLayer(IconColorSlot.fg, false, 1.65f, true, ColorRgba.init, [
        IconPrim.moveTo(15.8f, 9.2f),
        IconPrim.lineTo(11.4f, 13.6f),
        IconPrim.line(8.2f, 18.2f, 14.0f, 17.6f),
    ]),
]);

struct StickySession
{
    NoteStore* store;
    NoteDoc doc;
    State!string title = State!string("");
    State!string bodyText = State!string("");
    State!string newChecklistText = State!string("");
    State!int tick = State!int(0);
    bool alwaysOnTop;
    void delegate() @safe onSaved;
    void delegate(string id) @safe onOpenInMain;
    void delegate() @safe onRequestClose;
}

void initStickyFromDoc(ref StickySession st, ref NoteStore store, NoteDoc doc) @trusted
{
    st.store = &store;
    st.doc = doc;
    st.title = doc.title;
    st.bodyText = doc.bodyText;
}

void saveStickyDoc(ref StickySession st) @safe
{
    st.doc.title = st.title.value.length ? st.title.value : "Sticky Note";
    if (!st.doc.isChecklist)
        st.doc.bodyText = st.bodyText.value;
    if (st.store !is null)
        st.store.save(st.doc);
    if (st.onSaved !is null)
        st.onSaved();
}

void cycleStickyColor(ref StickySession st) @safe
{
    static immutable ColorRgba[] palette = [
        ColorRgba.rgb(255, 249, 196),
        ColorRgba.rgb(200, 230, 255),
        ColorRgba.rgb(220, 255, 220),
        ColorRgba.rgb(255, 220, 230),
        ColorRgba.rgb(245, 245, 248),
    ];
    size_t idx = 0;
    foreach (i, c; palette)
        if (c.r == st.doc.background.r && c.g == st.doc.background.g && c.b == st.doc.background.b)
        {
            idx = (i + 1) % palette.length;
            break;
        }
    st.doc.background = palette[idx];
    saveStickyDoc(st);
    st.tick = st.tick.value + 1;
}

void toggleStickyChecklistMode(ref StickySession st) @safe
{
    EditorState tmp;
    tmp.store = st.store;
    tmp.doc = st.doc;
    syncFromDoc(tmp);
    tmp.title = st.title.value;
    tmp.bodyText = st.bodyText.value;
    toggleChecklistConversion(tmp);
    st.doc = tmp.doc;
    st.bodyText = tmp.doc.bodyText;
    st.tick = st.tick.value + 1;
    if (st.onSaved !is null)
        st.onSaved();
}

/// Bind all sticky note interactive State values to `app`.
void bindStickyStates(ref DuiApp app, ref StickySession st) @safe
{
    app.bind(st.title);
    app.bind(st.bodyText);
    app.bind(st.newChecklistText);
    app.bind(st.tick);
}

/// Frameless sticky note surface: ZERO X, max, or min window buttons.
/// Drag strip along the top edge moves the note; right-click or Ctrl+W / Escape manages it.
Widget buildStickyRoot(ref StickySession st, ref DuiApp app) @trusted
{
    const vw = app.dew.width > 0 ? app.dew.width : 340f;
    beginKitBuild(vw);

    auto sp = &st;
    // Header drag strip: no X, min, or max buttons!
    auto header = HStack(
        VectorIcon(&iconNotoriousGlyph, 14),
        VStack(
            FieldBox(st.title, "Sticky title…", 26)
        ).flexGrow(1).alignItems(AlignItems.Stretch),
        StyledButton(st.doc.isChecklist ? "Note" : "List", ButtonVariant.plain, () @safe {
            toggleStickyChecklistMode(*sp);
        }),
        StyledButton("Color", ButtonVariant.plain, () @safe {
            cycleStickyColor(*sp);
        }),
    )
        .spacing(6)
        .paddingXY(8, 6)
        .width(Length.percent(100))
        .height(38f)
        .alignItems(AlignItems.Center)
        .windowDragRegion(true);

    Widget content;
    if (st.doc.isChecklist)
    {
        Widget[] chkRows;
        foreach (i, item; st.doc.checklist)
        {
            const idx = i;
            chkRows ~= HStack(
                CheckBox(item.text.length ? item.text : "(task)", item.done)
                    .flexGrow(1)
                    .onClick(() @safe {
                        if (idx < sp.doc.checklist.length)
                        {
                            sp.doc.checklist[idx].done = !sp.doc.checklist[idx].done;
                            saveStickyDoc(*sp);
                            sp.tick = sp.tick.value + 1;
                        }
                    }),
            ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));
        }
        auto addRow = HStack(
            VStack(FieldBox(st.newChecklistText, "Add item…", 28)).flexGrow(1),
            StyledButton("+", ButtonVariant.accent, () @safe {
                import std.string : strip;
                auto txt = sp.newChecklistText.value.strip;
                if (!txt.length)
                    return;
                sp.doc.checklist ~= ChecklistItem(randomUUID().toString, txt, false);
                sp.newChecklistText = "";
                saveStickyDoc(*sp);
                sp.tick = sp.tick.value + 1;
            }),
        ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));

        content = VStack(
            addRow,
            ScrollArea_("sticky-chk-" ~ st.doc.id, LongCol(chkRows, 4)),
        ).spacing(6).padding(8).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }
    else
    {
        content = boundTextArea(st.bodyText, "Jot a quick note… (Right-click top bar for menu)")
            .background(st.doc.background)
            .fontSize(14f)
            .padding(10)
            .width(Length.percent(100))
            .flexGrow(1);
    }

    return Container(
        VStack(header, Separator(), content)
            .spacing(0)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch)
    )
        .background(st.doc.background)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}
