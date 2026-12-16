/// Left sidebar (folders/views) + responsive note/checklist catalog list.
module notorious.catalog_ui;

import std.format : format;
import std.algorithm : filter, min;
import std.array : array;
import std.string : strip;
import dew;
import dui;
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
    void delegate(string id) @safe onOpen;
    void delegate() @safe onNew;
    void delegate() @safe onNewChecklist;
    void delegate() @safe onAbout;
    void delegate() @safe onHelp;
    void delegate() @safe onSettings;
    void delegate() @safe onDump;
    void delegate() @safe onChanged;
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

/// Left sidebar for TickTick-style folders & smart views (`All`, `Pinned`, `Checklists`, custom folders).
Widget buildSidebarPane(ref CatalogState st, bool inSettings, bool inAbout, bool inHelp) @trusted
{
    auto folders = st.store !is null ? st.store.foldersList() : ["Inbox"];
    Widget[] items;
    items ~= Label("Notorious", LabelStyle.title3);
    items ~= Label("Smart Lists", LabelStyle.caption);

    items ~= ClickRow(Label("All Notes", LabelStyle.body),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.all, () @safe {
        st.filterMode = SidebarFilter.all;
        if (st.onChanged !is null)
            st.onChanged();
    });
    items ~= ClickRow(Label("Pinned", LabelStyle.body),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.pinned, () @safe {
        st.filterMode = SidebarFilter.pinned;
        if (st.onChanged !is null)
            st.onChanged();
    });
    items ~= ClickRow(Label("Checklists", LabelStyle.body),
        !inSettings && !inAbout && !inHelp && st.filterMode == SidebarFilter.checklists, () @safe {
        st.filterMode = SidebarFilter.checklists;
        if (st.onChanged !is null)
            st.onChanged();
    });

    items ~= Separator();
    items ~= Label("Folders", LabelStyle.caption);
    foreach (f; folders)
    {
        const fn = f;
        const active = !inSettings && !inAbout && !inHelp
            && st.filterMode == SidebarFilter.folder && st.activeFolder == fn;
        items ~= ClickRow(Label(fn, LabelStyle.body), active, () @safe {
            st.filterMode = SidebarFilter.folder;
            st.activeFolder = fn;
            if (st.onChanged !is null)
                st.onChanged();
        });
    }

    items ~= Separator();
    items ~= ClickRow(Label("Settings & Updates", LabelStyle.secondary), inSettings, () @safe {
        if (st.onSettings !is null)
            st.onSettings();
    });
    items ~= ClickRow(Label("Help & Formats", LabelStyle.secondary), inHelp, () @safe {
        if (st.onHelp !is null)
            st.onHelp();
    });
    items ~= ClickRow(Label("About", LabelStyle.secondary), inAbout, () @safe {
        if (st.onAbout !is null)
            st.onAbout();
    });

    return hintSurface(
        VStack(items).spacing(4).padding(10).width(196).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar);
}

/// Middle catalog list/grid column (or standalone view when no workspace split is needed).
Widget buildCatalog(ref CatalogState st) @trusted
{
    auto notes = filteredCatalogNotes(st);
    Widget[] rows;
    rows ~= HStack(
        StyledButton("+ Note", ButtonVariant.accent, () @safe {
            if (st.onNew !is null)
                st.onNew();
        }),
        StyledButton("+ Task", ButtonVariant.secondary, () @safe {
            if (st.onNewChecklist !is null)
                st.onNewChecklist();
        }),
        Spacer(),
        StyledButton(st.viewMode.value == 0 ? "Grid" : "List", ButtonVariant.bordered, () @safe {
            st.viewMode = st.viewMode.value == 0 ? 1 : 0;
        }),
    ).spacing(4).alignItems(AlignItems.Center).width(Length.percent(100));

    rows ~= FieldBox(st.search, "Search notes & checklists…", 32);

    if (st.viewMode.value == 0)
    {
        Widget[] listKids;
        foreach (n; notes)
        {
            const id = n.id;
            const sel = id == st.selectedId;
            string metaLine = n.folder.length ? n.folder : "Inbox";
            if (n.pinned)
                metaLine = "Pinned · " ~ metaLine;
            if (n.isChecklist)
                metaLine ~= format(" · %s/%s done", checklistDoneCount(n), n.checklist.length);
            else if (n.mode == NoteMode.canvas)
                metaLine ~= " · Canvas";

            auto card = VStack(
                Label(n.title.length ? n.title : "Untitled", LabelStyle.headline),
                Label(metaLine, LabelStyle.caption),
            ).spacing(2).alignItems(AlignItems.Stretch).width(Length.percent(100));

            listKids ~= ClickRow(card, sel, () @safe {
                st.selectedId = id;
                if (st.onOpen !is null)
                    st.onOpen(id);
            });
        }
        if (!listKids.length)
            listKids ~= Label("No notes in this view.", LabelStyle.secondary);
        rows ~= ScrollArea_("catalog-list", LongCol(listKids, 4));
    }
    else
    {
        Widget[] gridRows;
        Widget[] pair;
        foreach (n; notes)
        {
            const id = n.id;
            auto title = n.title.length ? n.title : "Untitled";
            string sub = n.isChecklist
                ? format("%s/%s tasks", checklistDoneCount(n), n.checklist.length)
                : cast(string) n.mode;
            auto tile = Container(
                VStack(
                    Label(title, LabelStyle.headline),
                    Label(sub, LabelStyle.caption),
                ).spacing(4).alignItems(AlignItems.Stretch)
            )
                .background(n.background)
                .padding(10)
                .flexGrow(1)
                .height(84)
                .focusable()
                .onClick(() @safe {
                    st.selectedId = id;
                    if (st.onOpen !is null)
                        st.onOpen(id);
                });
            pair ~= tile;
            if (pair.length == 2)
            {
                gridRows ~= HStack(pair).spacing(8).width(Length.percent(100));
                pair = null;
            }
        }
        if (pair.length)
            gridRows ~= HStack(pair).spacing(8).width(Length.percent(100));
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
