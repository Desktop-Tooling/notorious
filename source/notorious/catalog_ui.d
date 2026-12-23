/// Left sidebar (scrollable folders/views + pinned footer) and notes/checklist catalog column.
module notorious.catalog_ui;

import std.algorithm : filter, min;
import std.array : array;
import std.format : format;
import std.string : strip;
import dew;
import dui;
import dui.anim;
import dui.color : contrastTextFor, resolveStickyThemeColor;
import dui.controls.button : DropdownButton;
import dui.controls.pickers : ColorSwatchSquare;
import dui.controls.select : CompoundModeToggle, CompoundToggleStyle, SegmentItem;
import dui.icons_lucide;
import dui.overlays.menu : ContextMenuItem, showContextMenu;
import notorious.model;
import notorious.store;
import notorious.ui_kit;

enum CatalogView : ubyte
{
    list,
    grid,
}

enum SidebarFilter : ubyte
{
    all,
    pinned,
    checklists,
    folder,
}

struct CatalogState
{
    NoteStore* store;
    State!string search = State!string("");
    State!int viewMode = State!int(0); // 0 list, 1 grid
    State!string status = State!string("Ready");
    State!string newFolderName = State!string("");
    SidebarFilter filterMode = SidebarFilter.all;
    string activeFolder = "Inbox";
    string selectedId;
    size_t[string] prevListIndex;
    string prevListContext;
    void delegate(string id) @safe onOpen;
    void delegate(string id) @safe onDuplicate;
    void delegate(string id) @safe onTogglePin;
    void delegate(string id) @safe onPopOutSticky;
    void delegate(string id) @safe onDeleteNote;
    void delegate(string id) @safe onConvertChecklist;
    void delegate() @safe onNew;
    void delegate() @safe onNewChecklist;
    void delegate() @safe onNewSticky;
    void delegate(string folderName, bool asChecklist) @safe onNewInFolder;
    void delegate(float ax, float ay, float aw, float ah) @safe onOpenNewMenu;
    float newBtnX = 0f, newBtnY = 0f, newBtnW = 0f, newBtnH = 0f;
    void delegate() @safe onAbout;
    void delegate() @safe onHelp;
    void delegate() @safe onSettings;
    void delegate() @safe onDump;
    void delegate() @safe onChanged;
}

private ClickHandler makeFolderClick(CatalogState* stp, string folderName) @safe
{
    return () @safe {
        stp.filterMode = SidebarFilter.folder;
        stp.activeFolder = folderName;
        if (stp.onChanged !is null)
            stp.onChanged();
    };
}

private ClickHandler makeNoteOpenClick(CatalogState* stp, string id) @safe
{
    return () @safe {
        stp.selectedId = id;
        if (stp.onOpen !is null)
            stp.onOpen(id);
    };
}

ContextMenuItem[] noteContextMenuItems(CatalogState* stp, const ref NoteDoc doc) @safe
{
    const id = doc.id;
    const pinned = doc.pinned;
    const isChk = doc.isChecklist;
    return [
        ContextMenuItem("Open Note", lucideFileText(), "", () @safe {
            stp.selectedId = id;
            if (stp.onOpen !is null)
                stp.onOpen(id);
        }),
        ContextMenuItem("Pop Out as Sticky", lucideStickyNote(), "", () @safe {
            if (stp.onPopOutSticky !is null)
                stp.onPopOutSticky(id);
        }),
        ContextMenuItem(pinned ? "Unpin" : "Pin to Top", pinned ? lucidePinOff() : lucidePin(), "", () @safe {
            if (stp.onTogglePin !is null)
                stp.onTogglePin(id);
        }),
        ContextMenuItem(isChk ? "Convert to Note" : "Convert to Checklist", lucideSquareCheck(), "", () @safe {
            if (stp.onConvertChecklist !is null)
                stp.onConvertChecklist(id);
        }),
        ContextMenuItem("Duplicate", lucideCopy(), "", () @safe {
            if (stp.onDuplicate !is null)
                stp.onDuplicate(id);
        }),
        ContextMenuItem.divider(),
        ContextMenuItem("Delete Note", lucideTrash(), "", () @safe {
            if (stp.onDeleteNote !is null)
                stp.onDeleteNote(id);
        }, false, true),
    ];
}

