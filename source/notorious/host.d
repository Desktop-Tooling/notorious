/// Responsive 3-pane workspace + windowed/headless hosts for Notorious.
module notorious.host;

import std.stdio;
import std.path : buildPath, dirName;
import dew;
import dew.inspect : auditLayout, LayoutIssueKind;
import dui;
import dui.deep_link : DeepLinkController;
import dui.updates_diagnostics;
import app_essentials;
import notorious.versioninfo;
import notorious.ui_kit;
import notorious.store;
import notorious.model;
import notorious.catalog_ui;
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
    Screen screen = Screen.workspace;
    CatalogState catalog;
    EditorState editor;
    AppEssentials essentials;
    DeepLinkController deepLink;
    State!bool updAutoCheck = State!bool(true);
    State!bool updVerboseLogs = State!bool(false);
    State!string updFeedback = State!string("");
    State!int tick = State!int(0);
    bool isDark;
    void delegate() @safe onHideMain;
    void delegate(NoteDoc) @safe onOpenSticky;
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
        s.screen = Screen.workspace;
        s.tick = s.tick.value + 1;
    };
    s.editor.onSaved = () @safe {
        s.catalog.selectedId = s.editor.doc.id;
        s.tick = s.tick.value + 1;
    };
    s.editor.onPopOutSticky = (NoteDoc d) @safe {
        if (s.onOpenSticky !is null)
            s.onOpenSticky(d);
    };
    s.editor.onDeleted = (string deletedId) @safe {
        auto rest = s.store.listAll();
        if (rest.length)
        {
            s.editor.doc = rest[0];
            s.catalog.selectedId = rest[0].id;
            syncFromDoc(s.editor);
        }
        else
        {
            auto blank = newNote("Untitled", s.catalog.filterMode == SidebarFilter.folder ? s.catalog.activeFolder : "Inbox");
            s.store.save(blank);
            s.editor.doc = blank;
            s.catalog.selectedId = blank.id;
            syncFromDoc(s.editor);
        }
        s.tick = s.tick.value + 1;
    };

    s.catalog.onNew = () @safe {
        auto folder = s.catalog.filterMode == SidebarFilter.folder ? s.catalog.activeFolder : "Inbox";
        auto n = newNote("Untitled Note", folder, false);
        s.store.save(n);
        openEditor(s, n.id);
    };
    s.catalog.onNewChecklist = () @safe {
        auto folder = s.catalog.filterMode == SidebarFilter.folder ? s.catalog.activeFolder : "Inbox";
        auto n = newNote("New Checklist", folder, true);
        s.store.save(n);
        openEditor(s, n.id);
    };
    s.catalog.onOpen = (string id) @safe { openEditor(s, id); };
    s.catalog.onSettings = () @safe { s.screen = Screen.settings; s.tick = s.tick.value + 1; };
    s.catalog.onAbout = () @safe { s.screen = Screen.about; s.tick = s.tick.value + 1; };
    s.catalog.onHelp = () @safe { s.screen = Screen.help_; s.tick = s.tick.value + 1; };
    s.catalog.onChanged = () @safe {
        s.screen = Screen.workspace;
        auto vis = filteredCatalogNotes(s.catalog);
        if (vis.length)
        {
            bool found = false;
            foreach (ref d; vis)
                if (d.id == s.catalog.selectedId)
                {
                    found = true;
                    break;
                }
            if (!found)
                openEditor(s, vis[0].id);
        }
        s.tick = s.tick.value + 1;
    };
    s.catalog.onDump = () @safe {
        auto p = writeDebugDump(s.store);
        s.catalog.status = "Dump: " ~ p;
        s.tick = s.tick.value + 1;
    };
}

void openEditor(ref AppSession s, string id) @trusted
{
    s.editor.store = &s.store;
    s.editor.doc = s.store.load(id);
    s.catalog.selectedId = id;
    syncFromDoc(s.editor);
    s.editor.status = "";
    s.screen = Screen.workspace;
    s.tick = s.tick.value + 1;
}

private Widget renderUpdatesPane(ref AppSession s) @trusted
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

    return ScrollArea_("settings-scroll",
        VStack(
            HStack(
                Label("Settings & Diagnostics", LabelStyle.title1),
                Spacer(),
                StyledButton("Back to Notes", ButtonVariant.secondary, () @safe {
                    sp.screen = Screen.workspace;
                    sp.tick = sp.tick.value + 1;
                }),
            ).width(Length.percent(100)),
            UpdatesDiagnosticsSection(m, acts, s.updAutoCheck, s.updVerboseLogs, &s.deepLink),
        ).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch));
}

