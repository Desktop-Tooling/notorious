/// Responsive 3-pane workspace + SplitPane dividers + windowed/headless hosts for Notorious.
module notorious.host;

import std.algorithm : clamp;
import std.conv : to;
import std.format : format;
import std.path : buildPath, dirName;
import std.stdio;
import dew;
import dew.inspect : auditLayout, LayoutIssueKind;
import dui;
import dui.color_picker;
import dui.context_menu : buildContextMenu, ContextMenuItem, measureContextMenuSize, setContextMenuPresenter;
import dui.controls;
import dui.deep_link : DeepLinkController;
import dui.font_size_picker;
import dui.icons_lucide;
import dui.mode_toggle : ModeOption, ModeThroggle;
import dui.scrollbar : ScrollbarStyle;
import dui.segmented_group : CompoundModeToggle, SegmentItem;
import dui.split_button;
import dui.split_pane;
import dui.updates_diagnostics;
import app_essentials;
import notorious.versioninfo;
import notorious.ui_kit;
import notorious.model;
import notorious.settings;
import notorious.store;
import notorious.catalog_ui;
import notorious.board_ui;
import notorious.copy_as;
import notorious.editor_ui;
import notorious.about;
import notorious.sticky_ui;
import notorious.debug_dump;

enum Screen : ubyte
{
    workspace,
    catalog,
    editor,
    settings,
    about,
    help_,
}

struct AppSession
{
    NoteStore store;
    NotoriousSettings settings;
    Screen screen = Screen.workspace;
    WorkspaceMode workspaceMode = WorkspaceMode.classic;
    CatalogState catalog;
    TableBoardState tableBoard;
    EditorState editor;
    AppEssentials essentials;
    DeepLinkController deepLink;
    State!bool updAutoCheck = State!bool(true);
    State!bool updVerboseLogs = State!bool(false);
    State!string updFeedback = State!string("");
    State!int tick = State!int(0);
    State!float sidebarWidth = State!float(180f);
    State!float catalogWidth = State!float(264f);
    NodeId hideCloseBtnId;
    float[4] closeBtnRect = [0f, 0f, 0f, 0f];
    bool isDark;
    ContextMenuItem[] activeContextMenuItems;
    void delegate() @safe onHideMain;
    void delegate() @safe onMinimize;
    void delegate() @safe onMaximizeRestore;
    bool delegate() @safe isMaximized;
    void delegate(NoteDoc) @safe onOpenSticky;
    void delegate(bool dark) @safe onThemeChanged;
}

private void initEssentials(ref AppSession s) @trusted
{
    if (s.essentials !is null)
        return;
    auto dataRoot = dirName(s.store.rootDir);
    BuildInfo binfo;
    binfo.appId = "notorious";
    binfo.appName = appName;
    binfo.appVersion = appVersion;
    binfo.toolkit = "D + dui / dew / tgc";
    binfo.repoSlug = "Desktop-Tooling/notorious";
    binfo.wingetId = "DesktopTooling.Notorious";
    binfo.issuesUrl = "https://github.com/Desktop-Tooling/notorious/issues";
    binfo.logsDir = buildPath(dataRoot, "logs");
    binfo.configDir = dataRoot;
    binfo.dataDir = dataRoot;
    s.essentials = new AppEssentials(binfo, false);
    auto snap = s.essentials.snapshot();
    s.updAutoCheck = snap.autoCheckEnabled;
    s.updVerboseLogs = snap.verboseLogging;
}

void wireCatalog(ref AppSession s) @trusted
{
    s.catalog.store = &s.store;
    s.settings = loadNotoriousSettings(s.store.rootDir);
    s.workspaceMode = parseWorkspaceMode(s.settings.workspaceMode);
    s.sidebarWidth = clamp(s.settings.sidebarWidth, 140f, 340f);
    s.catalogWidth = clamp(s.settings.catalogWidth, 220f, 520f);
    if (s.settings.hasThemeOverride)
        s.isDark = s.settings.isDark;

    s.editor.fontSize = clamp(s.settings.fontSize, 8, 72);
    s.editor.copyAs.sourceWidth = clamp(s.settings.sourceNavWidth, 220f, 760f);
    s.editor.colorPicker = new ColorPickerState();
    s.editor.colorPicker.customColors = s.settings.customColors.dup;
    s.editor.fontSizePicker = new FontSizePickerState(s.settings.fontSize);

    auto sp = &s;
    s.editor.colorPicker.onCustomSaved = (ColorRgba c) @trusted {
        addCustomColor(sp.settings, c);
        saveNotoriousSettings(sp.store.rootDir, sp.settings);
    };
    s.editor.onSettingsChanged = () @trusted {
        sp.settings.fontSize = sp.editor.fontSize.value;
        sp.settings.sourceNavWidth = sp.editor.copyAs.sourceWidth.value;
        sp.settings.sidebarWidth = sp.sidebarWidth.value;
        sp.settings.catalogWidth = sp.catalogWidth.value;
        saveNotoriousSettings(sp.store.rootDir, sp.settings);
    };

    initEssentials(s);

    auto existing = s.store.listAll();
    if (existing.length && !s.editor.doc.id.length)
    {
        s.catalog.selectedId = existing[0].id;
        s.editor.store = &s.store;
        s.editor.doc = existing[0];
        syncFromDoc(s.editor);
    }

    s.editor.onBack = () @safe {
        sp.screen = Screen.workspace;
        sp.tick = sp.tick.value + 1;
    };
    s.editor.onSaved = () @safe {
        sp.catalog.selectedId = sp.editor.doc.id;
        sp.tableBoard.noteOrderCache = null;
        sp.tick = sp.tick.value + 1;
    };
    s.editor.onPopOutSticky = (NoteDoc d) @safe {
        if (sp.onOpenSticky !is null)
            sp.onOpenSticky(d);
    };
    s.editor.onDeleted = (string deletedId) @safe {
        auto rest = sp.store.listAll();
        if (rest.length)
        {
            sp.editor.doc = rest[0];
            sp.catalog.selectedId = rest[0].id;
            syncFromDoc(sp.editor);
            resetEditorUndo(sp.editor);
        }
        else
        {
            auto blank = newNote("Untitled", sp.catalog.filterMode == SidebarFilter.folder ? sp.catalog.activeFolder : "Inbox");
            sp.store.save(blank);
            sp.editor.doc = blank;
            sp.catalog.selectedId = blank.id;
            syncFromDoc(sp.editor);
            resetEditorUndo(sp.editor);
        }
        sp.tick = sp.tick.value + 1;
    };

    s.catalog.onNew = () @safe {
        auto folder = sp.catalog.filterMode == SidebarFilter.folder ? sp.catalog.activeFolder : "Inbox";
        auto n = newNote("Untitled Note", folder, false);
        sp.store.save(n);
        sp.tableBoard.noteOrderCache = null;
        openEditor(*sp, n.id);
    };
    s.catalog.onNewChecklist = () @safe {
        auto folder = sp.catalog.filterMode == SidebarFilter.folder ? sp.catalog.activeFolder : "Inbox";
        auto n = newNote("New Checklist", folder, true);
        sp.store.save(n);
        sp.tableBoard.noteOrderCache = null;
        openEditor(*sp, n.id);
    };
    s.catalog.onNewSticky = () @safe {
        auto folder = sp.catalog.filterMode == SidebarFilter.folder ? sp.catalog.activeFolder : "Inbox";
        auto n = newNote("Sticky Note", folder, false);
        sp.store.save(n);
        sp.tableBoard.noteOrderCache = null;
        if (sp.onOpenSticky !is null)
            sp.onOpenSticky(n);
        sp.tick = sp.tick.value + 1;
    };
    s.catalog.onNewInFolder = (string folderName, bool asChecklist) @safe {
        auto n = newNote(asChecklist ? "New Checklist" : "Untitled Note", folderName, asChecklist);
        sp.store.save(n);
        sp.tableBoard.noteOrderCache = null;
        sp.catalog.filterMode = SidebarFilter.folder;
        sp.catalog.activeFolder = folderName;
        openEditor(*sp, n.id);
    };
    s.catalog.onDuplicate = (string id) @safe {
        duplicateNote(*sp, id);
    };
    s.catalog.onTogglePin = (string id) @trusted {
        auto d = sp.store.load(id);
        d.pinned = !d.pinned;
        sp.store.save(d);
        if (sp.editor.doc.id == id)
            sp.editor.doc.pinned = d.pinned;
        sp.tableBoard.noteOrderCache = null;
        sp.tick = sp.tick.value + 1;
    };
    s.catalog.onPopOutSticky = (string id) @trusted {
        if (sp.editor.doc.id == id)
            saveNoteIfDirty(sp.editor);
        auto d = sp.store.load(id);
        if (sp.onOpenSticky !is null)
            sp.onOpenSticky(d);
    };
    s.catalog.onConvertChecklist = (string id) @trusted {
        if (sp.editor.doc.id == id)
        {
            toggleChecklistConversion(sp.editor);
            return;
        }
        auto d = sp.store.load(id);
        if (d.isChecklist)
            convertChecklistToNote(d);
        else
            convertNoteToChecklist(d);
        sp.store.save(d);
        sp.tableBoard.noteOrderCache = null;
        sp.tick = sp.tick.value + 1;
    };
    s.catalog.onDeleteNote = (string id) @trusted {
        sp.store.remove(id);
        sp.tableBoard.noteOrderCache = null;
        if (sp.editor.doc.id == id)
        {
            if (sp.editor.onDeleted !is null)
                sp.editor.onDeleted(id);
        }
        else
        {
            sp.tick = sp.tick.value + 1;
        }
    };
    s.catalog.onOpen = (string id) @safe { openEditor(*sp, id); };
    s.catalog.onSettings = () @safe { sp.screen = Screen.settings; sp.tick = sp.tick.value + 1; };
    s.catalog.onAbout = () @safe { sp.screen = Screen.about; sp.tick = sp.tick.value + 1; };
    s.catalog.onHelp = () @safe { sp.screen = Screen.help_; sp.tick = sp.tick.value + 1; };
    s.catalog.onChanged = () @safe {
        sp.screen = Screen.workspace;
        auto vis = filteredCatalogNotes(sp.catalog);
        if (vis.length)
        {
            bool found = false;
            foreach (ref d; vis)
                if (d.id == sp.catalog.selectedId)
                {
                    found = true;
                    break;
                }
            if (!found)
                openEditor(*sp, vis[0].id);
        }
        sp.tick = sp.tick.value + 1;
    };
    s.catalog.onDump = () @safe {
        auto p = writeDebugDump(sp.store);
        sp.catalog.status = "Dump: " ~ p;
        sp.tick = sp.tick.value + 1;
    };
}

