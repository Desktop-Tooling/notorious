/// Frameless sticky note window UI and vector brand mark for Notorious.
module notorious.sticky_ui;

import std.algorithm : max;
import std.format : format;
import std.uuid : randomUUID;
import dew;
import dui;
import dui.color;
import dui.controls.button : GhostIconButton;
import dui.controls.pickers;
import dui.icons_lucide;
import dui.overlays.manager;
import dui.overlays.menu : buildContextMenu, ContextMenuItem, measureContextMenuSize,
    setContextMenuPresenter, showContextMenu, standardTextContextMenuItems;
import dui.text_edit : TextEditState, textEditStateFor;
import notorious.model;
import notorious.store;
import notorious.editor_ui;
import notorious.ui_kit;

/// Multi-slot vector glyph for Notorious matching `notorious-glyph.svg` (amber sticky note + cream back sheet).
static immutable IconGlyph iconNotoriousGlyph = IconGlyph("notorious", 24f, [
    // Back tilted cream note sheet fill + subtle edge
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba.rgb(255, 248, 224), [
        IconPrim.moveTo(3.0f, 4.2f),
        IconPrim.lineTo(15.2f, 2.0f),
        IconPrim.lineTo(17.4f, 6.2f),
        IconPrim.lineTo(5.6f, 16.0f),
        IconPrim.close(),
    ]),
    IconLayer(IconColorSlot.custom, false, 1.15f, true, ColorRgba.rgb(194, 177, 142), [
        IconPrim.moveTo(3.0f, 4.2f),
        IconPrim.lineTo(15.2f, 2.0f),
        IconPrim.lineTo(17.4f, 6.2f),
        IconPrim.lineTo(5.6f, 16.0f),
        IconPrim.close(),
    ]),
    // Front warm amber sticky note body with curled bottom-right corner
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba.rgb(246, 190, 61), [
        IconPrim.moveTo(5.5f, 5.2f),
        IconPrim.lineTo(21.5f, 5.2f),
        IconPrim.lineTo(21.5f, 16.5f),
        IconPrim.lineTo(16.2f, 22.0f),
        IconPrim.lineTo(5.5f, 22.0f),
        IconPrim.close(),
    ]),
    // Crisp bevel + curled flap highlight
    IconLayer(IconColorSlot.custom, false, 1.1f, true, ColorRgba.rgb(212, 136, 15), [
        IconPrim.moveTo(5.5f, 5.2f),
        IconPrim.lineTo(21.5f, 5.2f),
        IconPrim.lineTo(21.5f, 16.5f),
        IconPrim.lineTo(16.2f, 22.0f),
        IconPrim.lineTo(5.5f, 22.0f),
        IconPrim.close(),
    ]),
    // Light amber flap highlight
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba.rgb(255, 225, 125), [
        IconPrim.moveTo(16.2f, 22.0f),
        IconPrim.lineTo(16.4f, 16.6f),
        IconPrim.lineTo(21.5f, 16.5f),
        IconPrim.close(),
    ]),
    // Dark ink fountain nib & calligraphic stroke (high contrast on amber in light & dark mode)
    IconLayer(IconColorSlot.custom, false, 1.75f, true, ColorRgba.rgb(24, 32, 44), [
        IconPrim.moveTo(15.8f, 9.2f),
        IconPrim.lineTo(11.4f, 13.6f),
        IconPrim.line(8.2f, 18.2f, 14.0f, 17.6f),
    ]),
]);

struct StickySession
{
    NoteStore* store;
    NoteDoc doc;
    ColorPickerState colorPicker;
    TextEditState titleEditState;
    TextEditState bodyEditState;
    UndoStack!NoteDoc undo;
    ContextMenuItem[] activeContextMenuItems;
    State!string title = State!string("");
    State!string bodyText = State!string("");
    State!string newChecklistText = State!string("");
    State!int tick = State!int(0);
    bool alwaysOnTop;
    bool isDark;
    bool dirty;
    void delegate() @safe onSaved;
    void delegate(string id) @safe onOpenInMain;
    void delegate() @safe onRequestClose;
    void delegate(bool onTop) @safe onToggleTopmost;
}

void initStickyFromDoc(ref StickySession st, ref NoteStore store, NoteDoc doc) @trusted
{
    st.store = &store;
    st.doc = cloneNoteDoc(doc);
    if (st.colorPicker is null)
        st.colorPicker = new ColorPickerState();
    st.titleEditState = textEditStateFor("sticky-title-" ~ doc.id, doc.title.length);
    st.bodyEditState = textEditStateFor("sticky-body-" ~ doc.id, doc.bodyText.length);
    st.titleEditState.resetForExternalValue(doc.title);
    st.bodyEditState.resetForExternalValue(doc.bodyText);
    st.undo.clear();
    st.activeContextMenuItems = null;
    st.title = doc.title;
    st.bodyText = doc.bodyText;
    st.dirty = false;
}

