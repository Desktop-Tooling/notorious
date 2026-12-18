/**
 * Notorious — cross-platform TickTick-inspired notes, checklists, and canvas studio
 * built with D, dui/dew, and tgc.
 */
module app;

import tgc.gcobj;
import std.stdio;
import std.getopt;
import notorious;

int main(string[] args)
{
    attachParentConsoleIfAny();

    if (args.length >= 2 && isCliSubcommand(args[1]))
    {
        auto store = NoteStore.openDefault();
        store.ensureSeed();
        string openId;
        auto code = dispatchCli(store, args, openId);
        if (!openId.length)
            return code;
        version (NotoriousWindowed)
        {
            runWindowedApp(store, openId);
            return 0;
        }
        else
        {
            runHeadlessCatalog(store);
            return 0;
        }
    }

    bool showVersion;
    bool headlessDemo;
    bool selfTest;
    bool verifyWin32;
    string dumpShotsDir;
    auto helpInfo = getopt(args,
        "version", "Print version and exit", &showVersion,
        "headless", "Run one SoftwareBackend frame (CI / smoke)", &headlessDemo,
        "self-test", "Run automated UI + layout audit across screens", &selfTest,
        "verify-win32", "Run real Win32 HWND WndProc click/drag/capture verification", &verifyWin32,
        "dump-shots", "Render offscreen GDI PNG screenshots to directory", &dumpShotsDir);
    if (helpInfo.helpWanted)
    {
        defaultGetoptPrinter("Notorious — notes, checklists & canvas studio.", helpInfo.options);
        return 0;
    }
    if (showVersion)
    {
        writeln(appVersionLine);
        return 0;
    }

    auto store = NoteStore.openDefault();
    store.ensureSeed();

    if (selfTest)
        return runSelfTest(store);
    if (verifyWin32)
        return runWin32Verify();
    if (dumpShotsDir.length)
        return dumpVisualShots(store, dumpShotsDir);

    version (NotoriousWindowed)
    {
        if (headlessDemo)
            runHeadlessCatalog(store);
        else
            runWindowedApp(store);
    }
    else
    {
        runHeadlessCatalog(store);
    }
    return 0;
}