void duplicateNote(ref AppSession s, string id) @trusted
{
    import std.uuid : randomUUID;
    if (s.editor.doc.id == id)
        saveNoteIfDirty(s.editor);
    auto orig = s.store.load(id);
    auto copy = cloneNoteDoc(orig);
    copy.id = randomUUID().toString;
    copy.title = (orig.title.length ? orig.title : "Untitled") ~ " (Copy)";
    copy.pinned = false;
    copy.tableX = float.nan;
    copy.tableY = float.nan;
    s.store.save(copy);
    s.tableBoard.noteOrderCache = null;
    openEditor(s, copy.id);
}

void openEditor(ref AppSession s, string id) @trusted
{
    if (s.editor.store !is null && s.editor.doc.id.length && s.editor.doc.id != id)
        saveNoteIfDirty(s.editor);
    s.editor.store = &s.store;
    s.editor.doc = s.store.load(id);
    s.catalog.selectedId = id;
    syncFromDoc(s.editor);
    resetEditorUndo(s.editor);
    if (!s.editor.doc.spans.length)
    {
        s.editor.fontSize = clamp(s.settings.fontSize, 8, 72);
        if (s.editor.fontSizePicker !is null)
            s.editor.fontSizePicker.customSizeInput = to!string(s.editor.fontSize.value);
    }
    s.editor.status = "";
    s.screen = Screen.workspace;
    s.tick = s.tick.value + 1;
}

private ContextMenuPresenter makeMainContextPresenter(ref AppSession s, ref DuiApp app) @trusted
{
    auto sp = &s;
    auto ap = &app;
    return (float x, float y, ContextMenuItem[] items) @trusted {
        sp.activeContextMenuItems = items;
        float mw, mh;
        measureContextMenuSize(items, mw, mh);
        ap.overlays.openAtPoint("context-menu", x, y, mw, mh);
        ap.requestRebuild();
    };
}

private void setupOverlays(ref AppSession s, ref DuiApp app) @trusted
{
    auto sp = &s;
    auto ap = &app;
    setContextMenuPresenter(makeMainContextPresenter(s, app));
    s.catalog.onOpenNewMenu = (float ax, float ay, float aw, float ah) @trusted {
        if (ap.overlays.activeId == "new-note-menu")
        {
            ap.overlays.close();
            ap.requestRebuild();
            return;
        }
        auto items = newNoteContextMenuItems(&sp.catalog);
        float mw, mh;
        measureContextMenuSize(items, mw, mh);
        ap.overlays.openMenuBelowAnchor("new-note-menu", ax, ay, aw, ah, mw, mh);
        ap.requestRebuild();
    };
    if (app.buildOverlay !is null)
        return;
    app.buildOverlay = (ref UiBuilder ui, float ow, float oh) @trusted {
        if (ap.overlays.activeId == "context-menu")
        {
            return buildContextMenu(sp.activeContextMenuItems, () @safe {
                ap.overlays.close();
                ap.requestRebuild();
            });
        }
        if (ap.overlays.activeId == "new-note-menu")
        {
            return buildContextMenu(newNoteContextMenuItems(&sp.catalog), () @safe {
                ap.overlays.close();
                ap.requestRebuild();
            });
        }
        if (ap.overlays.activeId == "color-picker")
        {
            if (sp.editor.colorPicker.customDialogOpen)
            {
                return buildCustomColorDialog(sp.editor.colorPicker, sp.isDark,
                    (ColorRgba c) @safe {
                        pushUndo(sp.editor);
                        sp.editor.doc.background = c;
                        sp.editor.dirty = true;
                        sp.editor.colorPicker.customDialogOpen = false;
                        saveNote(sp.editor);
                        ap.overlays.close();
                        ap.requestRebuild();
                    },
                    () @safe {
                        sp.editor.colorPicker.customDialogOpen = false;
                        ap.requestRebuild();
                    });
            }
            return buildColorPickerPopover(sp.editor.doc.background, sp.isDark, sp.editor.colorPicker,
                (ColorRgba c) @safe {
                    pushUndo(sp.editor);
                    sp.editor.doc.background = c;
                    sp.editor.dirty = true;
                    saveNote(sp.editor);
                    ap.requestRebuild();
                },
                () @safe {
                    ap.overlays.open("color-picker", ap.overlays.anchorX, ap.overlays.anchorY, 24, 24, 340, 310);
                },
                () @safe { ap.overlays.close(); });
        }
        if (ap.overlays.activeId == "copy-menu")
        {
            return buildSplitDropdownMenu(
                buildCopyMenuActions(sp.editor.doc, sp.editor.copyAs, sp.editor.status),
                () @safe {
                    ap.overlays.close();
                    ap.requestRebuild();
                });
        }
        if (ap.overlays.activeId == "font-menu")
        {
            return buildFontSizeDropdownMenu(
                sp.editor.fontSize.value,
                sp.editor.fontSizePicker,
                (int sz) @safe {
                    sp.editor.fontSize = sz;
                    sp.editor.fontSizePicker.customSizeInput = to!string(sz);
                    if (sp.editor.onSettingsChanged !is null)
                        sp.editor.onSettingsChanged();
                    ap.requestRebuild();
                },
                () @safe { ap.overlays.close(); });
        }
        return Spacer(0);
    };
}

private Widget renderUpdatesPane(ref AppSession s, ref DuiApp app) @trusted
{
    initEssentials(s);
    auto snap = s.essentials.snapshot();
    if (snap.autoCheckEnabled != s.updAutoCheck.value)
        s.essentials.setAutoCheck(s.updAutoCheck.value);
    if (snap.verboseLogging != s.updVerboseLogs.value)
        s.essentials.setVerboseLogging(s.updVerboseLogs.value);

    UpdatesDiagnosticsModel m;
    m.appName = snap.appName;
    m.currentVersion = snap.currentVersion;
    m.buildId = snap.buildId;
    m.installChannel = snap.installChannel;
    m.updatePolicy = snap.updatePolicy;
    m.updateStatus = snap.updateStatus;
    m.statusMessage = snap.statusMessage;
    m.latestVersion = snap.latestVersion;
    m.managedCommand = snap.managedCommand;
    m.releaseNotesUrl = snap.releaseNotesUrl;
    m.canApply = snap.canApply;
    m.busy = snap.busy;
    m.osVersion = snap.osVersion;
    m.toolkit = snap.toolkit;
    m.daemonStatus = snap.daemonStatus;
    m.configDir = snap.configDir;
    m.dataDir = snap.dataDir;
    m.executablePath = snap.executablePath;
    m.logFilePath = snap.logFilePath;
    m.logsDir = snap.logsDir;
    m.feedbackMessage = s.updFeedback.value;

    UpdatesDiagnosticsActions acts;
    auto ess = s.essentials;
    auto sp = &s;
    auto ap = &app;
    acts.onCheckForUpdates = () @trusted {
        auto st = ess.checkForUpdates();
        sp.updFeedback = st.statusMessage;
    };
    acts.onInstallUpdate = () @trusted { ess.installUpdate(); };
    acts.onCopyDebugInfo = () @trusted {
        sp.updFeedback = ess.copyDebugInfo() ? "Copied redacted debug info." : "Copy unavailable.";
    };
    acts.onExportDebugDump = () @trusted {
        sp.updFeedback = "Exported debug dump to " ~ ess.exportDebugDumpFile();
    };
    acts.onOpenLogFile = () @trusted { ess.openLogFile(); };
    acts.onOpenLogsFolder = () @trusted { ess.openLogsFolder(); };

    auto appearanceCard = Card(
        Label("Appearance & Typography", LabelStyle.title3),
        SettingRow(
            "Theme",
            "Switch between light and dark surfaces",
            CompoundModeToggle(
                "settings-theme",
                [
                    SegmentItem("Light", lucideSun(), true),
                    SegmentItem("Dark", lucideMoon(), true),
                ],
                s.isDark ? 1 : 0,
                (size_t idx) @trusted {
                    const nextDark = idx == 1;
                    if (nextDark == sp.isDark)
                        return;
                    sp.isDark = nextDark;
                    sp.settings.hasThemeOverride = true;
                    sp.settings.isDark = nextDark;
                    saveNotoriousSettings(sp.store.rootDir, sp.settings);
                    ap.theme.setMode(nextDark ? ThemeMode.dark : ThemeMode.light);
                    if (sp.onThemeChanged !is null)
                        sp.onThemeChanged(nextDark);
                    ap.requestRebuild();
                })),
        SettingRow(
            "Scrollbar Mode",
            s.settings.scrollbarStyle == "macos"
                ? "Overlay bars fade in only while scrolling."
                : "Thin bars widen smoothly as the pointer approaches.",
            CompoundModeToggle(
                "settings-scrollbar",
                [
                    SegmentItem("Proximity Expand", null, true),
                    SegmentItem("macOS Overlay", null, true),
                ],
                s.settings.scrollbarStyle == "macos" ? 1 : 0,
                (size_t idx) @trusted {
                    const bool isMac = idx == 1;
                    sp.settings.scrollbarStyle = isMac ? "macos" : "proximity";
                    ap.scrollbars.style = isMac ? ScrollbarStyle.macOsOverlay : ScrollbarStyle.proximityExpand;
                    saveNotoriousSettings(sp.store.rootDir, sp.settings);
                    ap.requestRebuild();
                })),
        SettingRow(
            "Default Editor Font Size",
            "Bundled UI & Editor Sans: Google Sans",
            NumericUpDown(s.settings.fontSize, 8, 72, 1, (int nextSz) @trusted {
                sp.settings.fontSize = nextSz;
                sp.editor.fontSize = nextSz;
                if (sp.editor.fontSizePicker !is null)
                    sp.editor.fontSizePicker.customSizeInput = to!string(nextSz);
                saveNotoriousSettings(sp.store.rootDir, sp.settings);
                ap.requestRebuild();
            }, " pt")),
    );

    auto stickyTaskbarCard = settingAnchor(s.deepLink, "settings.sticky_taskbar", Card(
        Label("Pop-up Sticky Notes Taskbar", LabelStyle.title3),
        Label("Choose how floating Sticky Note windows appear in the Windows taskbar so you can summon them from behind other apps.", LabelStyle.secondary).wrap(true),
        RadioGroup(
            [
                RadioOption("Composite Per-Screen (Default)",
                    "One grouped taskbar entry per monitor brings every sticky on that display forward together."),
                RadioOption("Individual Window per Note",
                    "Each open sticky note displays its own taskbar button and icon."),
            ],
            s.settings.stickyTaskbarMode == "individual" ? 1 : 0,
            (size_t idx) @trusted {
                const nextMode = idx == 1 ? "individual" : "per-screen";
                sp.settings.stickyTaskbarMode = nextMode;
                saveNotoriousSettings(sp.store.rootDir, sp.settings);
                version (Windows)
                {
                    import notorious.win32_host : setStickyTaskbarMode;
                    setStickyTaskbarMode(nextMode);
                }
                ap.requestRebuild();
            }),
    ));

    RenderPolicy curPolicy;
    curPolicy.fontSmoothing = parseFontSmoothingMode(s.settings.fontSmoothing);
    curPolicy.vectorSmoothing = parseVectorSmoothingMode(s.settings.vectorSmoothing);
    app.dew.renderPolicy = curPolicy;

    auto renderingCard = RenderingSettingsCard(curPolicy, (RenderPolicy next) @trusted {
        sp.settings.fontSmoothing = fontSmoothingString(next.fontSmoothing);
        sp.settings.vectorSmoothing = vectorSmoothingString(next.vectorSmoothing);
        ap.dew.renderPolicy = next;
        saveNotoriousSettings(sp.store.rootDir, sp.settings);
        version (Windows)
        {
            import notorious.win32_host : setGdiFontSmoothing;
            setGdiFontSmoothing(next.fontSmoothing);
        }
        ap.requestRebuild();
    }, &s.deepLink);

    return ScrollArea_("settings-scroll",
        VStack(
            Label("Settings & Diagnostics", LabelStyle.title1),
            appearanceCard,
            stickyTaskbarCard,
            renderingCard,
            UpdatesDiagnosticsSection(m, acts, s.updAutoCheck, s.updVerboseLogs, &s.deepLink),
        ).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch));
}

