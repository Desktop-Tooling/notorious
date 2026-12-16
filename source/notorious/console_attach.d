/**
 * Desktop GUI-subsystem programs never flash a console window on Windows.
 * When started from a terminal with CLI flags, re-attach to the parent console
 * so CLI output (--version, --help, --self-test) is visible without spawning a window.
 */
module notorious.console_attach;

void attachParentConsoleIfAny() @trusted nothrow
{
    version (Windows)
    {
        import core.sys.windows.windows;
        import std.stdio : stdout, stderr, stdin;

        enum DWORD ATTACH_PARENT_PROCESS_ = cast(DWORD)-1;
        auto outH = GetStdHandle(STD_OUTPUT_HANDLE);
        if (outH !is null && outH != INVALID_HANDLE_VALUE)
            return;
        if (!AttachConsole(ATTACH_PARENT_PROCESS_))
            return;
        try
        {
            stdout.reopen("CONOUT$", "w");
            stderr.reopen("CONOUT$", "w");
            stdin.reopen("CONIN$", "r");
        }
        catch (Exception)
        {
        }
    }
}