Widget buildRoot(ref AppSession s, ref DuiApp app) @trusted
{
    const vw = app.dew.width > 0 ? app.dew.width : 1180f;
    beginKitBuild(vw);

    auto sp = &s;
    auto ap = &app;
    // Edgeless draggable top bar with logo, zero minimize/maximize chrome, and Close-to-Tray Hide
    auto topBar = hintSurface(
        HStack(
            VectorIcon(&iconNotoriousGlyph, 20),
            Label("Notorious", LabelStyle.title3),
            Label("Notes · Sticky · Checklists", LabelStyle.caption),
            Spacer().windowDragRegion(true),
            StyledButton("+ Note", ButtonVariant.accent, () @safe {
                if (sp.catalog.onNew !is null)
                    sp.catalog.onNew();
            }),
            StyledButton("+ Checklist", ButtonVariant.secondary, () @safe {
                if (sp.catalog.onNewChecklist !is null)
                    sp.catalog.onNewChecklist();
            }),
            StyledButton("+ Sticky", ButtonVariant.bordered, () @safe {
                auto folder = sp.catalog.filterMode == SidebarFilter.folder ? sp.catalog.activeFolder : "Inbox";
                auto n = newNote("Sticky Note", folder, false);
                sp.store.save(n);
                if (sp.onOpenSticky !is null)
                    sp.onOpenSticky(n);
                sp.tick = sp.tick.value + 1;
            }),
            VectorIconButton(s.isDark ? &iconSun : &iconMoon, () @safe {
                sp.isDark = !sp.isDark;
                ap.theme.setMode(sp.isDark ? ThemeMode.dark : ThemeMode.light);
                ap.requestRebuild();
            }),
            VectorIconButton(&iconSettingsCog, () @safe {
                sp.screen = Screen.settings;
                sp.tick = sp.tick.value + 1;
            }),
            StyledButton("Hide", ButtonVariant.plain, () @safe {
                if (sp.onHideMain !is null)
                    sp.onHideMain();
            }),
        )
            .spacing(6)
            .paddingXY(10, 6)
            .width(Length.percent(100))
            .height(44f)
            .alignItems(AlignItems.Center)
            .windowDragRegion(true),
        SurfaceRole.titleBar, false);

    auto sidebar = buildSidebarPane(s.catalog,
        s.screen == Screen.settings, s.screen == Screen.about, s.screen == Screen.help_);

    Widget mainPane;
    final switch (s.screen)
    {
    case Screen.workspace:
        if (vw >= 960f)
        {
            auto mid = VStack(buildCatalog(s.catalog))
                .width(296).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            auto ed = VStack(buildEditor(s.editor))
                .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            mainPane = HStack(mid, Separator(true), ed)
                .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        }
        else
        {
            mainPane = VStack(buildEditor(s.editor))
                .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        }
        break;
    case Screen.catalog:
        mainPane = VStack(buildCatalog(s.catalog))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.editor:
        mainPane = VStack(buildEditor(s.editor))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.settings:
        mainPane = VStack(renderUpdatesPane(s))
            .flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case Screen.about:
        mainPane = VStack(
            buildAbout(),
            HStack(StyledButton("Back to Notes", ButtonVariant.secondary, () @safe {
                sp.screen = Screen.workspace;
                sp.tick = sp.tick.value + 1;
            })).paddingXY(20, 0)
        ).spacing(8).flexGrow(1).height(Length.percent(100));
        break;
    case Screen.help_:
        mainPane = VStack(
            Label("Help & Keyboard Shortcuts", LabelStyle.title1),
            Label("TickTick-style workflow: organize notes into Folders, Pin urgent notes, and convert any note <-> interactive Checklist with one click.", LabelStyle.body),
            Label("Plain | Doc | Canvas: switch modes anytime. Text -> Canvas is reversible via Undo until diagram shapes exist.", LabelStyle.body),
            Label("Shortcuts: Ctrl+S Save · Ctrl+C Copy HTML · Ctrl+Shift+C Copy as… (Markdown, AsciiDoc, CentrMark, RST, HTML, RTF) · Ctrl+Z/Y Undo/Redo.", LabelStyle.body),
            Label("Report issues: https://github.com/Desktop-Tooling/notorious/issues", LabelStyle.tertiary),
            StyledButton("Back to Notes", ButtonVariant.secondary, () @safe {
                sp.screen = Screen.workspace;
                sp.tick = sp.tick.value + 1;
            }),
        ).spacing(10).padding(20).flexGrow(1).height(Length.percent(100));
        break;
    }

    auto body = HStack(sidebar, Separator(true), mainPane)
        .flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);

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
}