Widget buildRoot(ref AppSession s, ref DuiApp app) @trusted
{
    const vw = app.dew.width > 0 ? app.dew.width : 1180f;
    beginKitBuild(vw);
    setupOverlays(s, app);

    auto sp = &s;
    auto ap = &app;

    const bool ptrInClose = app.lastPointerX >= s.closeBtnRect[0]
        && app.lastPointerX <= s.closeBtnRect[0] + s.closeBtnRect[2]
        && app.lastPointerY >= s.closeBtnRect[1]
        && app.lastPointerY <= s.closeBtnRect[1] + s.closeBtnRect[3]
        && s.closeBtnRect[2] > 0f;
    const closeHovered = ptrInClose || (s.hideCloseBtnId.valid && app.hoveredNode == s.hideCloseBtnId);
    auto closeBtn = SoftCloseButton(
        () @safe {
            if (sp.onHideMain !is null)
                sp.onHideMain();
        },
        &app.anims,
        closeHovered,
        30f,
        13f,
        "main-soft-close")
        .hitTestRole(HitTestRole.closeButton);
    hintPostPaint(closeBtn, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @trusted {
        sp.closeBtnRect = [x, y, w, h];
    });
    s.hideCloseBtnId = closeBtn.id;

    const bool isMax = s.isMaximized !is null && s.isMaximized();
    auto minBtn = VectorIconButton(&iconWinMinimize, () @safe {
        if (sp.onMinimize !is null)
            sp.onMinimize();
    }, ButtonVariant.plain, false, 30f, 13f, SurfaceRole.listRow)
        .hitTestRole(HitTestRole.minimizeButton)
        .cursor(CursorShape.Pointer);
    auto maxBtn = VectorIconButton(isMax ? &iconWinRestore : &iconWinMaximize, () @safe {
        if (sp.onMaximizeRestore !is null)
            sp.onMaximizeRestore();
    }, ButtonVariant.plain, false, 30f, 13f, SurfaceRole.listRow)
        .hitTestRole(HitTestRole.maximizeButton)
        .cursor(CursorShape.Pointer);

    // Centered top bar mode slider-throggle: Classic | Grid | Canvas
    auto modeOptions = [
        ModeOption("Classic", lucideList()),
        ModeOption("Grid", lucideLayoutGrid()),
        ModeOption("Canvas", lucideLayers()),
    ];
    auto modeThroggle = ModeThroggle(
        "workspace-mode",
        modeOptions,
        cast(size_t) s.workspaceMode,
        (size_t idx) @trusted {
            const next = idx <= cast(size_t) WorkspaceMode.canvas ? cast(WorkspaceMode) idx : WorkspaceMode.classic;
            sp.workspaceMode = next;
            sp.screen = Screen.workspace;
            sp.settings.workspaceMode = workspaceModeString(next);
            saveNotoriousSettings(sp.store.rootDir, sp.settings);
            sp.tableBoard.noteOrderCache = null;
            sp.tick = sp.tick.value + 1;
        },
        &app.anims);

    auto topBar = hintSurface(
        HStack(
            VectorIcon(&iconNotoriousGlyph, 20),
            Label("Notorious", LabelStyle.title3),
            Spacer().windowDragRegion(true),
            modeThroggle,
            Spacer().windowDragRegion(true),
            VectorIconButton(s.isDark ? lucideSun() : lucideMoon(), () @trusted {
                sp.isDark = !sp.isDark;
                sp.settings.hasThemeOverride = true;
                sp.settings.isDark = sp.isDark;
                saveNotoriousSettings(sp.store.rootDir, sp.settings);
                ap.theme.setMode(sp.isDark ? ThemeMode.dark : ThemeMode.light);
                if (sp.onThemeChanged !is null)
                    sp.onThemeChanged(sp.isDark);
                ap.requestRebuild();
            }),
            Container().width(4).height(1),
            minBtn,
            maxBtn,
            closeBtn,
        )
            .spacing(6)
            .paddingXY(10, 6)
            .width(Length.percent(100))
            .height(42f)
            .alignItems(AlignItems.Center)
            .windowDragRegion(true),
        SurfaceRole.titleBar, false);

    auto sidebar = buildSidebarPane(s.catalog,
        s.screen == Screen.settings, s.screen == Screen.about, s.screen == Screen.help_);

    auto openColorOverlay = () @trusted {
        const ax = ap.lastPointerX > 0 ? ap.lastPointerX - 80f : 560f;
        const ay = ap.lastPointerY > 0 ? ap.lastPointerY + 6f : 110f;
        if (ap.overlays.activeId == "color-picker")
            ap.overlays.close();
        else
            ap.overlays.open("color-picker", ax, ay, 28, 28, 250, 260);
    };

    auto openCopyOverlay = () @trusted {
        const ax = ap.lastPointerX > 0 ? ap.lastPointerX - 180f : vw - 260f;
        const ay = ap.lastPointerY > 0 ? ap.lastPointerY + 6f : 110f;
        if (ap.overlays.activeId == "copy-menu")
            ap.overlays.close();
        else
            ap.overlays.open("copy-menu", ax, ay, 28, 28, 240, 290, true);
    };

    auto openFontOverlay = () @trusted {
        const ax = ap.lastPointerX > 0 ? ap.lastPointerX - 90f : vw - 360f;
        const ay = ap.lastPointerY > 0 ? ap.lastPointerY + 6f : 142f;
        if (ap.overlays.activeId == "font-menu")
            ap.overlays.close();
        else
            ap.overlays.open("font-menu", ax, ay, 28, 28,
                sp.editor.fontSizePicker.dropdownWidth,
                sp.editor.fontSizePicker.dropdownHeight,
                true);
    };

    Widget mainPane;
    const contentAvailW = vw - clamp(s.sidebarWidth.value, 140f, 340f) - 12f;
    auto openFromBoard = (string id) @trusted {
        sp.workspaceMode = WorkspaceMode.classic;
        sp.settings.workspaceMode = "classic";
        saveNotoriousSettings(sp.store.rootDir, sp.settings);
        openEditor(*sp, id);
    };
    auto popOutFromBoard = (NoteDoc d) @safe {
        if (sp.onOpenSticky !is null)
            sp.onOpenSticky(d);
    };
    auto repaintBoard = () @trusted { ap.requestRebuild(); };

    final switch (s.screen)
    {
    case Screen.workspace:
        final switch (s.workspaceMode)
        {
        case WorkspaceMode.classic:
            if (vw >= 900f)
            {
                auto mid = VStack(buildCatalog(s.catalog, s.isDark, &app.anims))
                    .width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);
                auto ed = VStack(buildEditor(s.editor, s.isDark, &app.overlays, &app.anims,
                        openColorOverlay, openCopyOverlay, openFontOverlay))
                    .width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);
                mainPane = SplitPane("workspace-catalog-split", mid, ed, s.catalogWidth, false, 220f, vw < 1140f ? 220f : 520f,
                    (float nw) @trusted {
                        sp.settings.catalogWidth = nw;
                        saveNotoriousSettings(sp.store.rootDir, sp.settings);
                    });
            }
            else
            {
                mainPane = VStack(buildEditor(s.editor, s.isDark, &app.overlays, &app.anims,
                        openColorOverlay, openCopyOverlay, openFontOverlay))
                    .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            }
            break;
        case WorkspaceMode.grid:
            mainPane = VStack(buildGridBoard(s.catalog, s.isDark, contentAvailW, openFromBoard, popOutFromBoard))
                .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            break;
        case WorkspaceMode.canvas:
            mainPane = VStack(buildTableBoard(s.catalog, s.tableBoard, s.isDark, contentAvailW,
                    openFromBoard, popOutFromBoard, repaintBoard))
                .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            break;
        }
        break;
    case Screen.catalog:
        mainPane = VStack(buildCatalog(s.catalog, s.isDark, &app.anims))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.editor:
        mainPane = VStack(buildEditor(s.editor, s.isDark, &app.overlays, &app.anims,
                openColorOverlay, openCopyOverlay, openFontOverlay))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.settings:
        mainPane = VStack(renderUpdatesPane(s, app))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.about:
        mainPane = VStack(buildAbout())
            .spacing(8).flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.help_:
        mainPane = VStack(
            Label("Help & Keyboard Shortcuts", LabelStyle.title1),
            Label("TickTick-style workflow: organize notes into Folders, Pin urgent notes, and toggle between Note and Checklist anytime.", LabelStyle.body),
            Label("Plain | Doc | Canvas: switch modes anytime. Text -> Canvas is reversible via Undo until diagram shapes exist.", LabelStyle.body),
            Label("Shortcuts: Ctrl+S Save · Ctrl+C Copy selection or HTML · Ctrl+Shift+C Copy as… (Markdown, AsciiDoc, CentrMark, RST, HTML, RTF) · Ctrl+Z/Y Undo/Redo.", LabelStyle.body),
            Label("Report issues: https://github.com/Desktop-Tooling/notorious/issues", LabelStyle.tertiary),
        ).spacing(10).padding(20).flexGrow(1).height(Length.percent(100));
        break;
    }

    auto body = SplitPane("workspace-sidebar-split", sidebar, mainPane, s.sidebarWidth, false, 140f, vw < 1140f ? 150f : 340f,
        (float sw) @trusted {
            sp.settings.sidebarWidth = sw;
            saveNotoriousSettings(sp.store.rootDir, sp.settings);
        });

    return VStack(topBar, Separator(), body)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