bool isStickyDirty(const ref StickySession st) @safe pure nothrow
{
    if (st.dirty)
        return true;
    auto wantTitle = st.title.value.length ? st.title.value : "Sticky Note";
    if (wantTitle != (st.doc.title.length ? st.doc.title : "Sticky Note"))
        return true;
    if (!st.doc.isChecklist && st.bodyText.value != st.doc.bodyText)
        return true;
    return false;
}

void saveStickyDocIfDirty(ref StickySession st) @safe
{
    if (!isStickyDirty(st))
        return;
    saveStickyDoc(st);
}

void saveStickyDoc(ref StickySession st) @safe
{
    st.doc.title = st.title.value.length ? st.title.value : "Sticky Note";
    if (!st.doc.isChecklist)
        st.doc.bodyText = st.bodyText.value;
    st.dirty = false;
    if (st.store !is null)
        st.store.save(st.doc);
    if (st.onSaved !is null)
        st.onSaved();
}

void cycleStickyColor(ref StickySession st) @safe
{
    st.undo.push(cloneNoteDoc(st.doc));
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
    saveStickyDoc(st);
    st.tick = st.tick.value + 1;
}

void toggleStickyChecklistMode(ref StickySession st) @safe
{
    st.undo.push(cloneNoteDoc(st.doc));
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

private void addStickyChecklistItem(ref StickySession st) @safe
{
    import std.string : strip;
    auto txt = st.newChecklistText.value.strip;
    if (!txt.length)
        return;
    st.undo.push(cloneNoteDoc(st.doc));
    st.doc.checklist ~= ChecklistItem(randomUUID().toString, txt, false);
    st.newChecklistText = "";
    saveStickyDoc(st);
    st.tick = st.tick.value + 1;
}

private ClickHandler makeStickyToggleClick(StickySession* sp, size_t idx) @trusted
{
    return () @trusted {
        if (idx < sp.doc.checklist.length)
        {
            sp.doc.checklist[idx].done = !sp.doc.checklist[idx].done;
            saveStickyDoc(*sp);
            sp.tick = sp.tick.value + 1;
        }
    };
}

/// Bind all sticky note interactive State values to `app`.
void bindStickyStates(ref DuiApp app, ref StickySession st) @safe
{
    app.bind(st.title);
    app.bind(st.bodyText);
    app.bind(st.newChecklistText);
    app.bind(st.tick);
}

ContextMenuItem[] stickyWindowContextMenuItems(StickySession* sp) @trusted
{
    return [
        ContextMenuItem("Save Now", lucideSave(), "Ctrl+S", () @safe { saveStickyDoc(*sp); }),
        ContextMenuItem("Open in Main Window", lucideExternalLink(), "", () @safe {
            saveStickyDoc(*sp);
            if (sp.onOpenInMain !is null)
                sp.onOpenInMain(sp.doc.id);
        }),
        ContextMenuItem("Always on Top", null, "", () @safe {
            sp.alwaysOnTop = !sp.alwaysOnTop;
            if (sp.onToggleTopmost !is null)
                sp.onToggleTopmost(sp.alwaysOnTop);
        }, false, false, sp.alwaysOnTop),
        ContextMenuItem(sp.doc.isChecklist ? "Switch to Note" : "Switch to Checklist",
            sp.doc.isChecklist ? lucideFileText() : lucideSquareCheck(), "",
            () @safe { toggleStickyChecklistMode(*sp); }),
        ContextMenuItem("Cycle Sticky Color", null, "", () @safe { cycleStickyColor(*sp); }),
        ContextMenuItem.divider(),
        ContextMenuItem("Close Sticky", null, "Esc", () @safe {
            saveStickyDoc(*sp);
            if (sp.onRequestClose !is null)
                sp.onRequestClose();
        }),
    ];
}

void installStickyContextPresenter(StickySession* sp, DuiApp* ap) @trusted
{
    setContextMenuPresenter((float x, float y, ContextMenuItem[] items) @trusted {
        sp.activeContextMenuItems = items;
        float mw, mh;
        measureContextMenuSize(items, mw, mh);
        ap.overlays.openAtPoint("sticky-context-menu", x, y, mw, mh);
        ap.requestRebuild();
    });
}

/// Frameless sticky note surface with light/dark color math, crisp contrast text, and Lucide icons.
Widget buildStickyRoot(ref StickySession st, ref DuiApp app) @trusted
{
    const vw = app.dew.width > 0 ? app.dew.width : 340f;
    beginKitBuild(vw);

    auto sp = &st;
    auto ap = &app;
    if (st.colorPicker is null)
        st.colorPicker = new ColorPickerState();
    const bool dark = st.isDark || relativeLuminance(app.theme.current.colors.windowBackground) < 0.5f;
    const bg = resolveStickyThemeColor(st.doc.background, dark);
    const fg = contrastTextFor(bg);

    if (ap.buildOverlay is null)
    {
        ap.buildOverlay = (ref UiBuilder ui, float ow, float oh) @safe {
            if (ap.overlays.activeId == "sticky-context-menu")
            {
                return buildContextMenu(sp.activeContextMenuItems, () @safe {
                    ap.overlays.close();
                    ap.requestRebuild();
                });
            }
            if (ap.overlays.activeId == "sticky-color")
            {
                if (sp.colorPicker.customDialogOpen)
                {
                    return buildCustomColorDialog(sp.colorPicker, dark,
                        (ColorRgba c) @safe {
                            sp.doc.background = c;
                            sp.colorPicker.customDialogOpen = false;
                            sp.dirty = true;
                            saveStickyDoc(*sp);
                            ap.overlays.close();
                            sp.tick = sp.tick.value + 1;
                        },
                        () @safe {
                            sp.colorPicker.customDialogOpen = false;
                            ap.requestRebuild();
                        });
                }
                return buildColorPickerPopover(sp.doc.background, dark, sp.colorPicker,
                    (ColorRgba c) @safe {
                        sp.doc.background = c;
                        sp.dirty = true;
                        saveStickyDoc(*sp);
                        sp.tick = sp.tick.value + 1;
                    },
                    () @safe {
                        ap.overlays.open("sticky-color", ap.overlays.anchorX, ap.overlays.anchorY, 24, 24, 340, 310);
                    },
                    () @safe { ap.overlays.close(); });
            }
            return Spacer(0);
        };
    }

    auto header = HStack(
        VectorIcon(&iconNotoriousGlyph, 16),
        VStack(
            FieldBox(st.title, "Sticky title…", 26, null, st.titleEditState, "sticky-title-" ~ st.doc.id)
        ).flexGrow(1).alignItems(AlignItems.Stretch),
        GhostIconButton(st.doc.isChecklist ? lucideFileText() : lucideSquareCheck(), () @safe {
            toggleStickyChecklistMode(*sp);
        }, st.doc.isChecklist, 24, 14),
        ColorPickerTrigger(st.doc.background, dark, () @trusted {
            const ax = ap.lastPointerX > 0 ? ap.lastPointerX - 180f : vw - 250f;
            const ay = ap.lastPointerY > 0 ? ap.lastPointerY + 6f : 36f;
            if (ap.overlays.activeId == "sticky-color")
                ap.overlays.close();
            else
                ap.overlays.open("sticky-color", ax, ay, 28, 24, 250, 260);
        }, null, 13f),
    )
        .spacing(6)
        .paddingXY(8, 6)
        .width(Length.percent(100))
        .height(38f)
        .alignItems(AlignItems.Center)
        .windowDragRegion(true)
        .onContextMenu((float x, float y) @trusted {
            installStickyContextPresenter(sp, ap);
            showContextMenu(x, y, stickyWindowContextMenuItems(sp));
        });

    Widget content;
    if (st.doc.isChecklist)
    {
        Widget[] chkRows;
        foreach (i, item; st.doc.checklist)
        {
            chkRows ~= HStack(
                CheckBox(item.text.length ? item.text : "(task)", item.done)
                    .flexGrow(1)
                    .onClick(makeStickyToggleClick(sp, i)),
            ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));
        }
        auto addRow = HStack(
            VStack(FieldBox(st.newChecklistText, "Add item…", 28, () @safe { addStickyChecklistItem(*sp); },
                null, "sticky-chk-add-" ~ st.doc.id)).flexGrow(1),
            GhostIconButton(lucidePlus(), () @safe { addStickyChecklistItem(*sp); }, false, 26, 14),
        ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));

        content = VStack(
            addRow,
            ScrollArea_("sticky-chk-" ~ st.doc.id, LongCol(chkRows, 4)),
        ).spacing(6).padding(8).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }
    else
    {
        content = boundTextArea(st.bodyText, "Jot a quick note… (Right-click top bar for menu)", 120f,
                st.bodyEditState, "sticky-body-" ~ st.doc.id)
            .background(bg)
            .color(fg)
            .fontSize(14f)
            .padding(10)
            .width(Length.percent(100))
            .flexGrow(1)
            .onContextMenu((float x, float y) @trusted {
                installStickyContextPresenter(sp, ap);
                showContextMenu(x, y, standardTextContextMenuItems(sp.bodyEditState, &sp.bodyText, true,
                    () @safe { sp.dirty = true; }, stickyWindowContextMenuItems(sp)));
            });
    }

    return Container(
        VStack(header, Separator(), content)
            .spacing(0)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch)
    )
        .background(bg)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch)
        .onContextMenu((float x, float y) @trusted {
            installStickyContextPresenter(sp, ap);
            showContextMenu(x, y, stickyWindowContextMenuItems(sp));
        });
}
