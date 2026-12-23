/// Visual sticky-note Grid and freeform draggable Table boards with bottom snippet fade-out.
module notorious.board_ui;

import core.time : MonoTime, msecs;
import std.algorithm : clamp, max, min, sort;
import std.array : appender;
import std.conv : to;
import std.format : format;
import std.math : isNaN;
import std.string : splitLines, strip;

import dew;
import dui;
import dui.color : contrastTextFor, resolveStickyThemeColor;
import dui.controls.button : DropdownButton;
import dui.overlays.menu : showContextMenu;
import dui.icons_lucide;
import dui.theme_paint : hintCustomPaint;

import notorious.catalog_ui;
import notorious.model;
import notorious.store;
import notorious.ui_kit;

enum WorkspaceMode : ubyte
{
    classic,
    grid,
    canvas,
}

enum CardHoverAction : ubyte
{
    none = 0,
    open = 1,
    popout = 2,
}

enum float StickyCardW = 246f;
enum float StickyCardH = 226f;

/// Persistent runtime interaction state for Notorious Table view (pan, drag-to-slide, Z-order, hover).
struct TableBoardState
{
    float panX = 0f;
    float panY = 0f;

    string dragNoteId;
    float dragOffsetX = 0f;
    float dragOffsetY = 0f;
    float pressStartX = 0f;
    float pressStartY = 0f;
    bool movedPastSlop;

    bool panning;
    float panStartX = 0f;
    float panStartY = 0f;
    float panOrigX = 0f;
    float panOrigY = 0f;

    string hoveredNoteId;
    ubyte hoveredAction = CardHoverAction.none;

    string lastClickNoteId;
    MonoTime lastClickTime;

    float lastCanvasX = 0f;
    float lastCanvasY = 0f;
    float lastCanvasW = 900f;
    float lastCanvasH = 680f;

    NoteDoc[] noteOrderCache;
}

private final class GridCardRect
{
    float x = 0f, y = 0f, w = StickyCardW, h = StickyCardH;
    ubyte hoveredAction = CardHoverAction.none;
    bool hovered;
}

private __gshared GridCardRect[string] gGridCardRects;

private GridCardRect gridCardRectFor(string id) @trusted
{
    if (auto p = id in gGridCardRects)
        return *p;
    auto r = new GridCardRect();
    gGridCardRects[id] = r;
    return r;
}

/// Parse a `workspaceMode` setting string safely (`"classic"`, `"grid"`, `"canvas"`, migrating legacy `"table"`).
WorkspaceMode parseWorkspaceMode(string s) @safe pure nothrow
{
    switch (s)
    {
    case "grid":
        return WorkspaceMode.grid;
    case "canvas":
    case "table":
        return WorkspaceMode.canvas;
    default:
        return WorkspaceMode.classic;
    }
}

string workspaceModeString(WorkspaceMode m) @safe pure nothrow
{
    final switch (m)
    {
    case WorkspaceMode.classic:
        return "classic";
    case WorkspaceMode.grid:
        return "grid";
    case WorkspaceMode.canvas:
        return "canvas";
    }
}

/// Assign an organic staggered desk layout to any notes missing saved Table coordinates.
void ensureTablePositions(ref NoteDoc[] docs, float boardW) @safe
{
    const effW = max(520f, boardW);
    const cols = max(2, cast(int)((effW - 44f) / 228f));
    int maxZ = 0;
    foreach (ref d; docs)
        if (d.tableZ > maxZ)
            maxZ = d.tableZ;

    foreach (i, ref d; docs)
    {
        if (isNaN(d.tableX) || isNaN(d.tableY))
        {
            const col = cast(int)(i % cols);
            const row = cast(int)(i / cols);
            // Slight stagger so overlapping sticky cards immediately feel physical & movable.
            const staggerX = ((i % 3) - 1) * 14f;
            const staggerY = (col % 2) * 26f + (i % 2) * 10f;
            d.tableX = 28f + col * 224f + staggerX;
            d.tableY = 24f + row * 196f + staggerY;
            if (d.tableX < 14f)
                d.tableX = 14f;
            if (d.tableY < 14f)
                d.tableY = 14f;
        }
        if (d.tableZ <= 0)
        {
            maxZ++;
            d.tableZ = maxZ;
        }
    }
}