void bindEditorStates(ref DuiApp app, ref EditorState ed) @safe
{
    app.bind(ed.title);
    app.bind(ed.folder);
    app.bind(ed.bodyText);
    app.bind(ed.newChecklistText);
    app.bind(ed.canvasQuickText);
    app.bind(ed.activeCanvasTextVal);
    app.bind(ed.status);
    app.bind(ed.fontSize);
    app.bind(ed.bold);
    app.bind(ed.copyAs.open);
    app.bind(ed.copyAs.lastFormat);
    app.bind(ed.copyAs.status);
    app.bind(ed.copyAs.sourceFormatId);
    app.bind(ed.copyAs.sourceText);
    app.bind(ed.copyAs.showNavigator);
    app.bind(ed.copyAs.showPreview);
    app.bind(ed.copyAs.compareMode);
    app.bind(ed.copyAs.sourceWidth);
}

private void bindAllSession(ref DuiApp app, ref AppSession s) @safe
{
    app.bind(s.tick);
    app.bind(s.sidebarWidth);
    app.bind(s.catalogWidth);
    app.bind(s.catalog.search);
    app.bind(s.catalog.viewMode);
    app.bind(s.catalog.status);
    app.bind(s.updAutoCheck);
    app.bind(s.updVerboseLogs);
    app.bind(s.updFeedback);
    bindEditorStates(app, s.editor);
}

void runHeadlessCatalog(ref NoteStore store) @trusted
{
    writeln(appVersionLine());
    AppSession session;
    session.store = store;
    wireCatalog(session);

    DuiApp app;
    bindAllSession(app, session);
    auto sp = &session;
    auto ap = &app;
    app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, new SoftwareBackend(1180, 760));
    app.dew.resize(1180, 760);
    fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
    app.frame();
    writeln("headless OK; notes=", store.listMeta().length,
        " cmds=", app.dew.list.cmds.length);
}

private NoteStore openIsolatedAuditStore(string dirName) @trusted
{
    import std.file : exists, mkdirRecurse, rmdirRecurse;
    import std.path : buildPath;
    import std.process : environment;

    version (Windows)
    {
        auto localApp = environment.get("LOCALAPPDATA", "");
        auto root = buildPath(localApp.length ? localApp : dirName,
            "AgentWorkspace", "temp", "scratch", "notorious-audit", dirName);
    }
    else
    {
        import std.file : tempDir;
        auto root = buildPath(tempDir(), "notorious-audit", dirName);
    }
    if (exists(root))
        rmdirRecurse(root);
    mkdirRecurse(root);
    NoteStore ns;
    ns.rootDir = root;
    ns.ensureSeed();
    return ns;
}

int runSelfTest(ref NoteStore userStore) @trusted
{
    writeln(appVersionLine(), " self-test");
    auto store = openIsolatedAuditStore("selftest-notes");
    AppSession session;
    session.store = store;
    wireCatalog(session);

    DuiApp app;
    bindAllSession(app, session);
    auto sp = &session;
    auto ap = &app;
    app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, new SoftwareBackend(1280, 800));
    setTextMeasure(&defaultTextMeasure);

    int issueCount;
    void checkScreen(string label, float w = 1280, float h = 800)
    {
        app.dew.resize(w, h);
        app.rebuild();
        fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
        layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
        clampScrollAreas(app.dew.ui.store);
        layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
        app.markLayoutValid();
        app.frame(0);
        auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
        if (issues.length)
        {
            issueCount += cast(int) issues.length;
            writeln("LAYOUT ISSUE (", issues.length, ") on ", label);
            foreach (ref iss; issues)
                writeln("  ", iss.kind, ": ", iss.detail, " text=\"", iss.text, "\"");
        }
        else
            writeln("ok    ", label, " (", app.dew.ui.store.length, " nodes)");
    }

    checkScreen("Workspace (3-pane, 1280x800)");
    toggleChecklistConversion(session.editor);
    checkScreen("Checklist Mode (1280x800)");
    toggleChecklistConversion(session.editor);
    switchToCanvas(session.editor);
    checkScreen("Canvas Mode (1280x800)");
    switchToText(session.editor, NoteMode.text);
    session.screen = Screen.settings;
    checkScreen("Settings Updates & Diagnostics (1280x800)");
    session.screen = Screen.about;
    checkScreen("About (1280x800)");
    session.screen = Screen.help_;
    checkScreen("Help (1280x800)");
    session.screen = Screen.workspace;
    session.workspaceMode = WorkspaceMode.grid;
    checkScreen("Grid Mode (1280x800)");
    session.workspaceMode = WorkspaceMode.canvas;
    checkScreen("Canvas Board Mode (1280x800)");
    session.workspaceMode = WorkspaceMode.classic;
    session.isDark = true;
    app.theme.setMode(ThemeMode.dark);
    checkScreen("Workspace Dark Theme (900x600)", 900, 600);

    // Audit standalone frameless sticky note UI
    {
        StickySession stickySt;
        initStickyFromDoc(stickySt, store, session.editor.doc);
        DuiApp stickyApp;
        stickyApp.theme.reset(ThemeMode.light);
        bindStickyStates(stickyApp, stickySt);
        auto stp = &stickySt;
        auto sap = &stickyApp;
        stickyApp.init((ref UiBuilder ui) @trusted { return buildStickyRoot(*stp, *sap); },
            new SoftwareBackend(340, 360));
        stickyApp.dew.resize(340, 360);
        stickyApp.rebuild();
        fixIntrinsicSizes(stickyApp.dew.ui.store, stickyApp.dew.root);
        layoutTree(stickyApp.dew.ui.store, stickyApp.dew.root, 340, 360);
        stickyApp.markLayoutValid();
        stickyApp.frame(0);
        auto sIssues = auditLayout(stickyApp.dew.ui.store, stickyApp.dew.root, stickyApp.dew.list);
        if (sIssues.length)
        {
            issueCount += cast(int) sIssues.length;
            writeln("LAYOUT ISSUE (", sIssues.length, ") on Sticky Note Window (340x360)");
            foreach (ref iss; sIssues)
                writeln("  ", iss.kind, ": ", iss.detail, " text=\"", iss.text, "\"");
        }
        else
            writeln("ok    Sticky Note Window (340x360) (", stickyApp.dew.ui.store.length, " nodes)");
    }

    writeln("Self-test summary: ", issueCount, " layout issue(s)");
    return issueCount == 0 ? 0 : 1;
}