ContextMenuItem[] newNoteContextMenuItems(CatalogState* stp) @safe
{
    return [
        ContextMenuItem("Note", lucideFileText(), "", () @safe {
            if (stp.onNew !is null)
                stp.onNew();
        }),
        ContextMenuItem("Checklist", lucideSquareCheck(), "", () @safe {
            if (stp.onNewChecklist !is null)
                stp.onNewChecklist();
        }),
        ContextMenuItem("Sticky Note", lucideStickyNote(), "", () @safe {
            if (stp.onNewSticky !is null)
                stp.onNewSticky();
        }),
    ];
}

NoteDoc[] filteredCatalogNotes(ref CatalogState st) @safe
{
    if (st.store is null)
        return null;
    auto notes = st.store.search(st.search.value);
    final switch (st.filterMode)
    {
    case SidebarFilter.all:
        return notes;
    case SidebarFilter.pinned:
        return notes.filter!(n => n.pinned).array;
    case SidebarFilter.checklists:
        return notes.filter!(n => n.isChecklist).array;
    case SidebarFilter.folder:
        return notes.filter!(n => n.folder == st.activeFolder).array;
    }
}

/// Left sidebar: scrollable Smart Lists + Folders at top; Settings / Help / About pinned at bottom.
Widget buildSidebarPane(ref CatalogState st, bool inSettings, bool inAbout, bool inHelp) @trusted
{
    auto stp = &st;
    auto folders = st.store !is null ? st.store.foldersList() : ["Inbox"];
    Widget[] topItems;
    topItems ~= Label("Smart Lists", LabelStyle.caption);

    topItems ~= ClickRow(
        HStack(Icon(lucideFileText(), 14), Label("All Notes", LabelStyle.body)).spacing(8).alignItems(AlignItems.Center),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.all,
        () @safe {
            stp.filterMode = SidebarFilter.all;
            if (stp.onChanged !is null)
                stp.onChanged();
        });
    topItems ~= ClickRow(
        HStack(Icon(lucidePin(), 14), Label("Pinned", LabelStyle.body)).spacing(8).alignItems(AlignItems.Center),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.pinned,
        () @safe {
            stp.filterMode = SidebarFilter.pinned;
            if (stp.onChanged !is null)
                stp.onChanged();
        });
    topItems ~= ClickRow(
        HStack(Icon(lucideSquareCheck(), 14), Label("Checklists", LabelStyle.body)).spacing(8).alignItems(AlignItems.Center),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.checklists,
        () @safe {
            stp.filterMode = SidebarFilter.checklists;
            if (stp.onChanged !is null)
                stp.onChanged();
        });

    topItems ~= Separator();
    topItems ~= Label("Folders", LabelStyle.caption);
    foreach (f; folders)
    {
        const folderName = f;
        const active = !inSettings && !inAbout && !inHelp
            && st.filterMode == SidebarFilter.folder && st.activeFolder == f;
        topItems ~= ClickRow(Label(f, LabelStyle.body), active, makeFolderClick(stp, f))
            .onContextMenu((float x, float y) @safe {
                showContextMenu(x, y, [
                    ContextMenuItem("New Note in " ~ folderName, lucideFileText(), "", () @safe {
                        if (stp.onNewInFolder !is null)
                            stp.onNewInFolder(folderName, false);
                    }),
                    ContextMenuItem("New Checklist in " ~ folderName, lucideSquareCheck(), "", () @safe {
                        if (stp.onNewInFolder !is null)
                            stp.onNewInFolder(folderName, true);
                    }),
                ]);
            });
    }

    auto scrollSection = ScrollArea_("sidebar-folders",
        VStack(topItems).spacing(3).padding(2).width(Length.percent(100)).alignItems(AlignItems.Stretch));

    auto footer = VStack(
        Separator(),
        ClickRow(
            HStack(Icon(lucideSettings(), 14), Label("Settings", LabelStyle.secondary)).spacing(8).alignItems(AlignItems.Center),
            inSettings,
            () @safe { if (stp.onSettings !is null) stp.onSettings(); }),
        ClickRow(
            HStack(Icon(lucideBookOpen(), 14), Label("Help & Formats", LabelStyle.secondary)).spacing(8).alignItems(AlignItems.Center),
            inHelp,
            () @safe { if (stp.onHelp !is null) stp.onHelp(); }),
        ClickRow(
            HStack(Icon(lucideInfo(), 14), Label("About", LabelStyle.secondary)).spacing(8).alignItems(AlignItems.Center),
            inAbout,
            () @safe { if (stp.onAbout !is null) stp.onAbout(); }),
    ).spacing(2).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    return hintSurface(
        VStack(scrollSection, footer)
            .spacing(6)
            .padding(8)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar);
}