/// Arrange all notes in `docs` into a clean grid on the Table and persist coordinates.
void arrangeTableGrid(ref NoteStore store, ref NoteDoc[] docs, float boardW) @safe
{
    const effW = max(560f, boardW);
    const cols = max(2, cast(int)((effW - 40f) / (StickyCardW + 18f)));
    foreach (i, ref d; docs)
    {
        const col = cast(int)(i % cols);
        const row = cast(int)(i / cols);
        d.tableX = 24f + col * (StickyCardW + 18f);
        d.tableY = 22f + row * (StickyCardH + 18f);
        d.tableZ = cast(int)(i + 1);
        store.saveLayoutOnly(d);
    }
}

/// Arrange notes in `docs` as a diagonal cascading stack on the Table and persist coordinates.
void arrangeTableCascade(ref NoteStore store, ref NoteDoc[] docs) @safe
{
    foreach (i, ref d; docs)
    {
        const grp = cast(int)(i / 7);
        const step = cast(int)(i % 7);
        d.tableX = 28f + grp * 280f + step * 34f;
        d.tableY = 24f + step * 44f;
        d.tableZ = cast(int)(i + 1);
        store.saveLayoutOnly(d);
    }
}

private string buildCardSnippet(const ref NoteDoc doc) @safe
{
    if (doc.isChecklist)
    {
        auto ap = appender!string();
        foreach (i, item; doc.checklist)
        {
            if (i > 0)
                ap.put("\n");
            ap.put(item.done ? "[x] " : "[ ] ");
            ap.put(item.text.length ? item.text : "(empty task)");
        }
        return ap.data.length ? ap.data : "(Empty checklist)";
    }
    if (doc.mode == NoteMode.canvas && doc.canvasTexts.length)
    {
        auto ap = appender!string();
        foreach (i, ct; doc.canvasTexts)
        {
            if (i > 0)
                ap.put("\n");
            ap.put(ct.text);
        }
        return ap.data;
    }
    if (doc.bodyText.strip.length)
        return doc.bodyText;
    return "(Empty note — click to start writing)";
}

private void hitCardHeaderAction(float cardX, float cardY, float cardW, float px, float py, out ubyte action) @safe @nogc pure nothrow
{
    action = CardHoverAction.none;
    if (py < cardY + 2f || py > cardY + 30f)
        return;
    const popX = cardX + cardW - 28f;
    const openX = cardX + cardW - 52f;
    if (px >= popX && px <= popX + 22f)
        action = CardHoverAction.popout;
    else if (px >= openX && px < popX)
        action = CardHoverAction.open;
}