/// Render offscreen Win32 GDI PNG screenshots across themes & DPI scales for visual verification.
int dumpVisualShots(ref NoteStore userStore, string outDir) @trusted
{
    import std.file : mkdirRecurse, exists, write;
    import dew.screenshot : encodeRgbaToPng;

    if (!exists(outDir))
        mkdirRecurse(outDir);

    auto store = openIsolatedAuditStore("shots-notes");
    // Add extra colorful sample notes so Grid & Table previews showcase fade-out + overlapping desk cards.
    struct SampleSpec { string title; string body; ColorRgba bg; bool pin; bool chk; float tx; float ty; int tz; }
    static immutable SampleSpec[] extras = [
        SampleSpec("Architecture Spec", "Use PieceTable + incremental AST cache for snappy editing.\nLine 2: Add table layout.\nLine 3: Drag cards smoothly.\nLine 4: Bottom snippet fade.\nLine 5: Preserve Z-order.\nLine 6: Persist to JSON.\nLine 7: Dark mode ink contrast.\nLine 8: Export formats ready.", ColorRgba(209, 250, 229, 255), true, false, 290f, 38f, 2),
        SampleSpec("Release Checklist", "Run dub test on ldc2\nVerify windowed GDI shots\nCheck dark mode contrast\nConfirm single-instance mutex\nTag v0.3.2 release\nPush WinGet & Homebrew\nArchive scratch logs\nSend release notes", ColorRgba(219, 234, 254, 255), false, true, 540f, 70f, 3),
        SampleSpec("CLI Commands", "notorious list --json\nnotorious get <id> --json\nnotorious search \"fade\" --json\nnotorious create --title ...\nnotorious checklist add ...", ColorRgba(252, 231, 243, 255), false, false, 130f, 190f, 4),
        SampleSpec("UI Color Palette", "Warm Yellow #FFF9C4\nMint Green #D1FAE5\nSky Blue #DBEAFE\nRose Pink #FCE7F3\nSoft Lavender #EDE9FE", ColorRgba(237, 233, 254, 255), false, false, 395f, 165f, 5),
        SampleSpec("Quick Scratch", "Center the ModeThroggle pill between left branding and right chrome buttons.\nDrag table cards with reverse-Z hit testing.", ColorRgba(254, 243, 199, 255), false, false, 640f, 200f, 6),
    ];
    foreach (spSpec; extras)
    {
        auto d = newNote(spSpec.title, "Inbox", false);
        d.bodyText = spSpec.body;
        d.background = spSpec.bg;
        d.pinned = spSpec.pin;
        d.tableX = spSpec.tx;
        d.tableY = spSpec.ty;
        d.tableZ = spSpec.tz;
        if (spSpec.chk)
            convertNoteToChecklist(d);
        store.save(d);
    }

    AppSession session;
    session.store = store;
    wireCatalog(session);

    DuiApp app;
    bindAllSession(app, session);
    auto sp = &session;
    auto ap = &app;

    version (Windows)
    {
        import notorious.win32_host : GdiBackend, loadBundledFonts, installGdiTextMeasure, setGdiMeasureScale;
        loadBundledFonts();
        installGdiTextMeasure();
        auto backend = new GdiBackend();
        app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, backend);
    }
    else
    {
        setTextMeasure(&defaultTextMeasure);
        app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, new SoftwareBackend(1180, 760));
    }

    void snapMain(string fname, Screen scr, bool dark, float scale, string overlayId = "",
        float w = 1180f, float h = 760f, WorkspaceMode mode = WorkspaceMode.classic)
    {
        session.screen = scr;
        session.workspaceMode = mode;
        session.isDark = dark;
        session.tableBoard.noteOrderCache = null;
        app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
        app.dew.contentScale = ScaleFactor(scale, scale);
        version (Windows)
            setGdiMeasureScale(app.dew.effectiveScale().x);
        app.dew.resize(w, h);
        app.overlays.close();
        app.rebuild();
        fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
        layoutTree(app.dew.ui.store, app.dew.root, w, h);
        clampScrollAreas(app.dew.ui.store);
        layoutTree(app.dew.ui.store, app.dew.root, w, h);
        if (overlayId.length)
            app.overlays.open(overlayId, w - 290f, 120f, 28, 28, 250, 270);
        app.markLayoutValid();
        version (Windows)
            backend.clearColor = app.theme.current.colors.windowBackground;
        app.frame(0);
        version (Windows)
        {
            ubyte[] rgba;
            uint pw, ph;
            if (backend.captureRgba(rgba, pw, ph))
            {
                auto p = buildPath(outDir, fname);
                write(p, encodeRgbaToPng(rgba, pw, ph));
                writeln("shot: ", p, " (", pw, "x", ph, ")");
            }
        }
    }

    snapMain("notorious_workspace_light_100.png", Screen.workspace, false, 1.0f);
    snapMain("notorious_workspace_dark_100.png", Screen.workspace, true, 1.0f);
    snapMain("notorious_workspace_light_150.png", Screen.workspace, false, 1.5f);
    snapMain("notorious_grid_light_100.png", Screen.workspace, false, 1.0f, "", 1180f, 760f, WorkspaceMode.grid);
    snapMain("notorious_grid_dark_100.png", Screen.workspace, true, 1.0f, "", 1180f, 760f, WorkspaceMode.grid);
    snapMain("notorious_canvas_board_light_100.png", Screen.workspace, false, 1.0f, "", 1180f, 760f, WorkspaceMode.canvas);
    snapMain("notorious_canvas_board_dark_100.png", Screen.workspace, true, 1.0f, "", 1180f, 760f, WorkspaceMode.canvas);
    switchToCanvas(session.editor);
    snapMain("notorious_canvas_editor_dark_100.png", Screen.workspace, true, 1.0f, "", 1180f, 760f, WorkspaceMode.classic);
    switchToText(session.editor, NoteMode.text);
    snapMain("notorious_popover_dark_100.png", Screen.workspace, true, 1.0f, "copy-menu");
    snapMain("notorious_color_picker_dark_100.png", Screen.workspace, true, 1.0f, "color-picker");
    toggleChecklistConversion(session.editor);
    snapMain("notorious_checklist_dark_100.png", Screen.workspace, true, 1.0f);
    toggleChecklistConversion(session.editor);
    snapMain("notorious_settings_light_100.png", Screen.settings, false, 1.0f);

    version (Windows)
    {
        import notorious.win32_host : GdiBackend, setGdiMeasureScale;
        StickySession stickySt;
        initStickyFromDoc(stickySt, store, session.editor.doc);
        stickySt.isDark = true;
        DuiApp stickyApp;
        stickyApp.theme.reset(ThemeMode.dark);
        bindStickyStates(stickyApp, stickySt);
        auto stp = &stickySt;
        auto sap = &stickyApp;
        auto sb = new GdiBackend();
        stickyApp.init((ref UiBuilder ui) @trusted { return buildStickyRoot(*stp, *sap); }, sb);
        stickyApp.theme.reset(ThemeMode.dark);
        stickyApp.dew.contentScale = ScaleFactor(1.0f, 1.0f);
        setGdiMeasureScale(1.0f);
        stickyApp.dew.resize(360f, 380f);
        stickyApp.rebuild();
        fixIntrinsicSizes(stickyApp.dew.ui.store, stickyApp.dew.root);
        layoutTree(stickyApp.dew.ui.store, stickyApp.dew.root, 360f, 380f);
        stickyApp.markLayoutValid();
        sb.clearColor = stickyApp.theme.current.colors.windowBackground;
        stickyApp.frame(0);
        ubyte[] srgba;
        uint spw, sph;
        if (sb.captureRgba(srgba, spw, sph))
        {
            auto p = buildPath(outDir, "notorious_sticky_dark_100.png");
            write(p, encodeRgbaToPng(srgba, spw, sph));
            writeln("shot: ", p, " (", spw, "x", sph, ")");
        }
    }
    return 0;
}