private void bindAllSession(ref DuiApp app, ref AppSession s) @safe
{
    app.bind(s.tick);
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

int runSelfTest(ref NoteStore store) @trusted
{
    writeln(appVersionLine(), " self-test");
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

version (NotoriousWindowed)
{
    void runWindowedApp(ref NoteStore store, string initialOpenId = "") @trusted
    {
        version (Windows)
        {
            import notorious.win32_host : Win32HostWindow, systemPrefersDark, openOrFocusStickyWindow;

            AppSession session;
            session.store = store;
            session.isDark = systemPrefersDark();
            wireCatalog(session);
            if (initialOpenId.length)
                openEditor(session, initialOpenId);

            DuiApp app;
            bindAllSession(app, session);
            auto sp = &session;
            auto ap = &app;
            app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, null);
            app.theme.reset(session.isDark ? ThemeMode.dark : ThemeMode.light);

            auto win = new Win32HostWindow(&app);
            session.onHideMain = () @trusted { win.hideMainToTray(); };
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
            win.onBeforeHide = () @safe { saveNote(sp.editor); };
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
                if (sp.screen == Screen.workspace || sp.screen == Screen.editor)
                {
                    if (ev.ctrl)
                    {
                        handleEditorShortcut(sp.editor, ev);
                        return ev.key == "S" || ev.key == "s"
                            || ev.key == "Z" || ev.key == "z"
                            || ev.key == "Y" || ev.key == "y";
                    }
                }
                return false;
            };
            win.onSystemTheme = (bool dark) @trusted {
                sp.isDark = dark;
                ap.theme.setMode(dark ? ThemeMode.dark : ThemeMode.light);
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
                auto xDisp = glfwGetX11Display();
                auto xWin = glfwGetX11Window(window);
                if (xDisp is null || xWin == 0)
                    return;
                gpu.attachX11(xDisp, xWin, 0, winW, winH);
            }
            if (!gpu.attached)
            {
                stderr.writeln("Vello attach failed.");
                return;
            }
            scope (exit)
                gpu.shutdown();

            DuiApp app;
            bindAllSession(app, session);
            auto sp = &session;
            auto ap = &app;
            app.init((ref UiBuilder ui) @trusted { return buildRoot(*sp, *ap); }, gpu);

            extern (C) void scaleThunk(void* win, float* sx, float* sy) nothrow @nogc
            {
                glfwGetWindowContentScale(cast(GLFWwindow*) win, sx, sy);
            }
            {
                int fbW, fbH;
                glfwGetFramebufferSize(window, &fbW, &fbH);
                auto sc = contentScaleFromGlfw(cast(void*) window, cast(GlfwContentScaleFn) &scaleThunk);
                app.dew.syncFromFramebuffer(fbW, fbH, sc);
            }
            fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
            app.frame();

            bool mouseWasDown;
            while (!glfwWindowShouldClose(window))
            {
                glfwWaitEventsTimeout(0.05);
                int fbW, fbH;
                glfwGetFramebufferSize(window, &fbW, &fbH);
                float sx, sy;
                glfwGetWindowContentScale(window, &sx, &sy);
                app.dew.syncFromFramebuffer(fbW, fbH, ScaleFactor(sx, sy));

                double mx, my;
                glfwGetCursorPos(window, &mx, &my);
                const down = glfwGetMouseButton(window, GLFW_MOUSE_BUTTON_LEFT) == GLFW_PRESS;
                if (down != mouseWasDown)
                {
                    PointerEvent ev;
                    ev.x = cast(float) mx;
                    ev.y = cast(float) my;
                    ev.kind = PointerKind.Mouse;
                    ev.phase = down ? PointerPhase.Down : PointerPhase.Up;
                    ev.button = PointerButton.Left;
                    ev.pressed = down;
                    ev.primary = true;
                    app.pointer(ev);
                    app.requestRebuild();
                }
                mouseWasDown = down;
                if (app.needsRebuild || app.theme.animating)
                {
                    fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
                    app.frame();
                }
            }
        }
    }
}