/// Middle catalog list/grid column: single + New dropdown button, search, List/Grid toggle bar, and scrollable notes.
Widget buildCatalog(ref CatalogState st, bool isDark = false, AnimationRegistry* anims = null) @trusted
{
    auto stp = &st;
    auto notes = filteredCatalogNotes(st);
    Widget[] rows;

    rows ~= HStack(
        DropdownButton(
            lucidePlus(),
            "New",
            () @safe {
                if (stp.onOpenNewMenu !is null)
                    stp.onOpenNewMenu(stp.newBtnX, stp.newBtnY, stp.newBtnW, stp.newBtnH);
            },
            ButtonVariant.accent,
            (float x, float y, float w, float h) @safe {
                stp.newBtnX = x;
                stp.newBtnY = y;
                stp.newBtnW = w;
                stp.newBtnH = h;
            }),
        Spacer(),
    ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));

    rows ~= FieldBox(st.search, "Search notes & checklists…", 32);

    CompoundToggleStyle viewToggleStyle;
    viewToggleStyle.uniformWidth = true;
    viewToggleStyle.minSegmentWidth = 96f;
    viewToggleStyle.height = 28f;
    viewToggleStyle.iconSize = 13f;
    viewToggleStyle.fontSize = 12f;
    rows ~= HStack(
        Spacer(),
        CompoundModeToggle(
            "catalog-view-mode",
            [
                SegmentItem("List", lucideList(), true),
                SegmentItem("Grid", lucideLayoutGrid(), true),
            ],
            st.viewMode.value == 1 ? 1 : 0,
            (size_t idx) @safe { stp.viewMode = idx == 1 ? 1 : 0; },
            viewToggleStyle),
        Spacer()
    ).width(Length.percent(100)).alignItems(AlignItems.Center);

    if (st.viewMode.value == 0)
    {
        const curContext = format("%s|%s|%s", cast(ubyte) st.filterMode, st.activeFolder, st.search.value);
        const canAnimate = anims !is null && st.prevListContext == curContext && st.prevListIndex.length > 0;
        enum float estRowPitch = 46f;

        Widget[] listKids;
        foreach (i, n; notes)
        {
            if (canAnimate)
            {
                if (auto oldIdx = n.id in st.prevListIndex)
                {
                    if (*oldIdx != i)
                    {
                        const float deltaY = (cast(float) *oldIdx - cast(float) i) * estRowPitch;
                        const animKey = "cat-sort:" ~ n.id;
                        anims.setImmediate(animKey, deltaY);
                        anims.animateTo(animKey, 0.0f, 220f, deltaY);
                    }
                }
            }

            const sel = n.id == st.selectedId;
            const dotColor = resolveStickyThemeColor(n.background, isDark);
            string metaLine = n.folder.length ? n.folder : "Inbox";
            if (n.pinned)
                metaLine = "Pinned · " ~ metaLine;
            if (n.isChecklist)
                metaLine ~= format(" · %s/%s done", checklistDoneCount(n), n.checklist.length);
            else if (n.mode == NoteMode.canvas)
                metaLine ~= " · Canvas";

            auto card = HStack(
                ColorSwatchSquare(dotColor, 10f, false, null, 3f),
                VStack(
                    Label(n.title.length ? n.title : "Untitled", LabelStyle.headline),
                    Label(metaLine, LabelStyle.caption),
                ).spacing(2).flexGrow(1).alignItems(AlignItems.Stretch)
            ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));

            const docSnap = n;
            auto rowW = ClickRow(card, sel, makeNoteOpenClick(stp, n.id))
                .onContextMenu((float x, float y) @safe {
                    stp.selectedId = docSnap.id;
                    showContextMenu(x, y, noteContextMenuItems(stp, docSnap));
                });
            if (anims !is null)
            {
                const float offsetY = anims.get("cat-sort:" ~ n.id, 0.0f);
                if (offsetY > 0.25f || offsetY < -0.25f)
                    rowW = rowW.translate(0f, offsetY);
            }
            listKids ~= rowW;
        }
        size_t[string] nextIndex;
        foreach (i, n; notes)
            nextIndex[n.id] = i;
        st.prevListIndex = nextIndex;
        st.prevListContext = curContext;

        if (!listKids.length)
            listKids ~= Label("No notes in this view.", LabelStyle.secondary);
        rows ~= ScrollArea_("catalog-list", LongCol(listKids, 4))
            .onContextMenu((float x, float y) @safe {
                showContextMenu(x, y, newNoteContextMenuItems(stp));
            });
    }
    else
    {
        st.prevListContext = "";
        Widget[] gridRows;
        Widget[] pair;
        foreach (n; notes)
        {
            auto title = n.title.length ? n.title : "Untitled";
            string sub = n.isChecklist
                ? format("%s/%s tasks", checklistDoneCount(n), n.checklist.length)
                : cast(string) n.mode;
            const tileBg = resolveStickyThemeColor(n.background, isDark);
            const ink = contrastTextFor(tileBg);
            const docSnap = n;
            auto tile = Container(
                VStack(
                    Text(title).fontSize(13).bold().color(ink),
                    Text(sub).fontSize(11).color(ink),
                ).spacing(4).alignItems(AlignItems.Stretch)
            )
                .background(tileBg)
                .padding(10)
                .flexGrow(1)
                .height(84)
                .clipContent(true)
                .focusable()
                .cursor(CursorShape.Pointer)
                .onClick(makeNoteOpenClick(stp, n.id))
                .onContextMenu((float x, float y) @safe {
                    stp.selectedId = docSnap.id;
                    showContextMenu(x, y, noteContextMenuItems(stp, docSnap));
                });
            pair ~= tile;
            if (pair.length == 2)
            {
                gridRows ~= HStack(pair).spacing(8).width(Length.percent(100));
                pair = null;
            }
        }
        if (pair.length)
            gridRows ~= HStack(pair[0], Spacer().flexGrow(1)).spacing(8).width(Length.percent(100));
        if (!gridRows.length)
            gridRows ~= Label("No notes match the filter.", LabelStyle.secondary);
        rows ~= ScrollArea_("catalog-grid", LongCol(gridRows, 8))
            .onContextMenu((float x, float y) @safe {
                showContextMenu(x, y, newNoteContextMenuItems(stp));
            });
    }

    return VStack(rows)
        .spacing(8)
        .padding(10)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch)
        .onContextMenu((float x, float y) @safe {
            showContextMenu(x, y, newNoteContextMenuItems(stp));
        });
}