version (NotoriousWindowed)
{
    void runWindowedApp(ref NoteStore store, string initialOpenId = "") @trusted
    {
        version (Windows)
        {
            import notorious.win32_host : Win32HostWindow, systemPrefersDark, openOrFocusStickyWindow,
                acquireNotoriousSingleInstance, setGdiFontSmoothing, setStickyTaskbarMode;

            auto singleGuard = acquireNotoriousSingleInstance(initialOpenId);
            if (singleGuard.alreadyRunning)
                return;
            scope (exit)
                singleGuard.release();

            AppSession session;
            session.store = store;
            session.isDark = systemPrefersDark();
            wireCatalog(session);
            if (initialOpenId.length)
                openEditor(session, initialOpenId);

            DuiApp app;
            app.scrollbars.style = session.settings.scrollbarStyle == "macos"
                ? ScrollbarStyle.macOsOverlay : ScrollbarStyle.proximityExpand;
            app.dew.renderPolicy.fontSmoothing = parseFontSmoothingMode(session.settings.fontSmoothing);
            app.dew.renderPolicy.vectorSmoothing = parseVectorSmoothingMode(session.settings.vectorSmoothing);
            setGdiFontSmoothing(app.dew.renderPolicy.fontSmoothing);
            setStickyTaskbarMode(session.settings.stickyTaskbarMode);
            bindAllSession(app, session);
            auto sp = &session;
            auto ap = &app;
            app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, null);
            app.theme.reset(session.isDark ? ThemeMode.dark : ThemeMode.light);

            auto win = new Win32HostWindow(&app);
            win.onBeforeContextMenu = () @trusted {
                setContextMenuPresenter(makeMainContextPresenter(*sp, *ap));
            };
            session.onThemeChanged = (bool dark) @trusted {
                win.syncWindowBackground(ap.theme.current.colors.windowBackground);
                win.startAnimTimer();
                win.invalidate();
            };
            win.onActivateFromSecondInstance = (string id) @trusted {
                sp.store.invalidateCache();
                sp.tableBoard.noteOrderCache = null;
                if (id.length)
                {
                    sp.workspaceMode = WorkspaceMode.classic;
                    openEditor(*sp, id);
                }
                sp.tick = sp.tick.value + 1;
                ap.requestRebuild();
                win.invalidate();
            };
            session.onHideMain = () @trusted { win.hideMainToTray(); };
            session.onMinimize = () @trusted { win.minimizeWindow(); };
            session.onMaximizeRestore = () @trusted { win.toggleMaximize(); };
            session.isMaximized = () @trusted { return win.isMaximized(); };
            session.onOpenSticky = (NoteDoc doc) @trusted {
                openOrFocusStickyWindow(
                    sp.store, doc,
                    () @trusted {
                        sp.tick = sp.tick.value + 1;
                        ap.requestRebuild();
                        win.invalidate();
                    },
                    (string id) @trusted {
                        openEditor(*sp, id);
                        ap.requestRebuild();
                        win.invalidate();
                    });
            };
            win.onBeforeHide = () @safe { saveNoteIfDirty(sp.editor); };
            win.onNewStickyFromTray = () @trusted {
                auto n = newNote("Sticky Note", "Inbox", false);
                sp.store.save(n);
                if (sp.onOpenSticky !is null)
                    sp.onOpenSticky(n);
                sp.tick = sp.tick.value + 1;
                ap.requestRebuild();
                win.invalidate();
            };

            if (!win.create("Notorious — " ~ appVersion, 1180, 760))
                return;
            if (initialOpenId.length && session.onOpenSticky !is null)
            {
                try
                    session.onOpenSticky(store.load(initialOpenId));
                catch (Exception)
                {
                }
            }
            win.onKeyPre = (KeyEvent ev) @safe {
                if (ev.key == "Escape" && ap.overlays.isOpen())
                {
                    ap.overlays.close();
                    return true;
                }
                if (sp.screen == Screen.workspace || sp.screen == Screen.editor)
                {
                    if (ev.ctrl)
                    {
                        const textFocused = ap.dew.focused.valid
                            && ap.dew.focused.index < ap.dew.ui.store.length
                            && ap.dew.ui.store[ap.dew.focused].kind == NodeKind.TextField;
                        if (ev.key == "S" || ev.key == "s" || (ev.shift && (ev.key == "C" || ev.key == "c")))
                        {
                            handleEditorShortcut(sp.editor, ev);
                            return true;
                        }
                        if (!textFocused && (ev.key == "Z" || ev.key == "z"
                            || ev.key == "Y" || ev.key == "y"
                            || ev.key == "C" || ev.key == "c"))
                        {
                            handleEditorShortcut(sp.editor, ev);
                            return true;
                        }
                    }
                }
                return false;
            };
            win.onSystemTheme = (bool dark) @trusted {
                if (sp.settings.hasThemeOverride)
                    return;
                sp.isDark = dark;
                ap.theme.setMode(dark ? ThemeMode.dark : ThemeMode.light);
                win.syncWindowBackground(ap.theme.current.colors.windowBackground);
                win.startAnimTimer();
                ap.requestRebuild();
                win.invalidate();
            };
            win.show();
            win.run();
        }
        else version (NotoriousVello)
        {
            import glfw3.api;

            AppSession session;
            session.store = store;
            wireCatalog(session);

            if (!glfwInit())
            {
                stderr.writeln("glfwInit failed");
                return;
            }
            scope (exit)
                glfwTerminate();

            glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
            enum int winW = 1180;
            enum int winH = 760;
            auto window = glfwCreateWindow(winW, winH, "Notorious", null, null);
            if (window is null)
            {
                stderr.writeln("glfwCreateWindow failed");
                return;
            }
            scope (exit)
                glfwDestroyWindow(window);

            auto gpu = new VelloRenderBackend();
            version (linux)
            {
                extern (C) void* glfwGetX11Display();
                extern (C) ulong glfwGetX11Window(GLFWwindow*);
                gpu.initForX11(glfwGetX11Display(), glfwGetX11Window(window), winW, winH);
            }
            DuiApp app;
            bindAllSession(app, session);
            auto sp = &session;
            auto ap = &app;
            app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, gpu);
            while (!glfwWindowShouldClose(window))
            {
                glfwPollEvents();
                app.frame();
                gpu.present();
            }
        }
    }
}