/// Shared custom renderer for sticky-note preview cards with crisp contrast and bottom snippet fade-out.
void paintStickyPreviewCard(ref DisplayList list, const ref NoteDoc doc, bool isDark,
    bool isSelected, bool isHovered, bool isDragging, ubyte hoveredAction,
    float x, float y, float w, float h, const ref ThemeTokens tokens) @safe
{
    const c = tokens.colors;
    const noteBg = resolveStickyThemeColor(doc.background, isDark);
    const noteFg = contrastTextFor(noteBg);

    // Subtle desk drop shadow (deeper when actively dragging a card across the Table).
    if (isDragging)
        list.fillRoundedRect(x + 6f, y + 10f, w, h, 10f, ColorRgba(0, 0, 0, isDark ? 115 : 58));
    else
        list.fillRoundedRect(x + 2f, y + 4f, w, h, 10f, ColorRgba(0, 0, 0, isDark ? 88 : 34));

    // Sticky card body fill.
    list.fillRoundedRect(x, y, w, h, 10f, noteBg);

    // Top sticky header band.
    const headShade = isDark ? ColorRgba(255, 255, 255, 22) : ColorRgba(0, 0, 0, 14);
    list.clipPush(x + 1f, y + 1f, w - 2f, h - 2f);
    list.fillRect(x + 1f, y + 1f, w - 2f, 30f, headShade);
    const hairCol = isDark ? ColorRgba(255, 255, 255, 34) : ColorRgba(0, 0, 0, 24);
    list.line(x + 8f, y + 31f, x + w - 8f, y + 31f, 1.0f, hairCol);

    // Optional Pin icon + card title (clipped safely before top-right quick actions).
    float titleX = x + 12f;
    if (doc.pinned)
    {
        IconPalette pinPal;
        pinPal.fg = noteFg;
        pinPal.muted = noteFg;
        pinPal.accent = c.accent;
        emitIcon(list, lucidePin(), titleX, y + 9f, 13f, 13f, pinPal);
        titleX += 17f;
    }

    const actionsX = x + w - 54f;
    const titleMaxW = max(36f, actionsX - titleX - 4f);
    list.clipPush(titleX, y + 4f, titleMaxW, 24f);
    auto cardTitle = doc.title.length ? doc.title : "Untitled";
    list.textRun(titleX, y + 20.5f, 13.0f, true, cardTitle, noteFg);
    list.clipPop();

    // Top-right quick actions: Open in Editor + Pop Out Desktop Sticky.
    const actionBgHover = isDark ? ColorRgba(255, 255, 255, 42) : ColorRgba(0, 0, 0, 26);
    IconPalette actPal;
    actPal.fg = noteFg;
    actPal.muted = noteFg;
    actPal.accent = c.accent;

    const openRectX = x + w - 52f;
    const popRectX = x + w - 28f;
    if (hoveredAction == CardHoverAction.open)
        list.fillRoundedRect(openRectX, y + 5f, 21f, 21f, 5f, actionBgHover);
    emitIcon(list, lucideExternalLink(), openRectX + 4f, y + 9f, 13f, 13f, actPal);

    if (hoveredAction == CardHoverAction.popout)
        list.fillRoundedRect(popRectX, y + 5f, 21f, 21f, 5f, actionBgHover);
    emitIcon(list, lucideStickyNote(), popRectX + 4f, y + 9f, 13f, 13f, actPal);

    // Body snippet lines clipped cleanly above the bottom metadata footer.
    const bodyTop = y + 38f;
    const footerH = 24f;
    const footerTop = y + h - footerH;
    const bodyH = max(24f, footerTop - bodyTop);
    const snippetColor = ColorRgba(noteFg.r, noteFg.g, noteFg.b, 224);

    list.clipPush(x + 10f, bodyTop, w - 20f, bodyH);
    const snippet = buildCardSnippet(doc);
    auto lines = wrapTextLines(snippet, w - 24f, 12.0f, false);
    float ly = bodyTop + 13f;
    const lineStep = 16.5f;
    size_t drawnLines = 0;
    const size_t maxDrawLines = 12;
    foreach (ln; lines)
    {
        if (drawnLines >= maxDrawLines || ly > footerTop + 8f)
            break;
        list.textRun(x + 12f, ly, 12.0f, false, ln, snippetColor);
        ly += lineStep;
        drawnLines++;
    }
    list.clipPop();

    // Multi-band bottom snippet fade-out gradient melting text into sticky paper surface.
    const bool needsFade = lines.length > 7 || (bodyTop + lines.length * lineStep) > (footerTop - 22f);
    if (needsFade)
    {
        enum int bands = 18;
        const fadeH = 44f;
        const fadeTop = footerTop - fadeH;
        const bandH = fadeH / bands + 0.6f;
        foreach (b; 0 .. bands)
        {
            const t = cast(float)(b + 1) / cast(float) bands;
            const alpha = cast(ubyte)(255f * t * t);
            list.fillRect(x + 3f, fadeTop + b * (fadeH / bands), w - 6f, bandH,
                ColorRgba(noteBg.r, noteBg.g, noteBg.b, alpha));
        }
    }

    // Solid bottom footer strip so descenders never bleed below fade + crisp metadata caption.
    list.fillRect(x + 3f, footerTop, w - 6f, footerH - 3f, noteBg);
    list.line(x + 10f, footerTop, x + w - 10f, footerTop, 1.0f,
        isDark ? ColorRgba(255, 255, 255, 26) : ColorRgba(0, 0, 0, 18));

    string meta = doc.folder.length ? doc.folder : "Inbox";
    if (doc.isChecklist)
        meta = format("%s · %s/%s tasks", meta, checklistDoneCount(doc), doc.checklist.length);
    else if (doc.mode == NoteMode.canvas)
        meta = meta ~ " · Canvas";
    const metaFg = ColorRgba(noteFg.r, noteFg.g, noteFg.b, 175);
    list.clipPush(x + 12f, footerTop + 2f, w - 24f, footerH - 4f);
    list.textRun(x + 12f, footerTop + 15.5f, 10.5f, false, meta, metaFg);
    list.clipPop();

    list.clipPop(); // outer rounded-corner inner clip

    // Crisp outer border highlighting selected / hovered / dragging card.
    const borderCol = (isDragging || isSelected)
        ? c.accent
        : (isHovered ? c.focusRing : (isDark ? ColorRgba(255, 255, 255, 42) : ColorRgba(0, 0, 0, 32)));
    const borderW = (isDragging || isSelected) ? 2.0f : (isHovered ? 1.5f : 1.0f);
    list.strokeRect(x, y, w, h, borderCol, borderW, 10f);
}

