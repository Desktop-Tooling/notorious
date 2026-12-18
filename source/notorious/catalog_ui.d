/// Left sidebar (scrollable folders/views + pinned footer) and notes/checklist catalog column.
module notorious.catalog_ui;

import std.algorithm : filter, min;
import std.array : array;
import std.format : format;
import std.string : strip;
import dew;
import dui;
import dui.anim;
import dui.color_picker : ColorSwatchSquare, contrastTextFor, resolveStickyThemeColor;
import dui.icons_lucide;
import dui.segmented_group : CompoundModeToggle, CompoundToggleStyle, SegmentItem;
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
    void delegate() @safe onNew;
    void delegate() @safe onNewChecklist;
    void delegate() @safe onNewSticky;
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
        const active = !inSettings && !inAbout && !inHelp
            && st.filterMode == SidebarFilter.folder && st.activeFolder == f;
        topItems ~= ClickRow(Label(f, LabelStyle.body), active, makeFolderClick(stp, f));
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

private Widget catalogCreateButton(const(char)[] label, const(IconGlyph)* icon, ClickHandler onClick, ButtonVariant variant) @trusted
{
    auto kids = [Icon(icon, 13).width(13).height(13), Label(label, LabelStyle.secondary)];
    auto role = variant == ButtonVariant.accent ? SurfaceRole.badgeAccent : SurfaceRole.tabActive;
    return hintSurface(
        HStack(kids)
            .spacing(4)
            .paddingXY(8, 5)
            .height(28)
            .flexGrow(1)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onClick),
        role, variant != ButtonVariant.accent, 6f);
}

/// Middle catalog list/grid column: consolidated + Note / + Checklist / + Sticky, search, fixed List/Grid toggle bar, and scrollable notes.
Widget buildCatalog(ref CatalogState st, bool isDark = false, AnimationRegistry* anims = null) @trusted
{
    auto stp = &st;
    auto notes = filteredCatalogNotes(st);
    Widget[] rows;

    // Consolidated creation row: equal-size compact buttons, '+' prefix, no "New" label
    rows ~= HStack(
        catalogCreateButton("+ Note", lucideFileText(), () @safe {
            if (stp.onNew !is null)
                stp.onNew();
        }, ButtonVariant.secondary),
        catalogCreateButton("+ Checklist", lucideSquareCheck(), () @safe {
            if (stp.onNewChecklist !is null)
                stp.onNewChecklist();
        }, ButtonVariant.secondary),
        catalogCreateButton("+ Sticky", lucideStickyNote(), () @safe {
            if (stp.onNewSticky !is null)
                stp.onNewSticky();
        }, ButtonVariant.secondary),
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

            auto rowW = ClickRow(card, sel, makeNoteOpenClick(stp, n.id));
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
        rows ~= ScrollArea_("catalog-list", LongCol(listKids, 4));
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
                .onClick(makeNoteOpenClick(stp, n.id));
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
        rows ~= ScrollArea_("catalog-grid", LongCol(gridRows, 8));
    }

    return VStack(rows)
        .spacing(8)
        .padding(10)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}