version (Windows)
int runWin32Verify() @trusted
{
    import core.sys.windows.windows;
    import std.algorithm : canFind;
    import std.file : exists, rmdirRecurse;
    import notorious.win32_host : Win32HostWindow, systemPrefersDark, WM_NCHITTEST_, HTCLIENT_, WM_CAPTURECHANGED_;

    auto store = openIsolatedAuditStore("win32-verify");
    scope (exit)
        () @trusted {
            try
            {
                if (exists(store.rootDir))
                    rmdirRecurse(store.rootDir);
            }
            catch (Exception)
            {
            }
        }();

    auto secondNote = newNote("Second Note", "Inbox", false);
    secondNote.bodyText = "Second body\n\nSecond paragraph";
    secondNote.tableX = 140f;
    secondNote.tableY = 95f;
    secondNote.tableZ = 2;
    store.save(secondNote);

    auto thirdNote = newNote("Third Note", "Inbox", false);
    thirdNote.bodyText = "Third body line";
    thirdNote.tableX = 240f;
    thirdNote.tableY = 145f;
    thirdNote.tableZ = 3;
    store.save(thirdNote);

    AppSession session;
    session.store = store;
    session.isDark = true;
    wireCatalog(session);

    DuiApp app;
    bindAllSession(app, session);
    auto sp = &session;
    auto ap = &app;
    app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, null);
    app.theme.reset(ThemeMode.dark);

    auto win = new Win32HostWindow(&app);
    session.onMinimize = () @trusted { win.minimizeWindow(); };
    session.onMaximizeRestore = () @trusted { win.toggleMaximize(); };
    session.isMaximized = () @trusted { return win.isMaximized(); };
    if (!win.create("Notorious Verify", 1180, 760, false))
    {
        stderr.writeln("FAIL: Win32HostWindow.create failed");
        return 1;
    }
    win.cloakForTest();
    scope (exit)
        win.destroyForTest();

    // Deterministically simulate synchronous Windows WM_CAPTURECHANGED during ReleaseCapture() on every click.
    win.onAfterReleaseCaptureHook = () @trusted {
        if (win.hwnd !is null)
            SendMessageW(win.hwnd, WM_CAPTURECHANGED_, 0, 0);
    };
    win.renderFrameForTest();

    static LPARAM packLP(int px, int py) @safe @nogc pure nothrow
    {
        return cast(LPARAM)(((py & 0xFFFF) << 16) | (px & 0xFFFF));
    }

    int failures = 0;
    bool check(bool cond, string label) @trusted
    {
        if (cond)
        {
            writeln("ok    ", label);
            return true;
        }
        failures++;
        stderr.writeln("FAIL  ", label);
        return false;
    }

    void realClick(float lx, float ly, string desc) @trusted
    {
        const eff = win.effectiveScale();
        const cx = cast(int)(lx * eff);
        const cy = cast(int)(ly * eff);
        POINT spt = POINT(cx, cy);
        ClientToScreen(win.hwnd, &spt);
        const ht = SendMessageW(win.hwnd, WM_NCHITTEST_, 0, packLP(spt.x, spt.y));
        if (ht != HTCLIENT_)
        {
            failures++;
            stderr.writeln("FAIL  WM_NCHITTEST returned ", ht, " instead of HTCLIENT for ", desc, " (", lx, ",", ly, ")");
        }
        SendMessageW(win.hwnd, WM_MOUSEMOVE, 0, packLP(cx, cy));
        SendMessageW(win.hwnd, WM_LBUTTONDOWN, MK_LBUTTON, packLP(cx, cy));
        SendMessageW(win.hwnd, WM_MOUSEMOVE, MK_LBUTTON, packLP(cx + 1, cy + 1));
        SendMessageW(win.hwnd, WM_LBUTTONUP, 0, packLP(cx + 1, cy + 1));
        win.renderFrameForTest();
    }

    bool findTextNode(string label, out float cx, out float cy, float minY = -1f, float maxY = 10000f, float maxX = 10000f) @trusted
    {
        foreach (ref n; app.dew.ui.store.nodes)
        {
            if ((n.kind == NodeKind.Text || n.kind == NodeKind.Button) && n.text == label
                && n.y >= minY && n.y <= maxY && n.x <= maxX)
            {
                cx = n.x + n.w * 0.5f;
                cy = n.y + n.h * 0.5f;
                return true;
            }
        }
        return false;
    }

    bool findIconNode(string name, out float cx, out float cy, float minY = -1f, float maxY = 10000f, float minX = -1f) @trusted
    {
        foreach (ref n; app.dew.ui.store.nodes)
        {
            if (n.kind == NodeKind.Icon && n.icon !is null && n.icon.name == name
                && n.y >= minY && n.y <= maxY && n.x >= minX)
            {
                cx = n.x + n.w * 0.5f;
                cy = n.y + n.h * 0.5f;
                return true;
            }
        }
        return false;
    }

    float px = 0f, py = 0f;

    // 1. Top-bar ModeThroggle: Grid -> Canvas -> Classic
    if (check(findTextNode("Grid", px, py, 0f, 44f), "1a. Locate ModeThroggle Grid"))
    {
        realClick(px, py, "ModeThroggle Grid");
        check(session.workspaceMode == WorkspaceMode.grid, "1a. Top-bar ModeThroggle Grid");
    }

    if (check(findTextNode("Canvas", px, py, 0f, 44f), "1b. Locate ModeThroggle Canvas"))
    {
        realClick(px, py, "ModeThroggle Canvas");
        check(session.workspaceMode == WorkspaceMode.canvas, "1b. Top-bar ModeThroggle Canvas");
    }

    if (check(findTextNode("Classic", px, py, 0f, 44f), "1c. Locate ModeThroggle Classic"))
    {
        realClick(px, py, "ModeThroggle Classic");
        check(session.workspaceMode == WorkspaceMode.classic, "1c. Top-bar ModeThroggle Classic");
    }

    // 2. Top-bar Light/Dark switcher
    const initDark = session.isDark;
    if (check(findIconNode("sun", px, py, 0f, 44f) || findIconNode("moon", px, py, 0f, 44f), "2. Locate Light/Dark switcher"))
    {
        realClick(px, py, "Light/Dark switcher toggle 1");
        const toggledOnce = session.isDark != initDark;
        if (check(findIconNode("sun", px, py, 0f, 44f) || findIconNode("moon", px, py, 0f, 44f), "2b. Locate Light/Dark switcher toggle 2"))
        {
            realClick(px, py, "Light/Dark switcher toggle 2");
            check(toggledOnce && session.isDark == initDark, "2. Top-bar Light/Dark switcher");
        }
    }

    // 3. Sidebar Settings -> All Notes
    if (check(findTextNode("Settings", px, py), "3a. Locate Sidebar Settings"))
    {
        realClick(px, py, "Sidebar Settings");
        const enteredSettings = session.screen == Screen.settings;
        if (check(findTextNode("All Notes", px, py), "3b. Locate Sidebar All Notes"))
        {
            realClick(px, py, "Sidebar All Notes");
            check(enteredSettings && session.screen == Screen.workspace, "3. Sidebar Settings & All Notes");
        }
    }

    // 4. Notes list click loads another note without changing updatedIso
    const prevNoteId = session.editor.doc.id;
    NoteDoc targetDoc;
    foreach (ref candidate; store.listAll())
    {
        if (candidate.id != prevNoteId)
        {
            targetDoc = candidate;
            break;
        }
    }
    if (check(targetDoc.id.length > 0 && findTextNode(targetDoc.title, px, py, 44f, 10000f, 520f), "4. Locate catalog target note"))
    {
        const targetIso = targetDoc.updatedIso;
        realClick(px, py, "Catalog target note");
        const switchedId = session.editor.doc.id;
        const afterLoad = store.load(targetDoc.id);
        check(switchedId == targetDoc.id && switchedId != prevNoteId && afterLoad.updatedIso == targetIso,
            "4. Notes list click opens note without mutating updatedIso");
    }

    // 5. Editor Pin icon button
    const prevPinned = session.editor.doc.pinned;
    if (check(findIconNode("pin", px, py, 44f, 10000f, 400f) || findIconNode("pin-off", px, py, 44f, 10000f, 400f), "5. Locate Pin button"))
    {
        realClick(px, py, "Editor Pin button");
        check(session.editor.doc.pinned != prevPinned, "5. Editor Pin button");
    }

    // 6. Editor Plain | Doc | Canvas segmented buttons
    bool isDoc, isCanvas, isPlain;
    if (check(findTextNode("Doc", px, py, 44f), "6a. Locate Doc mode button"))
    {
        realClick(px, py, "Editor Mode Doc");
        isDoc = session.editor.doc.mode == NoteMode.doc;
    }
    if (check(findTextNode("Canvas", px, py, 44f), "6b. Locate Canvas mode button"))
    {
        realClick(px, py, "Editor Mode Canvas");
        isCanvas = session.editor.doc.mode == NoteMode.canvas;
    }
    if (check(findTextNode("Plain", px, py, 44f), "6c. Locate Plain mode button"))
    {
        realClick(px, py, "Editor Mode Plain");
        isPlain = session.editor.doc.mode == NoteMode.text;
    }
    check(isDoc && isCanvas && isPlain, "6. Editor Plain | Doc | Canvas segmented group");

    // 7. ColorPickerTrigger -> opens color-picker -> swatch click updates background & closes overlay
    const beforeBg = session.editor.doc.background;
    if (check(findIconNode("chevron-down", px, py, 44f, 130f, 400f), "7a. Locate ColorPickerTrigger"))
    {
        realClick(px, py, "ColorPickerTrigger");
        const openedPicker = app.overlays.activeId == "color-picker";
        bool foundSwatch = false;
        int swatchSeen = 0;
        foreach (ref n; app.overlays.overlayBuilder.store.nodes)
        {
            if (n.onClick !is null && n.w >= 25f && n.w <= 27f && n.h >= 25f && n.h <= 27f)
            {
                swatchSeen++;
                if (swatchSeen == 2)
                {
                    px = n.x + n.w * 0.5f;
                    py = n.y + n.h * 0.5f;
                    foundSwatch = true;
                    break;
                }
            }
        }
        if (check(foundSwatch, "7b. Locate color swatch in overlay"))
        {
            realClick(px, py, "Color swatch Sky");
            const pickedColor = session.editor.doc.background != beforeBg && !app.overlays.isOpen();
            check(openedPicker && pickedColor, "7. ColorPickerTrigger & swatch selection");
        }
    }

    // 8. Copy SplitButton dropdown -> opens copy-menu -> outside click closes
    if (check(findIconNode("ellipsis-vertical", px, py, 44f, 130f, 400f), "8. Locate Copy SplitButton"))
    {
        realClick(px, py, "Copy SplitButton");
        const openedCopy = app.overlays.activeId == "copy-menu";
        realClick(10f, 700f, "Outside overlay click");
        check(openedCopy && !app.overlays.isOpen(), "8. Copy SplitButton dropdown & outside dismiss");
    }

    // 9. FontSizeControl A+
    const prevFontSz = session.editor.fontSize.value;
    if (check(findTextNode("A+", px, py, 44f), "9. Locate FontSizeControl A+"))
    {
        realClick(px, py, "FontSizeControl A+");
        check(session.editor.fontSize.value == prevFontSz + 1, "9. FontSizeControl A+");
    }

    // 10. Focus title TextField via click & WM_CHAR 'X' appends once
    bool foundTitle = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.TextField && n.focusKey == "editor-title")
        {
            px = n.x + n.w * 0.5f;
            py = n.y + n.h * 0.5f;
            foundTitle = true;
            break;
        }
    }
    if (check(foundTitle, "10. Locate editor-title TextField"))
    {
        const prevTitle = session.editor.title.value;
        realClick(px, py, "Focus editor-title");
        SendMessageW(win.hwnd, WM_CHAR, 'X', 0);
        win.renderFrameForTest();
        check(session.editor.title.value == prevTitle ~ "X", "10. Click TextField & WM_CHAR single-char typing");
    }

    // 11. Canvas board drag via real WM_LBUTTONDOWN -> WM_MOUSEMOVE -> WM_LBUTTONUP
    if (check(findTextNode("Canvas", px, py, 0f, 44f), "11a. Locate top-bar Canvas button"))
        realClick(px, py, "Switch to Canvas board");
    if (check(session.workspaceMode == WorkspaceMode.canvas && session.tableBoard.noteOrderCache.length >= 2, "11b. Canvas board ready"))
    {
        const bottomId = session.tableBoard.noteOrderCache[0].id;
        const ox = session.tableBoard.lastCanvasX + session.tableBoard.panX;
        const oy = session.tableBoard.lastCanvasY + session.tableBoard.panY;
        float bx0 = 0f, by0 = 0f;
        float otherBeforeX = 0f, otherBeforeY = 0f;
        string otherId;
        foreach (ref d; session.tableBoard.noteOrderCache)
        {
            if (d.id == bottomId)
            {
                bx0 = d.tableX;
                by0 = d.tableY;
            }
            else if (!otherId.length)
            {
                otherId = d.id;
                otherBeforeX = d.tableX;
                otherBeforeY = d.tableY;
            }
        }
        const eff = win.effectiveScale();
        const dragStartX = ox + bx0 + 18f;
        const dragStartY = oy + by0 + 48f;
        const scx = cast(int)(dragStartX * eff);
        const scy = cast(int)(dragStartY * eff);
        const ecx = cast(int)((dragStartX + 60f) * eff);
        const ecy = cast(int)((dragStartY + 40f) * eff);
        SendMessageW(win.hwnd, WM_LBUTTONDOWN, MK_LBUTTON, packLP(scx, scy));
        SendMessageW(win.hwnd, WM_MOUSEMOVE, MK_LBUTTON, packLP(ecx, ecy));
        SendMessageW(win.hwnd, WM_LBUTTONUP, 0, packLP(ecx, ecy));
        win.renderFrameForTest();

        float bxAfter = 0f, byAfter = 0f, otherAfterX = 0f, otherAfterY = 0f;
        foreach (ref d; session.tableBoard.noteOrderCache)
        {
            if (d.id == bottomId)
            {
                bxAfter = d.tableX;
                byAfter = d.tableY;
            }
            else if (d.id == otherId)
            {
                otherAfterX = d.tableX;
                otherAfterY = d.tableY;
            }
        }
        check(session.tableBoard.noteOrderCache[$ - 1].id == bottomId
            && bxAfter > bx0 + 50f && byAfter > by0 + 30f
            && otherAfterX == otherBeforeX && otherAfterY == otherBeforeY,
            "11. Canvas board drag brings card to front & moves only dragged card");

        // 12. External capture steal (WM_CAPTURECHANGED while buttonHeld=true) cancels drag cleanly
        const stealX = cast(int)((ox + bxAfter + 20f) * eff);
        const stealY = cast(int)((oy + byAfter + 50f) * eff);
        SendMessageW(win.hwnd, WM_LBUTTONDOWN, MK_LBUTTON, packLP(stealX, stealY));
        SendMessageW(win.hwnd, WM_CAPTURECHANGED_, 0, 0);
        win.renderFrameForTest();
        const clearedAfterSteal = !win.buttonHeld && !session.tableBoard.dragNoteId.length;
        if (check(findTextNode("Classic", px, py, 0f, 44f), "12a. Locate Classic button after capture steal"))
            realClick(px, py, "Post-capture-steal Classic click");
        check(clearedAfterSteal && session.workspaceMode == WorkspaceMode.classic,
            "12. External WM_CAPTURECHANGED cancels drag cleanly & subsequent clicks work");
    }

    // 13. Top bar Minimize, Maximize/Restore, and Close buttons hit-test as HTCLIENT
    {
        float minX, minY, maxX, maxY, clsX, clsY;
        const foundMin = findIconNode("win-min", minX, minY, 0f, 44f);
        const foundMax = findIconNode("win-max", maxX, maxY, 0f, 44f);
        const foundCls = findIconNode("x", clsX, clsY, 0f, 44f, 900f);
        check(foundMin && foundMax && foundCls, "13a. Locate min/max/close buttons in top bar");
        if (foundMin && foundMax && foundCls)
        {
            const eff = win.effectiveScale();
            foreach (pair; [[minX, minY], [maxX, maxY], [clsX, clsY]])
            {
                POINT spt = POINT(cast(int)(pair[0] * eff), cast(int)(pair[1] * eff));
                ClientToScreen(win.hwnd, &spt);
                check(SendMessageW(win.hwnd, WM_NCHITTEST_, 0, packLP(spt.x, spt.y)) == HTCLIENT_,
                    "13b. Caption button resolves to HTCLIENT");
            }

            // 14. Hovering Close (X) button paints red background and WM_MOUSELEAVE clears hover
            const cx = cast(int)(clsX * eff);
            const cy = cast(int)(clsY * eff);
            SendMessageW(win.hwnd, WM_MOUSEMOVE, 0, packLP(cx, cy));
            win.renderFrameForTest();
            bool sawRedHover = false;
            foreach (ref cmd; app.dew.list.cmds)
            {
                if (cmd.op == DrawOp.FillRoundedRect && cmd.color.r >= 200 && cmd.color.g <= 60 && cmd.color.b <= 60 && cmd.color.a > 0)
                    sawRedHover = true;
            }
            check(sawRedHover, "14a. Hovering Close (X) emits red background");
            SendMessageW(win.hwnd, 0x02A3 /* WM_MOUSELEAVE */, 0, 0);
            win.renderFrameForTest();
            check(win.lastX < 0 && !app.hoveredNode.valid, "14b. WM_MOUSELEAVE clears Close hover");

            // 15. Maximize -> IsZoomed, Restore -> !IsZoomed
            bool zoomed = false, restored = false;
            realClick(maxX, maxY, "Maximize button");
            zoomed = IsZoomed(win.hwnd) != 0;
            float rx, ry;
            if (findIconNode("win-restore", rx, ry, 0f, 44f))
            {
                realClick(rx, ry, "Restore button");
                restored = IsZoomed(win.hwnd) == 0;
            }
            check(zoomed && restored, "15. Top-bar Maximize & Restore toggle window zoom");
        }
    }

    writeln("Win32 HWND verification summary: ", failures, " failure(s)");
    return failures == 0 ? 0 : 1;
}
else
{
    int runWin32Verify() @safe { return 0; }
}