private Widget boardTopToolbar(ref CatalogState catalog, NoteDoc[] visibleNotes,
    Widget[] extraRightControls) @trusted
{
    auto cap = &catalog;
    Widget[] items;
    items ~= VStack(FieldBox(catalog.search, "Search sticky notes & checklists…", 30))
        .width(240).flexGrow(1);
    items ~= Label(format("%s note(s)", visibleNotes.length), LabelStyle.caption);
    items ~= DropdownButton(
        lucidePlus(),
        "New",
        () @safe {
            if (cap.onOpenNewMenu !is null)
                cap.onOpenNewMenu(cap.newBtnX, cap.newBtnY, cap.newBtnW, cap.newBtnH);
        },
        ButtonVariant.accent,
        (float x, float y, float w, float h) @safe {
            cap.newBtnX = x;
            cap.newBtnY = y;
            cap.newBtnW = w;
            cap.newBtnH = h;
        });
    foreach (c; extraRightControls)
        items ~= c;
    return hintSurface(
        HStack(items)
            .spacing(8)
            .paddingXY(12, 8)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true);
}

/// Clean scrollable Grid mode displaying tactile sticky-note cards with bottom snippet fade-out.
Widget buildGridBoard(ref CatalogState catalog, bool isDark, float availW,
    void delegate(string id) @safe onOpenNote,
    void delegate(NoteDoc doc) @safe onPopOutSticky) @trusted
{
    auto notes = filteredCatalogNotes(catalog);
    auto cap = &catalog;

    const cols = max(2, cast(int)((max(520f, availW) - 36f) / (StickyCardW + 14f)));

    Widget buildCard(NoteDoc doc) @trusted
    {
        auto rc = gridCardRectFor(doc.id);
        NoteDoc docCopy = doc;
        const selected = catalog.selectedId == doc.id;
        return hintCustomPaint(
            Container()
                .width(StickyCardW)
                .height(StickyCardH)
                .focusable(true)
                .cursor(CursorShape.Pointer)
                .onPointer((PointerEvent ev) @trusted {
                    ubyte act;
                    hitCardHeaderAction(rc.x, rc.y, rc.w, ev.x, ev.y, act);
                    rc.hovered = true;
                    rc.hoveredAction = act;
                    if (ev.phase == PointerPhase.Down
                        && (ev.kind != PointerKind.Mouse || ev.button == PointerButton.Left))
                    {
                        cap.selectedId = docCopy.id;
                        if (act == CardHoverAction.popout)
                        {
                            if (onPopOutSticky !is null)
                                onPopOutSticky(docCopy);
                        }
                        else if (onOpenNote !is null)
                            onOpenNote(docCopy.id);
                    }
                })
                .onContextMenu((float x, float y) @safe {
                    cap.selectedId = docCopy.id;
                    showContextMenu(x, y, noteContextMenuItems(cap, docCopy));
                }),
            (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
                rc.x = x;
                rc.y = y;
                rc.w = w;
                rc.h = h;
                paintStickyPreviewCard(list, docCopy, isDark, selected, rc.hovered, false,
                    rc.hoveredAction, x, y, w, h, tokens);
            });
    }

    Widget[] gridRows;
    for (size_t i = 0; i < notes.length; i += cols)
    {
        Widget[] rowKids;
        const end = min(notes.length, i + cols);
        foreach (j; i .. end)
            rowKids ~= buildCard(notes[j]);
        gridRows ~= HStack(rowKids).spacing(14).alignItems(AlignItems.Start);
    }
    if (!gridRows.length)
    {
        gridRows ~= Card(
            Label("No notes match this filter yet.", LabelStyle.headline),
            Label("Use + New above to create a note, checklist, or sticky card.", LabelStyle.secondary),
        );
    }

    return VStack(
        boardTopToolbar(catalog, notes, null),
        ScrollArea_("grid-board-scroll",
            VStack(gridRows)
                .spacing(14)
                .padding(16)
                .width(Length.percent(100))
                .alignItems(AlignItems.Start))
            .flexGrow(1)
            .width(Length.percent(100))
            .onContextMenu((float x, float y) @safe {
                showContextMenu(x, y, newNoteContextMenuItems(cap));
            }),
    ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private void syncTableOrderCache(ref CatalogState catalog, ref TableBoardState tb, float boardW) @trusted
{
    auto visible = filteredCatalogNotes(catalog);
    bool[] needsPersist = new bool[](visible.length);
    foreach (i, ref d; visible)
        needsPersist[i] = isNaN(d.tableX) || isNaN(d.tableY) || d.tableZ <= 0;

    // First preserve live drag/Z-order in memory BEFORE assigning fallback positions to new notes.
    foreach (i, ref d; visible)
    {
        foreach (ref cached; tb.noteOrderCache)
        {
            if (cached.id == d.id)
            {
                if (!isNaN(cached.tableX) && !isNaN(cached.tableY))
                {
                    d.tableX = cached.tableX;
                    d.tableY = cached.tableY;
                }
                if (cached.tableZ > 0)
                    d.tableZ = cached.tableZ;
                break;
            }
        }
    }

    // Next assign staggered positions & Z-order ONLY to notes still missing them.
    ensureTablePositions(visible, boardW);

    // Persist newly initialized table layout without mutating `updatedIso` so future reloads keep exact Z-order.
    if (catalog.store !is null)
    {
        foreach (i, ref d; visible)
        {
            if (needsPersist[i])
                catalog.store.saveLayoutOnly(d);
        }
    }

    tb.noteOrderCache = visible.dup;
    tb.noteOrderCache.sort!((a, b) {
        if (a.tableZ != b.tableZ)
            return a.tableZ < b.tableZ;
        return a.id < b.id;
    });
}

/// Interactive overlapping desk/table mode: slide cards freely, bring clicked card to front, persist layout.
Widget buildTableBoard(ref CatalogState catalog, ref TableBoardState tb, bool isDark, float availW,
    void delegate(string id) @safe onOpenNote,
    void delegate(NoteDoc doc) @safe onPopOutSticky,
    void delegate() @safe onInvalidate) @trusted
{
    syncTableOrderCache(catalog, tb, availW);
    auto cap = &catalog;
    auto tbp = &tb;

    auto tidyBtn = StyledButton("Tidy Grid", ButtonVariant.bordered, () @trusted {
        if (cap.store is null)
            return;
        auto notes = filteredCatalogNotes(*cap);
        arrangeTableGrid(*cap.store, notes, tbp.lastCanvasW > 120f ? tbp.lastCanvasW : availW);
        tbp.panX = 0f;
        tbp.panY = 0f;
        tbp.noteOrderCache = null;
        syncTableOrderCache(*cap, *tbp, tbp.lastCanvasW);
        if (onInvalidate !is null)
            onInvalidate();
    });

    auto cascadeBtn = StyledButton("Cascade", ButtonVariant.bordered, () @trusted {
        if (cap.store is null)
            return;
        auto notes = filteredCatalogNotes(*cap);
        arrangeTableCascade(*cap.store, notes);
        tbp.panX = 0f;
        tbp.panY = 0f;
        tbp.noteOrderCache = null;
        syncTableOrderCache(*cap, *tbp, tbp.lastCanvasW);
        if (onInvalidate !is null)
            onInvalidate();
    });

    auto resetBtn = StyledButton("Reset View", ButtonVariant.bordered, () @safe {
        tbp.panX = 0f;
        tbp.panY = 0f;
        if (onInvalidate !is null)
            onInvalidate();
    });

    auto toolbar = boardTopToolbar(catalog, tb.noteOrderCache, [tidyBtn, cascadeBtn, resetBtn]);

    auto tableSurface = hintCustomPaint(
        Canvas()
            .width(Length.percent(100))
            .flexGrow(1)
            .clipContent(true)
            .focusable(true)
            .draggable(true)
            .cursor(tb.dragNoteId.length ? CursorShape.Grabbing
                : (tb.hoveredNoteId.length && tb.hoveredAction == CardHoverAction.none
                    ? CursorShape.Grab : (tb.hoveredAction != CardHoverAction.none ? CursorShape.Pointer : CursorShape.Default)))
            .onWheel((WheelEvent ev) @safe {
                if (ev.shift)
                    tbp.panX = clamp(tbp.panX + ev.dy * 32f, -3000f, 1200f);
                else
                    tbp.panY = clamp(tbp.panY + ev.dy * 32f, -3000f, 1200f);
                if (onInvalidate !is null)
                    onInvalidate();
                return true;
            })
            .onPointer((PointerEvent ev) @trusted {
                const originX = tbp.lastCanvasX + tbp.panX;
                const originY = tbp.lastCanvasY + tbp.panY;

                if (ev.phase == PointerPhase.Down
                    && (ev.kind != PointerKind.Mouse || ev.button == PointerButton.Left))
                {
                    tbp.dragNoteId = null;
                    tbp.panning = false;
                    tbp.movedPastSlop = false;
                    tbp.pressStartX = ev.x;
                    tbp.pressStartY = ev.y;

                    // Strict reverse Z-order hit test so topmost overlapping card always wins.
                    foreach_reverse (idx, ref doc; tbp.noteOrderCache)
                    {
                        const cx = originX + doc.tableX;
                        const cy = originY + doc.tableY;
                        if (ev.x >= cx && ev.x <= cx + StickyCardW && ev.y >= cy && ev.y <= cy + StickyCardH)
                        {
                            // Snapshot values BEFORE mutating/reordering noteOrderCache so `ref doc` never aliases another slot.
                            const clickedId = doc.id;
                            NoteDoc clickedDoc = doc;
                            const clickedCx = cx;
                            const clickedCy = cy;

                            ubyte act;
                            hitCardHeaderAction(clickedCx, clickedCy, StickyCardW, ev.x, ev.y, act);
                            cap.selectedId = clickedId;
                            if (act == CardHoverAction.open)
                            {
                                if (onOpenNote !is null)
                                    onOpenNote(clickedId);
                                return;
                            }
                            if (act == CardHoverAction.popout)
                            {
                                if (onPopOutSticky !is null)
                                    onPopOutSticky(clickedDoc);
                                return;
                            }

                            if (idx + 1 < tbp.noteOrderCache.length || tbp.noteOrderCache[idx].tableZ <= 0)
                            {
                                int maxZ = 0;
                                foreach (ref other; tbp.noteOrderCache)
                                    if (other.tableZ > maxZ)
                                        maxZ = other.tableZ;
                                tbp.noteOrderCache[idx].tableZ = maxZ + 1;
                                NoteDoc moved = tbp.noteOrderCache[idx];
                                foreach (k; idx .. tbp.noteOrderCache.length - 1)
                                    tbp.noteOrderCache[k] = tbp.noteOrderCache[k + 1];
                                tbp.noteOrderCache[$ - 1] = moved;
                            }

                            tbp.dragNoteId = clickedId;
                            tbp.dragOffsetX = ev.x - clickedCx;
                            tbp.dragOffsetY = ev.y - clickedCy;
                            if (onInvalidate !is null)
                                onInvalidate();
                            return;
                        }
                    }

                    // Empty desk space: pan the table canvas.
                    tbp.panning = true;
                    tbp.panStartX = ev.x;
                    tbp.panStartY = ev.y;
                    tbp.panOrigX = tbp.panX;
                    tbp.panOrigY = tbp.panY;
                    return;
                }

                if (ev.phase == PointerPhase.Move)
                {
                    if (tbp.dragNoteId.length)
                    {
                        const dx = ev.x - tbp.pressStartX;
                        const dy = ev.y - tbp.pressStartY;
                        if (dx * dx + dy * dy > 25f)
                            tbp.movedPastSlop = true;
                        foreach (ref doc; tbp.noteOrderCache)
                        {
                            if (doc.id == tbp.dragNoteId)
                            {
                                doc.tableX = clamp(ev.x - tbp.dragOffsetX - originX, -400f, 6000f);
                                doc.tableY = clamp(ev.y - tbp.dragOffsetY - originY, -400f, 6000f);
                                break;
                            }
                        }
                        if (onInvalidate !is null)
                            onInvalidate();
                        return;
                    }
                    if (tbp.panning)
                    {
                        tbp.panX = clamp(tbp.panOrigX + (ev.x - tbp.panStartX), -3000f, 1200f);
                        tbp.panY = clamp(tbp.panOrigY + (ev.y - tbp.panStartY), -3000f, 1200f);
                        if (onInvalidate !is null)
                            onInvalidate();
                        return;
                    }

                    // Passive hover detection in reverse Z-order.
                    string newHover;
                    ubyte newAct = CardHoverAction.none;
                    foreach_reverse (ref doc; tbp.noteOrderCache)
                    {
                        const cx = originX + doc.tableX;
                        const cy = originY + doc.tableY;
                        if (ev.x >= cx && ev.x <= cx + StickyCardW && ev.y >= cy && ev.y <= cy + StickyCardH)
                        {
                            newHover = doc.id;
                            hitCardHeaderAction(cx, cy, StickyCardW, ev.x, ev.y, newAct);
                            break;
                        }
                    }
                    if (newHover != tbp.hoveredNoteId || newAct != tbp.hoveredAction)
                    {
                        tbp.hoveredNoteId = newHover;
                        tbp.hoveredAction = newAct;
                        if (onInvalidate !is null)
                            onInvalidate();
                    }
                    return;
                }

                if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
                {
                    if (tbp.dragNoteId.length)
                    {
                        const droppedId = tbp.dragNoteId;
                        if (cap.store !is null)
                        {
                            foreach (ref doc; tbp.noteOrderCache)
                            {
                                if (doc.id == droppedId)
                                {
                                    cap.store.saveLayoutOnly(doc);
                                    break;
                                }
                            }
                        }
                        if (!tbp.movedPastSlop && ev.phase == PointerPhase.Up)
                        {
                            const now = MonoTime.currTime;
                            if (tbp.lastClickNoteId == droppedId && (now - tbp.lastClickTime) < 420.msecs)
                            {
                                tbp.lastClickNoteId = null;
                                tbp.dragNoteId = null;
                                if (onOpenNote !is null)
                                    onOpenNote(droppedId);
                                return;
                            }
                            tbp.lastClickNoteId = droppedId;
                            tbp.lastClickTime = now;
                        }
                        tbp.dragNoteId = null;
                        tbp.movedPastSlop = false;
                        if (onInvalidate !is null)
                            onInvalidate();
                    }
                    tbp.panning = false;
                }
            })
            .onContextMenu((float x, float y) @trusted {
                const ox = tbp.lastCanvasX + tbp.panX;
                const oy = tbp.lastCanvasY + tbp.panY;
                foreach_reverse (ref doc; tbp.noteOrderCache)
                {
                    const cx = ox + doc.tableX;
                    const cy = oy + doc.tableY;
                    if (x >= cx && x <= cx + StickyCardW && y >= cy && y <= cy + StickyCardH)
                    {
                        cap.selectedId = doc.id;
                        showContextMenu(x, y, noteContextMenuItems(cap, doc));
                        return;
                    }
                }
                showContextMenu(x, y, newNoteContextMenuItems(cap));
            }),
        (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
            tbp.lastCanvasX = x;
            tbp.lastCanvasY = y;
            tbp.lastCanvasW = w;
            tbp.lastCanvasH = h;

            const c = tokens.colors;
            list.fillRect(x, y, w, h, c.groupedBackground);

            // Subtle pan-aligned desk dot grid.
            const dotCol = isDark ? ColorRgba(255, 255, 255, 24) : ColorRgba(0, 0, 0, 22);
            const step = 32f;
            float ox = (tbp.panX % step);
            if (ox < 0) ox += step;
            float oy = (tbp.panY % step);
            if (oy < 0) oy += step;
            for (float gy = y + oy; gy < y + h; gy += step)
                for (float gx = x + ox; gx < x + w; gx += step)
                    list.fillRect(gx, gy, 1.5f, 1.5f, dotCol);

            // Render overlapping sticky cards in ascending Z-order.
            foreach (ref doc; tbp.noteOrderCache)
            {
                const cx = x + tbp.panX + doc.tableX;
                const cy = y + tbp.panY + doc.tableY;
                if (cx + StickyCardW < x - 24f || cx > x + w + 24f
                    || cy + StickyCardH < y - 24f || cy > y + h + 24f)
                    continue;
                const isDragging = tbp.dragNoteId == doc.id;
                const isSelected = cap.selectedId == doc.id;
                const isHovered = tbp.hoveredNoteId == doc.id;
                const act = isHovered ? tbp.hoveredAction : CardHoverAction.none;
                paintStickyPreviewCard(list, doc, isDark, isSelected, isHovered, isDragging, act,
                    cx, cy, StickyCardW, StickyCardH, tokens);
            }
        });

    auto footerHint = hintSurface(
        HStack(
            Label("Drag any note to slide & overlap · Click card to bring to front · Double-click or click Open icon to edit", LabelStyle.caption),
            Spacer(),
            Label(format("Pan: %.0f, %.0f", tb.panX, tb.panY), LabelStyle.caption),
        ).spacing(8).paddingXY(12, 5).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar);

    return VStack(toolbar, tableSurface, footerHint)
        .spacing(0)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

unittest
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir;
    import std.path : buildPath;

    NoteDoc[] docs;
    foreach (i; 0 .. 4)
        docs ~= newNote("Card " ~ to!string(i));
    ensureTablePositions(docs, 800f);
    foreach (i, ref d; docs)
    {
        assert(!isNaN(d.tableX) && !isNaN(d.tableY));
        assert(d.tableZ == cast(int)(i + 1));
    }

    auto dir = buildPath(tempDir(), "notorious-board-ut-" ~ docs[0].id[0 .. 8]);
    mkdirRecurse(dir);
    scope (exit)
        rmdirRecurse(dir);
    NoteStore st;
    st.rootDir = dir;
    st.save(docs[0]);
    const savedIso = docs[0].updatedIso;
    docs[0].tableX = 123.5f;
    docs[0].tableY = 245.5f;
    docs[0].tableZ = 9;
    st.saveLayoutOnly(docs[0]);
    auto round = st.load(docs[0].id);
    assert(round.tableX == 123.5f && round.tableY == 245.5f);
    assert(round.tableZ == 9);
    assert(round.updatedIso == savedIso);
}

unittest
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir;
    import std.path : buildPath;

    // Regression: clicking/dragging overlapping Canvas cards must never alias another card via sort!,
    // teleport other cards under the clicked one, or let un-dragged cards jump on top after reload.
    auto n0 = newNote("Bottom Card");
    n0.tableX = 40f;
    n0.tableY = 40f;
    n0.tableZ = 1;
    auto n1 = newNote("Middle Card");
    n1.tableX = 120f;
    n1.tableY = 80f;
    n1.tableZ = 2;
    auto n2 = newNote("Top Card");
    n2.tableX = 180f;
    n2.tableY = 120f;
    n2.tableZ = 0; // Uninitialized Z on disk, like untouched notes before this fix.

    auto dir = buildPath(tempDir(), "notorious-board-zorder-ut-" ~ n0.id[0 .. 8]);
    mkdirRecurse(dir);
    scope (exit)
        rmdirRecurse(dir);
    NoteStore st;
    st.rootDir = dir;
    st.save(n0);
    st.save(n1);
    st.save(n2);

    CatalogState cat;
    cat.store = &st;
    TableBoardState tb;

    DuiApp app;
    app.init((ref UiBuilder ui) @trusted => buildTableBoard(cat, tb, true, 900f, null, null, () @safe {
        app.requestRebuild();
    }), new SoftwareBackend(960, 720));
    app.resize(960, 720);
    app.frame();

    assert(tb.noteOrderCache.length == 3);
    // Initial sync persisted missing Z for n2 and placed it on top of n0/n1.
    assert(tb.noteOrderCache[0].id == n0.id);
    assert(tb.noteOrderCache[1].id == n1.id);
    assert(tb.noteOrderCache[2].id == n2.id);

    const ox = tb.lastCanvasX + tb.panX;
    const oy = tb.lastCanvasY + tb.panY;

    // 1. Click non-overlapping exposed portion of bottom card (n0 at 40,40 .. 286,266) and drag it.
    const click0X = ox + 55f;
    const click0Y = oy + 55f;
    assert(app.pointerAndFrame(mouseDown(click0X, click0Y)));
    assert(tb.dragNoteId == n0.id);
    assert(tb.noteOrderCache[$ - 1].id == n0.id);
    assert(app.pointerAndFrame(mouseMove(click0X + 90f, click0Y + 50f, true)));
    assert(app.pointerAndFrame(mouseUp(click0X + 90f, click0Y + 50f)));

    // Verify ONLY n0 moved; n1 & n2 kept their exact original coordinates.
    NoteDoc after0, after1, after2;
    foreach (ref d; tb.noteOrderCache)
    {
        if (d.id == n0.id) after0 = d;
        else if (d.id == n1.id) after1 = d;
        else if (d.id == n2.id) after2 = d;
    }
    assert(after0.tableX > 125f && after0.tableX < 135f);
    assert(after0.tableY > 85f && after0.tableY < 95f);
    assert(after1.tableX == 120f && after1.tableY == 80f);
    assert(after2.tableX == 180f && after2.tableY == 120f);

    // 2. Now n0 is on top of overlap region (e.g. around ox+200, oy+150 where n0, n1, n2 overlap).
    //    Clicking and dragging the topmost card (n0) must drag n0 ONLY, never n1 or n2 underneath!
    const topHitX = ox + after0.tableX + 80f;
    const topHitY = oy + after0.tableY + 80f;
    assert(app.pointerAndFrame(mouseDown(topHitX, topHitY)));
    assert(tb.dragNoteId == n0.id);
    assert(app.pointerAndFrame(mouseMove(topHitX + 40f, topHitY + 20f, true)));
    assert(app.pointerAndFrame(mouseUp(topHitX + 40f, topHitY + 20f)));
    foreach (ref d; tb.noteOrderCache)
    {
        if (d.id == n1.id) assert(d.tableX == 120f && d.tableY == 80f);
        if (d.id == n2.id) assert(d.tableX == 180f && d.tableY == 120f);
    }

    // 3. Simulate leaving Canvas mode and returning (clearing in-memory cache and reloading from disk).
    tb.noteOrderCache = null;
    syncTableOrderCache(cat, tb, 900f);
    assert(tb.noteOrderCache[$ - 1].id == n0.id);
}