version (Windows) unittest
{
    import notorious.win32_host : acquireNotoriousSingleInstance;

    auto name = "Local\\NotoriousHostSingleTest_" ~ __TIMESTAMP__;
    auto g1 = acquireNotoriousSingleInstance(null, name, null);
    assert(!g1.alreadyRunning && g1.handle !is null);
    auto g2 = acquireNotoriousSingleInstance(null, name, null);
    assert(g2.alreadyRunning && g2.handle is null);
    g1.release();
    auto g3 = acquireNotoriousSingleInstance(null, name, null);
    assert(!g3.alreadyRunning && g3.handle !is null);
    g3.release();

    assert(runWin32Verify() == 0);
}

unittest
{
    // Regression checks: main UI clicks/dropdowns, ModeThroggle caption hit-test,
    // click-without-edit list ordering preservation, and inline Canvas text editing.
    import std.algorithm : canFind;

    auto store = openIsolatedAuditStore("host-ui-reg-ut");
    auto firstNote = store.listAll()[0];
    auto noteB = newNote("Second Note", "Inbox", false);
    noteB.bodyText = "Body B line 1\n\nBody B paragraph 2";
    store.save(noteB);

    const beforeOrder = store.listAll();
    assert(beforeOrder.length >= 2);
    const iso0 = beforeOrder[0].updatedIso;
    const iso1 = beforeOrder[1].updatedIso;
    const id0 = beforeOrder[0].id;
    const id1 = beforeOrder[1].id;

    AppSession session;
    session.store = store;
    wireCatalog(session);

    DuiApp app;
    bindAllSession(app, session);
    auto sp = &session;
    auto ap = &app;
    app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, new SoftwareBackend(1180, 760));

    void syncLayout()
    {
        app.dew.resize(1180, 760);
        app.rebuild();
        fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
        layoutTree(app.dew.ui.store, app.dew.root, 1180, 760);
        clampScrollAreas(app.dew.ui.store);
        layoutTree(app.dew.ui.store, app.dew.root, 1180, 760);
        app.markLayoutValid();
        app.frame(0);
    }

    syncLayout();

    // Clicking between notes without editing must preserve list ordering & updatedIso
    openEditor(session, id1);
    openEditor(session, id0);
    const afterSwitchOrder = store.listAll();
    assert(afterSwitchOrder[0].id == id0 && afterSwitchOrder[1].id == id1);
    assert(afterSwitchOrder[0].updatedIso == iso0 && afterSwitchOrder[1].updatedIso == iso1);

    // Clicking ModeThroggle "Grid" & "Canvas" must hit as HitTestRole.client and switch modes
    bool findCenterOfText(string needle, out float cx, out float cy)
    {
        foreach (ref n; app.dew.ui.store.nodes)
        {
            if ((n.kind == NodeKind.Text || n.kind == NodeKind.Button) && n.text == needle)
            {
                cx = n.x + n.w * 0.5f;
                cy = n.y + n.h * 0.5f;
                return true;
            }
        }
        return false;
    }

    float gx, gy;
    assert(findCenterOfText("Grid", gx, gy));
    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, gx, gy) == HitTestRole.client);
    app.tap(gx, gy);
    syncLayout();
    assert(session.workspaceMode == WorkspaceMode.grid);

    float kx, ky;
    assert(findCenterOfText("Canvas", kx, ky));
    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, kx, ky) == HitTestRole.client);
    app.tap(kx, ky);
    syncLayout();
    assert(session.workspaceMode == WorkspaceMode.canvas);

    // Switch back to Classic via top-bar throggle
    float clx, cly;
    assert(findCenterOfText("Classic", clx, cly));
    app.tap(clx, cly);
    syncLayout();
    assert(session.workspaceMode == WorkspaceMode.classic);

    // Verify no duplicate top-right Settings icon exists inside the top bar (y < 44)
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && n.y < 44f)
            assert(n.icon.name != "settings" && n.icon.name != "settings-cog");
    }

    // + New DropdownButton opens cleanly on tap without clipping
    float nbx, nby;
    assert(findCenterOfText("New", nbx, nby));
    app.tap(nbx, nby);
    assert(app.overlays.activeId == "new-note-menu");
    app.overlays.close();
    syncLayout();

    // Color picker dropdown in editor pane opens cleanly on tap (main UI bug fix)
    bool tappedColor = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && n.icon.name == "chevron-down"
            && n.y > 44f && n.x > 400f)
        {
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
            tappedColor = true;
            break;
        }
    }
    assert(tappedColor && app.overlays.activeId == "color-picker");
    app.overlays.close();
    syncLayout();

    // Copy SplitButton dropdown opens cleanly on tap
    bool tappedCopyMenu = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && n.icon.name == "ellipsis-vertical" && n.y > 44f)
        {
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
            tappedCopyMenu = true;
            break;
        }
    }
    assert(tappedCopyMenu && app.overlays.activeId == "copy-menu");
    app.overlays.close();
    syncLayout();

    // Light/dark top-bar switcher works
    const prevDark = session.isDark;
    bool tappedTheme = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && (n.icon.name == "sun" || n.icon.name == "moon") && n.y < 44f)
        {
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
            tappedTheme = true;
            break;
        }
    }
    assert(tappedTheme && session.isDark != prevDark);
    syncLayout();

    // Pin button toggles doc.pinned
    const prevPinned = session.editor.doc.pinned;
    bool tappedPin = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && (n.icon.name == "pin" || n.icon.name == "pin-off") && n.y > 44f && n.x > 400f)
        {
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
            tappedPin = true;
            break;
        }
    }
    assert(tappedPin && session.editor.doc.pinned != prevPinned);
    syncLayout();

    // Editor Canvas mode supports inline editing of existing text blocks
    openEditor(session, noteB.id);
    switchToCanvas(session.editor);
    assert(session.editor.doc.mode == NoteMode.canvas);
    assert(session.editor.doc.canvasTexts.length == 2);
    assert(session.editor.activeCanvasTextIdx == 0);
    session.editor.activeCanvasTextVal = "Edited directly in Canvas";
    syncToDoc(session.editor);
    assert(session.editor.doc.canvasTexts[0].text == "Edited directly in Canvas");
    assert(session.editor.doc.bodyText.canFind("Edited directly in Canvas"));

    // Classic list re-sort activates cat-sort animation when a non-top note is pinned
    foreach (d; store.listAll())
    {
        if (d.pinned)
        {
            d.pinned = false;
            store.save(d);
        }
    }
    syncLayout();
    auto beforePinList = store.listAll();
    assert(beforePinList.length >= 2);
    auto moveNote = beforePinList[$ - 1];
    moveNote.pinned = true;
    store.save(moveNote);
    syncLayout();
    assert(app.anims.hasActive());

    // Compact 1024x768 viewport bounds: Copy SplitButton must remain inside window client rect (< 1018px)
    app.dew.resize(1024, 768);
    app.rebuild();
    fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
    layoutTree(app.dew.ui.store, app.dew.root, 1024, 768);
    clampScrollAreas(app.dew.ui.store);
    layoutTree(app.dew.ui.store, app.dew.root, 1024, 768);
    bool foundCopy1024 = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && n.icon.name == "ellipsis-vertical" && n.y > 44f)
        {
            assert(n.x + n.w < 1018f);
            foundCopy1024 = true;
            break;
        }
    }
    assert(foundCopy1024);
}
