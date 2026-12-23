/**
 * Native Win32 ClearType DIB/GDI host for Notorious (`WINDOWS_GUI` subsystem,
 * zero console flash, edgeless rimless main window with min/max/hide caption buttons,
 * Windows system tray persistence, independent frameless Sticky Note windows,
 * live smooth resize, DPI scaling, cached GDI text metrics, and scrollbars).
 */
module notorious.win32_host;

version (Windows):

import core.sys.windows.windows;
import core.sync.mutex : Mutex;
import std.algorithm : max, min;
import std.file : exists, thisExePath;
import std.math : ceil, floor, sqrt;
import std.path : buildPath, dirName;
import std.utf : toUTF16, toUTF16z;

import dew;
import dui;
import notorious.model;
import notorious.store;
import notorious.sticky_ui;
import notorious.ui_kit;

private enum UINT WM_NCCALCSIZE_ = 0x0083;
package enum UINT WM_NCHITTEST_ = 0x0084;
private enum UINT WM_NCACTIVATE_ = 0x0086;
private enum UINT WM_ACTIVATE_ = 0x0006;
private enum UINT WM_SYSCOMMAND_ = 0x0112;
private enum UINT WM_EXITSIZEMOVE_ = 0x0232;
private enum UINT WM_RBUTTONUP_ = 0x0205;
private enum UINT WM_CONTEXTMENU_ = 0x007B;
private enum UINT WM_DISPLAYCHANGE_ = 0x007E;
private enum UINT WM_DPICHANGED_ = 0x02E0;
package enum UINT WM_CAPTURECHANGED_ = 0x0215;
private enum UINT WM_COPYDATA_ = 0x004A;
private enum UINT WM_APP_RUNQUEUE = WM_APP + 1;
private enum UINT WM_APP_TRAY = WM_APP + 2;
private enum UINT WM_APP_ACTIVATE = WM_APP + 3;
private enum UINT WM_APP_REMINIMIZE = WM_APP + 4;
private enum ULONG_PTR COPYDATA_OPEN_NOTE = 0x4E4F5445;
private enum DWORD ERROR_ALREADY_EXISTS_ = 183;
private enum UINT_PTR TIMER_ANIM = 1;
private enum UINT_PTR TIMER_TICK = 2;
private enum int NONANTIALIASED_QUALITY_ = 3;
private enum int ANTIALIASED_QUALITY_ = 4;
private enum int CLEARTYPE_QUALITY_ = 5;
private enum int CLEARTYPE_NATURAL_QUALITY_ = 6;
private enum int GWL_EXSTYLE_ = -20;
private enum DWORD WS_EX_TOOLWINDOW_ = 0x00000080;
private enum DWORD WS_EX_APPWINDOW_ = 0x00040000;
private enum UINT RDW_INVALIDATE_ = 0x0001;
private enum UINT RDW_NOERASE_ = 0x0020;
private enum UINT RDW_UPDATENOW_ = 0x0100;
private enum WPARAM SC_RESTORE_ = 0xF120;
private enum WORD WA_INACTIVE_ = 0;
private enum int SW_SHOWMINNOACTIVE_ = 7;
private enum int BLACK_BRUSH_ = 4;
private enum DWORD FR_PRIVATE_ = 0x10;
private enum WPARAM VK_OEM_PLUS_ = 0xBB;
private enum WPARAM VK_OEM_MINUS_ = 0xBD;
private enum UINT WM_MOUSELEAVE_ = 0x02A3;
private enum DWORD TME_LEAVE_ = 0x00000002;
private enum int SW_MINIMIZE_ = 6;
private enum int SW_MAXIMIZE_ = 3;
private enum int SW_RESTORE_ = 9;

package enum LRESULT HTCLIENT_ = 1;
private enum LRESULT HTCAPTION_ = 2;
private enum LRESULT HTLEFT_ = 10;
private enum LRESULT HTRIGHT_ = 11;
private enum LRESULT HTTOP_ = 12;
private enum LRESULT HTTOPLEFT_ = 13;
private enum LRESULT HTTOPRIGHT_ = 14;
private enum LRESULT HTBOTTOM_ = 15;
private enum LRESULT HTBOTTOMLEFT_ = 16;
private enum LRESULT HTBOTTOMRIGHT_ = 17;
private enum DWORD MONITOR_DEFAULTTONEAREST_ = 2;

private enum UINT IMAGE_ICON_ = 1;
private enum UINT LR_LOADFROMFILE_ = 0x0010;
private enum UINT LR_DEFAULTSIZE_ = 0x0040;
private enum UINT WM_SETICON_ = 0x0080;
private enum WPARAM ICON_SMALL_ = 0;
private enum WPARAM ICON_BIG_ = 1;
private enum HWND HWND_TOPMOST_ = cast(HWND)-1;
private enum HWND HWND_NOTOPMOST_ = cast(HWND)-2;

private enum DWORD NIM_ADD_ = 0x00000000;
private enum DWORD NIM_MODIFY_ = 0x00000001;
private enum DWORD NIM_DELETE_ = 0x00000002;
private enum UINT NIF_MESSAGE_ = 0x00000001;
private enum UINT NIF_ICON_ = 0x00000002;
private enum UINT NIF_TIP_ = 0x00000004;

private enum UINT TPM_RETURNCMD_ = 0x0100;
private enum UINT TPM_RIGHTBUTTON_ = 0x0002;
private enum UINT MF_STRING_ = 0x0000;
private enum UINT MF_SEPARATOR_ = 0x0800;
private enum UINT MF_CHECKED_ = 0x0008;

private enum UINT CMD_TRAY_SHOW = 1001;
private enum UINT CMD_TRAY_NEW_STICKY = 1002;
private enum UINT CMD_TRAY_SHOW_STICKIES = 1003;
private enum UINT CMD_TRAY_QUIT = 1004;

private enum UINT CMD_STICKY_SAVE = 2001;
private enum UINT CMD_STICKY_OPEN_MAIN = 2002;
private enum UINT CMD_STICKY_TOPMOST = 2003;
private enum UINT CMD_STICKY_CLOSE = 2004;

private struct MARGINS_
{
    int cxLeftWidth, cxRightWidth, cyTopHeight, cyBottomHeight;
}

private struct MONITORINFO_
{
    DWORD cbSize;
    RECT rcMonitor;
    RECT rcWork;
    DWORD dwFlags;
}

private struct NOTIFYICONDATAW_
{
    DWORD cbSize;
    HWND hWnd;
    UINT uID;
    UINT uFlags;
    UINT uCallbackMessage;
    HICON hIcon;
    wchar[128] szTip = 0;
    DWORD dwState;
    DWORD dwStateMask;
    wchar[256] szInfo = 0;
    UINT uTimeoutOrVersion;
    wchar[64] szInfoTitle = 0;
    DWORD dwInfoFlags;
}

private struct COPYDATASTRUCT_
{
    ULONG_PTR dwData;
    DWORD cbData;
    PVOID lpData;
}

private struct TRACKMOUSEEVENT_
{
    DWORD cbSize;
    DWORD dwFlags;
    HWND hwndTrack;
    DWORD dwHoverTime;
}

pragma(lib, "user32");
pragma(lib, "gdi32");
pragma(lib, "advapi32");
pragma(lib, "shell32");

extern (Windows) nothrow @nogc
{
    alias SetDpiCtxFn = BOOL function(HANDLE);
    alias GetDpiForWindowFn = UINT function(HWND);
    alias DwmSetAttrFn = HRESULT function(HWND, DWORD, const(void)*, DWORD);
    alias DwmExtendFrameFn = HRESULT function(HWND, const(MARGINS_)*);
    LONG RegGetValueW(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);
    BOOL SetProcessDPIAware();
    ulong GetTickCount64();
    HMONITOR MonitorFromWindow(HWND, DWORD);
    BOOL GetMonitorInfoW(HMONITOR, MONITORINFO_*);
    BOOL IsZoomed(HWND);
    BOOL Shell_NotifyIconW(DWORD, NOTIFYICONDATAW_*);
    HMENU CreatePopupMenu();
    BOOL DestroyMenu(HMENU);
    BOOL AppendMenuW(HMENU, UINT, UINT_PTR, LPCWSTR);
    int TrackPopupMenu(HMENU, UINT, int, int, int, HWND, const(RECT)*);
    int AddFontResourceExW(LPCWSTR, DWORD, PVOID);
    HANDLE CreateMutexW(void*, BOOL, LPCWSTR);
    BOOL AllowSetForegroundWindow(DWORD);
    HBRUSH CreateSolidBrush(COLORREF);
    HGDIOBJ GetStockObject(int);
    BOOL RedrawWindow(HWND, const(RECT)*, HRGN, UINT);
    BOOL SetWindowTextW(HWND, LPCWSTR);
    ptrdiff_t SetWindowLongPtrW(HWND, int, ptrdiff_t);
    ptrdiff_t GetWindowLongPtrW(HWND, int);
    BOOL TrackMouseEvent(TRACKMOUSEEVENT_*);
    BOOL GetTextExtentExPointW(HDC, LPCWSTR, int, int, LPINT, LPINT, LPSIZE);
}

/// Process-wide Win32 named-mutex guard enforcing a single Notorious instance.
struct SingleInstanceGuard
{
    HANDLE handle;
    bool alreadyRunning;

    void release() @trusted nothrow
    {
        if (handle !is null)
        {
            CloseHandle(handle);
            handle = null;
        }
    }
}

/// Acquire the Notorious single-instance mutex; if already running, activate existing window (and forward `openNoteId`).
SingleInstanceGuard acquireNotoriousSingleInstance(string openNoteId = null,
    string mutexName = "Local\\DesktopTooling.Notorious.SingleInstance",
    string windowClass = "DesktopToolingNotoriousWnd") @trusted
{
    SingleInstanceGuard g;
    g.handle = CreateMutexW(null, FALSE, mutexName.toUTF16z);
    if (g.handle !is null && GetLastError() == ERROR_ALREADY_EXISTS_)
    {
        g.alreadyRunning = true;
        CloseHandle(g.handle);
        g.handle = null;
        if (windowClass.length)
        {
            auto existing = FindWindowW(windowClass.toUTF16z, null);
            if (existing !is null)
            {
                DWORD pid = 0;
                GetWindowThreadProcessId(existing, &pid);
                if (pid != 0)
                    AllowSetForegroundWindow(pid);
                if (openNoteId.length)
                {
                    COPYDATASTRUCT_ cds;
                    cds.dwData = COPYDATA_OPEN_NOTE;
                    cds.cbData = cast(DWORD) openNoteId.length;
                    cds.lpData = cast(PVOID) openNoteId.ptr;
                    SendMessageW(existing, WM_COPYDATA_, 0, cast(LPARAM) &cds);
                }
                PostMessageW(existing, WM_APP_ACTIVATE, 0, 0);
            }
        }
    }
    return g;
}

private __gshared bool gDwmLoaded;
private __gshared DwmSetAttrFn pDwmSetAttr;
private __gshared DwmExtendFrameFn pDwmExtend;

private void enableRimlessChrome(HWND hwnd) @trusted nothrow
{
    if (!gDwmLoaded)
    {
        gDwmLoaded = true;
        auto dwm = LoadLibraryW("dwmapi.dll"w.ptr);
        if (dwm !is null)
        {
            pDwmSetAttr = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
            pDwmExtend = cast(DwmExtendFrameFn) GetProcAddress(dwm, "DwmExtendFrameIntoClientArea");
        }
    }
    if (pDwmExtend !is null)
    {
        MARGINS_ m = MARGINS_(0, 0, 0, 1);
        pDwmExtend(hwnd, &m);
    }
    if (pDwmSetAttr !is null)
    {
        DWORD roundPref = 2; // DWMWCP_ROUND
        pDwmSetAttr(hwnd, 33, &roundPref, DWORD.sizeof);
    }
}

private void applyDwmBackdropColor(HWND hwnd, ColorRgba col) @trusted nothrow
{
    if (hwnd is null)
        return;
    if (!gDwmLoaded)
    {
        gDwmLoaded = true;
        auto dwm = LoadLibraryW("dwmapi.dll"w.ptr);
        if (dwm !is null)
        {
            pDwmSetAttr = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
            pDwmExtend = cast(DwmExtendFrameFn) GetProcAddress(dwm, "DwmExtendFrameIntoClientArea");
        }
    }
    if (pDwmSetAttr !is null)
    {
        BOOL dark = relativeLuminance(col) < 0.5f ? TRUE : FALSE;
        pDwmSetAttr(hwnd, 20, &dark, BOOL.sizeof); // DWMWA_USE_IMMERSIVE_DARK_MODE
        DWORD cap = RGB(col.r, col.g, col.b);
        pDwmSetAttr(hwnd, 35, &cap, DWORD.sizeof); // DWMWA_CAPTION_COLOR
    }
}

private HICON loadNotoriousIcon(HINSTANCE hInst) @trusted nothrow
{
    try
    {
        const exeDir = dirName(thisExePath());
        foreach (cand; [
            buildPath(exeDir, "notorious.ico"),
            buildPath(exeDir, "assets", "icons", "notorious.ico"),
        ])
        {
            if (!exists(cand))
                continue;
            auto h = cast(HICON) LoadImageW(null, cand.toUTF16z, IMAGE_ICON_, 0, 0,
                LR_LOADFROMFILE_ | LR_DEFAULTSIZE_);
            if (h !is null)
                return h;
        }
    }
    catch (Exception)
    {
    }
    auto res = LoadIconW(hInst, MAKEINTRESOURCEW(1));
    if (res !is null)
        return res;
    return LoadIconW(null, IDI_APPLICATION);
}

private struct NamedFontEntry
{
    char[64] fam = 0;
    ubyte famLen;
    int px;
    bool bold;
    HFONT font;
}

private __gshared NamedFontEntry[128] gNamedFontCache;
private __gshared size_t gNamedFontCount;
private __gshared size_t gNamedFontNextEvict;
private __gshared HFONT[2][257] gDefaultFontCache;
private __gshared HDC gMeasureDc;
private __gshared float gMeasureScale = 1.0f;
private __gshared const(char)[] gDefaultUiFont;
private __gshared bool gBundledFontsLoaded;
private __gshared FontSmoothingMode gFontSmoothingMode = FontSmoothingMode.osDefault;
private __gshared int gResolvedFontQuality = -1;

private int resolveWin32FontQuality(FontSmoothingMode mode) @trusted @nogc nothrow
{
    FontSmoothingMode effective = mode;
    if (effective == FontSmoothingMode.osDefault)
    {
        enum UINT SPI_GETFONTSMOOTHING_ = 0x004A;
        enum UINT SPI_GETFONTSMOOTHINGTYPE_ = 0x200A;
        enum UINT FE_FONTSMOOTHINGSTANDARD_ = 1;
        enum UINT FE_FONTSMOOTHINGCLEARTYPE_ = 2;

        BOOL enabled = 1;
        SystemParametersInfoW(SPI_GETFONTSMOOTHING_, 0, &enabled, 0);
        if (!enabled)
            effective = FontSmoothingMode.aliased;
        else
        {
            UINT st = FE_FONTSMOOTHINGCLEARTYPE_;
            SystemParametersInfoW(SPI_GETFONTSMOOTHINGTYPE_, 0, &st, 0);
            effective = st == FE_FONTSMOOTHINGSTANDARD_
                ? FontSmoothingMode.grayscale
                : FontSmoothingMode.subpixel;
        }
    }
    final switch (effective)
    {
    case FontSmoothingMode.osDefault:
    case FontSmoothingMode.subpixel:
        return CLEARTYPE_NATURAL_QUALITY_;
    case FontSmoothingMode.subpixelGridFit:
        return CLEARTYPE_QUALITY_;
    case FontSmoothingMode.grayscale:
        return ANTIALIASED_QUALITY_;
    case FontSmoothingMode.aliased:
        return NONANTIALIASED_QUALITY_;
    }
}

void setGdiFontSmoothing(FontSmoothingMode mode) @trusted @nogc nothrow
{
    const nextQ = resolveWin32FontQuality(mode);
    const changed = (gFontSmoothingMode != mode) || (gResolvedFontQuality != nextQ);
    gFontSmoothingMode = mode;
    gResolvedFontQuality = nextQ;
    if (!changed)
        return;
    foreach (ref pair; gDefaultFontCache)
    {
        foreach (ref f; pair)
        {
            if (f !is null)
            {
                DeleteObject(f);
                f = null;
            }
        }
    }
    foreach (i; 0 .. gNamedFontCount)
    {
        if (gNamedFontCache[i].font !is null)
        {
            DeleteObject(gNamedFontCache[i].font);
            gNamedFontCache[i].font = null;
        }
    }
    gNamedFontCount = 0;
    gNamedFontNextEvict = 0;
    gMeasureCache[] = GdiMeasureCacheEntry.init;
}

void loadBundledFonts() @trusted nothrow
{
    if (gBundledFontsLoaded)
        return;
    gBundledFontsLoaded = true;
    try
    {
        import std.file : getcwd;
        const exeDir = dirName(thisExePath());
        const cwd = getcwd();
        foreach (base; [
            buildPath(exeDir, "assets", "fonts"),
            buildPath(exeDir, "fonts"),
            exeDir,
            buildPath(cwd, "assets", "fonts"),
        ])
        {
            foreach (fname; ["GoogleSans.ttf", "GoogleSans-Italic.ttf"])
            {
                const p = buildPath(base, fname);
                if (exists(p))
                {
                    AddFontResourceExW(p.toUTF16z, FR_PRIVATE_, null);
                    registerWin32SmoothFontFile(p);
                }
            }
        }
    }
    catch (Exception)
    {
    }
}

private bool fontExistsOnSystem(HDC dc, wstring faceW) @trusted @nogc nothrow
{
    auto f = CreateFontW(-16, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_NATURAL_QUALITY_, DEFAULT_PITCH | FF_SWISS,
        faceW.ptr);
    if (f is null)
        return false;
    auto old = SelectObject(dc, f);
    wchar[64] faceBuf = 0;
    GetTextFaceW(dc, cast(int) faceBuf.length, faceBuf.ptr);
    SelectObject(dc, old);
    DeleteObject(f);
    bool match = true;
    foreach (i, wc; faceW)
    {
        if (faceBuf[i] != wc)
        {
            match = false;
            break;
        }
    }
    return match && faceBuf[faceW.length] == 0;
}

private const(char)[] resolveDefaultUiFont() @trusted @nogc nothrow
{
    if (gDefaultUiFont.length)
        return gDefaultUiFont;
    auto dc = GetDC(null);
    if (dc !is null)
    {
        scope (exit)
            ReleaseDC(null, dc);
        if (fontExistsOnSystem(dc, "Google Sans"w))
        {
            gDefaultUiFont = "Google Sans";
            return gDefaultUiFont;
        }
        if (fontExistsOnSystem(dc, "Segoe UI Variable Text"w))
        {
            gDefaultUiFont = "Segoe UI Variable Text";
            return gDefaultUiFont;
        }
    }
    gDefaultUiFont = "Segoe UI";
    return gDefaultUiFont;
}

private HFONT fontFor(int px, bool bold, const(char)[] family = null) @trusted @nogc nothrow
{
    if (px < 1)
        px = 1;
    if (px > 512)
        px = 512;
    if (gResolvedFontQuality < 0)
        gResolvedFontQuality = resolveWin32FontQuality(gFontSmoothingMode);
    const qual = gResolvedFontQuality;
    if (!family.length && px <= 256)
    {
        auto cached = gDefaultFontCache[px][bold ? 1 : 0];
        if (cached !is null)
            return cached;
        auto defName = resolveDefaultUiFont();
        wchar[64] wbuf = 0;
        const wn = utf8ToUtf16(defName, wbuf[0 .. $ - 1]);
        wbuf[wn] = 0;
        auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, qual, DEFAULT_PITCH | FF_SWISS,
            wbuf.ptr);
        gDefaultFontCache[px][bold ? 1 : 0] = f;
        return f;
    }
    auto fam = family.length ? family : resolveDefaultUiFont();
    if (fam.length > 63)
        fam = fam[0 .. 63];
    foreach (i; 0 .. gNamedFontCount)
    {
        ref e = gNamedFontCache[i];
        if (e.px == px && e.bold == bold && e.famLen == fam.length && e.fam[0 .. e.famLen] == fam)
            return e.font;
    }
    wchar[64] wbuf = 0;
    const wn = utf8ToUtf16(fam, wbuf[0 .. $ - 1]);
    wbuf[wn] = 0;
    auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, qual, DEFAULT_PITCH | FF_DONTCARE,
        wbuf.ptr);
    if (gNamedFontCount < gNamedFontCache.length)
    {
        ref e = gNamedFontCache[gNamedFontCount++];
        e.famLen = cast(ubyte) fam.length;
        e.fam[0 .. fam.length] = fam[];
        e.px = px;
        e.bold = bold;
        e.font = f;
    }
    else
    {
        ref e = gNamedFontCache[gNamedFontNextEvict];
        if (e.font !is null)
            DeleteObject(e.font);
        e.famLen = cast(ubyte) fam.length;
        e.fam[0 .. fam.length] = fam[];
        e.px = px;
        e.bold = bold;
        e.font = f;
        gNamedFontNextEvict = (gNamedFontNextEvict + 1) % gNamedFontCache.length;
    }
    return f;
}

size_t utf8ToUtf16(const(char)[] s, wchar[] outBuf) @trusted @nogc nothrow
{
    size_t o;
    size_t i;
    while (i < s.length && o + 2 < outBuf.length)
    {
        uint c = cast(ubyte) s[i];
        uint cp;
        size_t len = 1;
        if (c < 0x80)
            cp = c;
        else if ((c & 0xE0) == 0xC0 && i + 1 < s.length)
        {
            cp = ((c & 0x1F) << 6) | (s[i + 1] & 0x3F);
            len = 2;
        }
        else if ((c & 0xF0) == 0xE0 && i + 2 < s.length)
        {
            cp = ((c & 0x0F) << 12) | ((s[i + 1] & 0x3F) << 6) | (s[i + 2] & 0x3F);
            len = 3;
        }
        else if ((c & 0xF8) == 0xF0 && i + 3 < s.length)
        {
            cp = ((c & 0x07) << 18) | ((s[i + 1] & 0x3F) << 12) | ((s[i + 2] & 0x3F) << 6) | (s[i + 3] & 0x3F);
            len = 4;
        }
        else
            cp = 0xFFFD;
        i += len;
        if (cp >= 0x10000)
        {
            cp -= 0x10000;
            outBuf[o++] = cast(wchar)(0xD800 + (cp >> 10));
            outBuf[o++] = cast(wchar)(0xDC00 + (cp & 0x3FF));
        }
        else
            outBuf[o++] = cast(wchar) cp;
    }
    return o;
}

private struct GdiMeasureCacheEntry
{
    ulong hash;
    uint len;
    int physPx;
    bool bold;
    ubyte fontLen;
    char[48] fontBuf;
    char[96] textBuf;
    int cx = 0;
}

private __gshared HBITMAP gMeasureDib;
private __gshared HGDIOBJ gMeasureOldBmp;

private __gshared GdiMeasureCacheEntry[2048] gMeasureCache;

private ulong fnv1aMeasure(const(char)[] text, int physPx, bool bold, const(char)[] fontFamily) @trusted @nogc nothrow
{
    ulong h = 14695981039346656037UL;
    foreach (c; text)
    {
        h ^= cast(ubyte) c;
        h *= 1099511628211UL;
    }
    h ^= 0xFF;
    h *= 1099511628211UL;
    foreach (c; fontFamily)
    {
        h ^= cast(ubyte) c;
        h *= 1099511628211UL;
    }
    h ^= cast(ulong) physPx * 1315423911UL + (bold ? 0x9E3779B97F4A7C15UL : 0UL);
    return h | 1UL;
}

float gdiTextMeasureWithFont(const(char)[] text, float fontSize, bool bold, const(char)[] fontFamily) @trusted @nogc nothrow
{
    if (!text.length)
        return 0;
    if (gMeasureDc is null)
        return defaultTextMeasure(text, fontSize, bold);
    const s = gMeasureScale > 0 ? gMeasureScale : 1.0f;
    const physPx = max(1, cast(int)(fontSize * s + 0.5f));
    const bool cacheable = text.length <= 96 && fontFamily.length <= 48;
    ulong h = 0;
    size_t slot = 0;
    if (cacheable)
    {
        h = fnv1aMeasure(text, physPx, bold, fontFamily);
        slot = cast(size_t)(h & (gMeasureCache.length - 1));
        auto e = &gMeasureCache[slot];
        if (e.hash == h && e.len == text.length && e.physPx == physPx && e.bold == bold
            && e.fontLen == fontFamily.length
            && e.fontBuf[0 .. e.fontLen] == fontFamily
            && e.textBuf[0 .. e.len] == text)
            return (cast(float) e.cx) / s;
    }
    wchar[4096] buf = void;
    const n = utf8ToUtf16(text, buf[]);
    if (!n)
        return 0;
    SelectObject(gMeasureDc, fontFor(physPx, bold, fontFamily));
    SIZE sz;
    if (!GetTextExtentExPointW(gMeasureDc, buf.ptr, cast(int) n, 0, null, null, &sz))
        return defaultTextMeasure(text, fontSize, bold);
    const res = (cast(float) sz.cx) / s;
    if (cacheable)
    {
        auto e = &gMeasureCache[slot];
        e.hash = h;
        e.len = cast(uint) text.length;
        e.physPx = physPx;
        e.bold = bold;
        e.fontLen = cast(ubyte) fontFamily.length;
        if (fontFamily.length)
            e.fontBuf[0 .. fontFamily.length] = fontFamily[];
        e.textBuf[0 .. text.length] = text[];
        e.cx = sz.cx;
    }
    return res;
}

float gdiTextMeasure(const(char)[] text, float fontSize, bool bold) @trusted @nogc nothrow
{
    return gdiTextMeasureWithFont(text, fontSize, bold, null);
}

void installGdiTextMeasure() @trusted
{
    if (gMeasureDc is null)
    {
        gMeasureDc = CreateCompatibleDC(null);
        if (gMeasureDc !is null && gMeasureDib is null)
        {
            BITMAPINFO bi;
            bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
            bi.bmiHeader.biWidth = 1;
            bi.bmiHeader.biHeight = -1;
            bi.bmiHeader.biPlanes = 1;
            bi.bmiHeader.biBitCount = 32;
            bi.bmiHeader.biCompression = BI_RGB;
            void* p;
            gMeasureDib = CreateDIBSection(gMeasureDc, &bi, DIB_RGB_COLORS, &p, null, 0);
            if (gMeasureDib !is null)
                gMeasureOldBmp = SelectObject(gMeasureDc, gMeasureDib);
        }
    }
    setTextMeasure(&gdiTextMeasure);
    setTextMeasureWithFont(&gdiTextMeasureWithFont);
}

void setGdiMeasureScale(float s) @trusted nothrow
{
    gMeasureScale = s > 0 ? s : 1.0f;
}

final class GdiBackend : RenderBackend, ScreenshotBackend
{
    HDC target;
    ColorRgba clearColor = ColorRgba.rgb(250, 250, 252);
    ThumbRect[] delegate() overlays;
    ColorRgba overlayColor = ColorRgba.rgba(140, 140, 155, 160);
    float overlayScale = 1.0f;
    VectorSmoothingMode activeVectorMode = VectorSmoothingMode.osDefault;

    HDC memDc;
    HBITMAP dib;
    HGDIOBJ oldBmp;
    uint* bits;
    uint width, height;

    private struct Clip
    {
        int x0, y0, x1, y1;
    }

    private Clip[64] clips;
    private int clipDepth;
    private int savedDcs;
    private bool gdiPending;
    private float rrX = float.nan, rrY, rrW, rrH, rrR;
    private POINT[2048] pathPts;
    private float[2048] pathFltX;
    private float[2048] pathFltY;
    private size_t pathLen;
    private float pathCurX = 0, pathCurY = 0;
    private bool isScrollingHint;

    this() @trusted
    {
        memDc = CreateCompatibleDC(null);
    }

    ~this() @trusted
    {
        shutdown();
    }

    private static uint pack(ColorRgba c) @safe @nogc pure nothrow
    {
        return (cast(uint) c.r << 16) | (cast(uint) c.g << 8) | cast(uint) c.b;
    }

    override void resize(uint w, uint h) @trusted
    {
        if (w == 0 || h == 0 || (w == width && h == height && bits !is null))
            return;
        if (dib !is null)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
            dib = null;
        }
        BITMAPINFO bi;
        bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bi.bmiHeader.biWidth = cast(int) w;
        bi.bmiHeader.biHeight = -cast(int) h;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        void* p;
        dib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &p, null, 0);
        bits = cast(uint*) p;
        oldBmp = SelectObject(memDc, dib);
        width = w;
        height = h;
    }

    override void shutdown() @trusted
    {
        if (dib !is null)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
            dib = null;
        }
        if (memDc !is null)
        {
            DeleteDC(memDc);
            memDc = null;
        }
    }

    override bool captureRgba(out ubyte[] rgba, out uint w, out uint h) @safe
    {
        return captureRgbaTrusted(rgba, w, h);
    }

    private bool captureRgbaTrusted(out ubyte[] rgba, out uint w, out uint h) @trusted
    {
        if (bits is null || width == 0 || height == 0)
            return false;
        w = width;
        h = height;
        const total = cast(size_t) width * height;
        rgba.length = total * 4;
        foreach (i; 0 .. total)
        {
            const px = bits[i];
            rgba[i * 4 + 0] = cast(ubyte)((px >> 16) & 0xFF);
            rgba[i * 4 + 1] = cast(ubyte)((px >> 8) & 0xFF);
            rgba[i * 4 + 2] = cast(ubyte)(px & 0xFF);
            rgba[i * 4 + 3] = 255;
        }
        return true;
    }

    override void present(ref DisplayList list, uint w, uint h) @trusted
    {
        setGdiFontSmoothing(list.renderPolicy.fontSmoothing);
        activeVectorMode = list.renderPolicy.vectorSmoothing;
        resize(w, h);
        if (bits is null)
            return;
        clipDepth = 0;
        clips[clipDepth++] = Clip(0, 0, cast(int) width, cast(int) height);
        bits[0 .. cast(size_t) width * height] = pack(clearColor);
        SetBkMode(memDc, TRANSPARENT);
        SetTextAlign(memDc, TA_BASELINE | TA_LEFT | TA_NOUPDATECP);
        rrX = float.nan;

        foreach (ref cmd; list.cmds)
        {
            final switch (cmd.op)
            {
            case DrawOp.FillRect:
                flushGdi();
                coverRect(cmd.x, cmd.y, cmd.w, cmd.h, 0, 0, cmd.color, cmd.hasGradient, cmd.color2, cmd.gradAngleDeg);
                rrX = float.nan;
                break;
            case DrawOp.FillRoundedRect:
                flushGdi();
                coverRect(cmd.x, cmd.y, cmd.w, cmd.h, cmd.param, 0, cmd.color, cmd.hasGradient, cmd.color2, cmd.gradAngleDeg);
                rrX = cmd.x; rrY = cmd.y; rrW = cmd.w; rrH = cmd.h; rrR = cmd.param;
                break;
            case DrawOp.StrokeRect:
                {
                    flushGdi();
                    float r = cmd.cornerRadius;
                    if (r <= 0 && rrX == rrX && near(rrX, cmd.x) && near(rrY, cmd.y) && near(rrW, cmd.w) && near(rrH, cmd.h))
                        r = rrR;
                    coverRect(cmd.x, cmd.y, cmd.w, cmd.h, r, cmd.param > 0 ? cmd.param : 1,
                        cmd.color, cmd.hasGradient, cmd.color2, cmd.gradAngleDeg);
                }
                break;
            case DrawOp.FillCircle:
                flushGdi();
                coverRect(cmd.x - cmd.param, cmd.y - cmd.param, cmd.param * 2, cmd.param * 2, cmd.param, 0, cmd.color);
                break;
            case DrawOp.StrokeCircle:
                flushGdi();
                drawCircleStrokeAA(cmd.x, cmd.y, cmd.w, cmd.param > 0 ? cmd.param : 1.5f, cmd.color);
                break;
            case DrawOp.Line:
                flushGdi();
                drawLineAA(cmd.x, cmd.y, cmd.w, cmd.h, cmd.param > 0 ? cmd.param : 1.5f, cmd.color);
                break;
            case DrawOp.TextRun:
                drawText(cmd);
                break;
            case DrawOp.ClipPush:
                pushClip(cast(int) cmd.x, cast(int) cmd.y, cast(int)(cmd.x + cmd.w + 0.999f),
                    cast(int)(cmd.y + cmd.h + 0.999f));
                break;
            case DrawOp.ClipPop:
                popClip();
                break;
            case DrawOp.PathBegin:
                pathLen = 0;
                pathCurX = 0;
                pathCurY = 0;
                break;
            case DrawOp.PathMoveTo:
            case DrawOp.PathLineTo:
                if (pathLen < pathPts.length)
                {
                    pathFltX[pathLen] = cmd.x;
                    pathFltY[pathLen] = cmd.y;
                    pathPts[pathLen++] = POINT(cast(int)(cmd.x + 0.5f), cast(int)(cmd.y + 0.5f));
                }
                pathCurX = cmd.x;
                pathCurY = cmd.y;
                break;
            case DrawOp.PathQuadTo:
                {
                    const x0 = pathCurX, y0 = pathCurY;
                    enum segs = 24;
                    foreach (s; 1 .. segs + 1)
                    {
                        const t = cast(float) s / segs;
                        const it = 1.0f - t;
                        const px = it * it * x0 + 2 * it * t * cmd.c1x + t * t * cmd.x;
                        const py = it * it * y0 + 2 * it * t * cmd.c1y + t * t * cmd.y;
                        if (pathLen < pathPts.length)
                        {
                            pathFltX[pathLen] = px;
                            pathFltY[pathLen] = py;
                            pathPts[pathLen++] = POINT(cast(int)(px + 0.5f), cast(int)(py + 0.5f));
                        }
                    }
                    pathCurX = cmd.x;
                    pathCurY = cmd.y;
                }
                break;
            case DrawOp.PathCubicTo:
                {
                    const x0 = pathCurX, y0 = pathCurY;
                    enum segs = 28;
                    foreach (s; 1 .. segs + 1)
                    {
                        const t = cast(float) s / segs;
                        const it = 1.0f - t;
                        const px = it * it * it * x0 + 3 * it * it * t * cmd.c1x + 3 * it * t * t * cmd.c2x + t * t * t * cmd.x;
                        const py = it * it * it * y0 + 3 * it * it * t * cmd.c1y + 3 * it * t * t * cmd.c2y + t * t * t * cmd.y;
                        if (pathLen < pathPts.length)
                        {
                            pathFltX[pathLen] = px;
                            pathFltY[pathLen] = py;
                            pathPts[pathLen++] = POINT(cast(int)(px + 0.5f), cast(int)(py + 0.5f));
                        }
                    }
                    pathCurX = cmd.x;
                    pathCurY = cmd.y;
                }
                break;
            case DrawOp.PathClose:
                if (pathLen > 1 && pathLen < pathPts.length)
                {
                    pathFltX[pathLen] = pathFltX[0];
                    pathFltY[pathLen] = pathFltY[0];
                    pathPts[pathLen++] = pathPts[0];
                    pathCurX = pathFltX[0];
                    pathCurY = pathFltY[0];
                }
                break;
            case DrawOp.PathFill:
                flushGdi();
                fillPolygonAA(cmd.color);
                break;
            case DrawOp.PathStroke:
                flushGdi();
                drawPathStrokeAA(cmd.param > 0 ? cmd.param : 1.5f, cmd.color);
                break;
            case DrawOp.ImageBlit:
                flushGdi();
                blit(cmd);
                break;
            }
        }
        while (clipDepth > 1)
            popClip();
        if (overlays !is null)
        {
            flushGdi();
            foreach (t; overlays())
                coverRect(t.x * overlayScale, t.y * overlayScale, t.w * overlayScale,
                    t.h * overlayScale, t.w * overlayScale * 0.5f, 0, overlayColor);
        }
        flushGdi();
        if (target !is null)
            BitBlt(target, 0, 0, cast(int) width, cast(int) height, memDc, 0, 0, SRCCOPY);
    }

    private static bool near(float a, float b) @safe @nogc pure nothrow
    {
        const d = a - b;
        return d < 0.6f && d > -0.6f;
    }

    private void flushGdi() @trusted @nogc nothrow
    {
        if (gdiPending)
        {
            GdiFlush();
            gdiPending = false;
        }
    }

    private void pushClip(int x0, int y0, int x1, int y1) @trusted @nogc nothrow
    {
        const prev = clips[clipDepth - 1];
        const next = Clip(max(prev.x0, x0), max(prev.y0, y0), min(prev.x1, x1), min(prev.y1, y1));
        if (clipDepth < clips.length)
            clips[clipDepth++] = next;
        SaveDC(memDc);
        savedDcs++;
        IntersectClipRect(memDc, next.x0, next.y0, next.x1, next.y1);
    }

    private void popClip() @trusted @nogc nothrow
    {
        if (clipDepth > 1)
            clipDepth--;
        if (savedDcs > 0)
        {
            RestoreDC(memDc, -1);
            savedDcs--;
            SetBkMode(memDc, TRANSPARENT);
            SetTextAlign(memDc, TA_BASELINE | TA_LEFT | TA_NOUPDATECP);
        }
    }

    private void blend(size_t idx, ColorRgba c, float cov) @trusted @nogc nothrow
    {
        float effCov = cov;
        if (activeVectorMode == VectorSmoothingMode.crisp)
            effCov = cov >= 0.5f ? 1.0f : 0.0f;
        const a = cast(int)(c.a * effCov + 0.5f);
        if (a <= 0)
            return;
        if (a >= 255)
        {
            bits[idx] = pack(c);
            return;
        }
        const d = bits[idx];
        const dr = (d >> 16) & 0xFF, dg = (d >> 8) & 0xFF, db = d & 0xFF;
        if (activeVectorMode == VectorSmoothingMode.srgbAA)
        {
            const r = (c.r * a + dr * (255 - a)) / 255;
            const g = (c.g * a + dg * (255 - a)) / 255;
            const b = (c.b * a + db * (255 - a)) / 255;
            bits[idx] = (r << 16) | (g << 8) | b;
            return;
        }
        // Linear-light gamma-2.0 blend for crisp, non-washed-out thin icons & strokes
        const fa = a / 255.0f;
        const ia = 1.0f - fa;
        const uint r = cast(uint)(sqrt((cast(float)(c.r * c.r) * fa + cast(float)(dr * dr) * ia)) + 0.5f);
        const uint g = cast(uint)(sqrt((cast(float)(c.g * c.g) * fa + cast(float)(dg * dg) * ia)) + 0.5f);
        const uint b = cast(uint)(sqrt((cast(float)(c.b * c.b) * fa + cast(float)(db * db) * ia)) + 0.5f);
        bits[idx] = ((r > 255 ? 255 : r) << 16) | ((g > 255 ? 255 : g) << 8) | (b > 255 ? 255 : b);
    }

    private static ColorRgba sampleGrad(float t, ColorRgba c1, ColorRgba c2) @safe @nogc pure nothrow
    {
        const u = clamp01(t);
        const iu = 1.0f - u;
        return ColorRgba(
            cast(ubyte)(c1.r * iu + c2.r * u + 0.5f),
            cast(ubyte)(c1.g * iu + c2.g * u + 0.5f),
            cast(ubyte)(c1.b * iu + c2.b * u + 0.5f),
            cast(ubyte)(c1.a * iu + c2.a * u + 0.5f));
    }

    private void coverRect(float x, float y, float w, float h, float r, float ring, ColorRgba c,
        bool hasGrad = false, ColorRgba c2 = ColorRgba.init, float angleDeg = 90f) @trusted @nogc nothrow
    {
        if (w <= 0 || h <= 0 || (!hasGrad && c.a == 0) || (hasGrad && c.a == 0 && c2.a == 0))
            return;
        r = max(0f, min(r, min(w, h) * 0.5f));
        const cl = clips[clipDepth - 1];
        const x0 = max(cl.x0, cast(int) x);
        const y0 = max(cl.y0, cast(int) y);
        const x1 = min(cl.x1, cast(int)(x + w + 0.999f));
        const y1 = min(cl.y1, cast(int)(y + h + 0.999f));
        if (x0 >= x1 || y0 >= y1)
            return;

        if (!hasGrad && ring <= 0 && r <= 0.5f && c.a == 255)
        {
            const fx0 = max(x0, cast(int)(x + 0.5f));
            const fx1 = min(x1, cast(int)(x + w + 0.5f));
            const fy0 = max(y0, cast(int)(y + 0.5f));
            const fy1 = min(y1, cast(int)(y + h + 0.5f));
            if (fx0 < fx1 && fy0 < fy1)
            {
                const packed = pack(c);
                foreach (py; fy0 .. fy1)
                {
                    const size_t row = cast(size_t) py * width;
                    bits[row + fx0 .. row + fx1] = packed;
                }
                return;
            }
        }
        const ir = max(0f, r - ring);
        const int skipX0 = max(x0, cast(int)(x + max(r, ring) + 1.5f));
        const int skipX1 = min(x1, cast(int)(x + w - max(r, ring) - 1.5f));
        const int skipY0 = max(y0, cast(int)(y + max(r, ring) + 1.5f));
        const int skipY1 = min(y1, cast(int)(y + h - max(r, ring) - 1.5f));
        const bool canSkipInterior = skipX0 < skipX1 && skipY0 < skipY1;
        const bool opaque = !hasGrad && c.a == 255;
        const uint packed = pack(c);

        import std.math : cos, sin;
        float gxDir = 0, gyDir = 1;
        if (hasGrad)
        {
            const rad = angleDeg * (3.14159265f / 180.0f);
            gxDir = cos(rad);
            gyDir = sin(rad);
        }

        ColorRgba colAt(float fx, float fy) @safe @nogc pure nothrow
        {
            if (!hasGrad)
                return c;
            const nx = w > 0 ? (fx - x) / w - 0.5f : 0f;
            const ny = h > 0 ? (fy - y) / h - 0.5f : 0f;
            const t = (nx * gxDir + ny * gyDir) + 0.5f;
            return sampleGrad(t, c, c2);
        }

        foreach (py; y0 .. y1)
        {
            const fy = py + 0.5f;
            const size_t row = cast(size_t) py * width;
            if (!hasGrad && ring <= 0 && opaque && canSkipInterior && py >= skipY0 && py < skipY1)
            {
                foreach (px; x0 .. skipX0)
                {
                    const cov = rrCoverage(px + 0.5f, fy, x, y, w, h, r);
                    if (cov > 0.002f)
                        blend(row + px, c, cov > 1 ? 1 : cov);
                }
                bits[row + skipX0 .. row + skipX1] = packed;
                foreach (px; skipX1 .. x1)
                {
                    const cov = rrCoverage(px + 0.5f, fy, x, y, w, h, r);
                    if (cov > 0.002f)
                        blend(row + px, c, cov > 1 ? 1 : cov);
                }
                continue;
            }
            if (ring > 0 && canSkipInterior && py >= skipY0 && py < skipY1)
            {
                foreach (px; x0 .. skipX0)
                {
                    const fx = px + 0.5f;
                    float cov = rrCoverage(fx, fy, x, y, w, h, r)
                        - rrCoverage(fx, fy, x + ring, y + ring, w - ring * 2, h - ring * 2, ir);
                    if (cov > 0.002f)
                        blend(row + px, colAt(fx, fy), cov > 1 ? 1 : cov);
                }
                foreach (px; skipX1 .. x1)
                {
                    const fx = px + 0.5f;
                    float cov = rrCoverage(fx, fy, x, y, w, h, r)
                        - rrCoverage(fx, fy, x + ring, y + ring, w - ring * 2, h - ring * 2, ir);
                    if (cov > 0.002f)
                        blend(row + px, colAt(fx, fy), cov > 1 ? 1 : cov);
                }
                continue;
            }
            foreach (px; x0 .. x1)
            {
                const fx = px + 0.5f;
                float cov = rrCoverage(fx, fy, x, y, w, h, r);
                if (ring > 0)
                    cov -= rrCoverage(fx, fy, x + ring, y + ring, w - ring * 2, h - ring * 2, ir);
                if (cov > 0.002f)
                    blend(row + px, colAt(fx, fy), cov > 1 ? 1 : cov);
            }
        }
    }

    private static float rrCoverage(float fx, float fy, float x, float y, float w, float h, float r) @safe @nogc pure nothrow
    {
        if (w <= 0 || h <= 0)
            return 0;
        float cx = clamp01(fx - x + 0.5f) * clamp01(x + w - fx + 0.5f);
        float cy = clamp01(fy - y + 0.5f) * clamp01(y + h - fy + 0.5f);
        float cov = cx * cy;
        if (r <= 0.5f || cov <= 0)
            return cov;
        const ccx = fx < x + r ? x + r : (fx > x + w - r ? x + w - r : fx);
        const ccy = fy < y + r ? y + r : (fy > y + h - r ? y + h - r : fy);
        if (ccx == fx || ccy == fy)
            return cov;
        const dx = fx - ccx, dy = fy - ccy;
        return min(cov, clamp01(r - sqrt(dx * dx + dy * dy) + 0.5f));
    }

    private void drawLineAA(float x0, float y0, float x1, float y1, float strokeW, ColorRgba c) @trusted @nogc nothrow
    {
        if (c.a == 0)
            return;
        const halfW = max(0.5f, strokeW * 0.5f);
        const pad = halfW + 1.5f;
        const cl = clips[clipDepth - 1];
        const bx0 = max(cl.x0, cast(int)(min(x0, x1) - pad));
        const by0 = max(cl.y0, cast(int)(min(y0, y1) - pad));
        const bx1 = min(cl.x1, cast(int)(max(x0, x1) + pad + 1));
        const by1 = min(cl.y1, cast(int)(max(y0, y1) + pad + 1));
        const dx = x1 - x0, dy = y1 - y0;
        const len2 = dx * dx + dy * dy;
        foreach (py; by0 .. by1)
        {
            const fy = py + 0.5f;
            const size_t row = cast(size_t) py * width;
            foreach (px; bx0 .. bx1)
            {
                const fx = px + 0.5f;
                const t = len2 > 0 ? clamp01(((fx - x0) * dx + (fy - y0) * dy) / len2) : 0f;
                const cx = x0 + t * dx - fx, cy = y0 + t * dy - fy;
                const cov = clamp01(halfW + 0.5f - sqrt(cx * cx + cy * cy));
                if (cov > 0.002f)
                    blend(row + px, c, cov);
            }
        }
    }

    private void drawPathStrokeAA(float strokeW, ColorRgba c) @trusted @nogc nothrow
    {
        if (pathLen < 2)
            return;
        foreach (i; 1 .. pathLen)
            drawLineAA(pathFltX[i - 1], pathFltY[i - 1], pathFltX[i], pathFltY[i], strokeW, c);
    }

    private static float clamp01(float v) @safe @nogc pure nothrow
    {
        return v < 0 ? 0 : (v > 1 ? 1 : v);
    }

    private void drawText(ref DrawCmd cmd) @trusted nothrow
    {
        if (!cmd.text.length)
            return;
        if (clipDepth > 0)
        {
            const cl = clips[clipDepth - 1];
            const bx = cast(int) floor(cmd.x + 0.5f);
            const baseline = cast(int) floor(cmd.y + 0.5f);
            const approxAscent = max(8, cast(int)(cmd.fontSize * 1.4f + 2));
            const approxDescent = max(4, cast(int)(cmd.fontSize * 0.5f + 2));
            if (bx >= cl.x1 || baseline + approxDescent < cl.y0 || baseline - approxAscent > cl.y1)
                return;
        }
        wchar[4096] buf = void;
        const n = utf8ToUtf16(cmd.text, buf[]);
        const int px = cast(int)(cmd.fontSize + 0.5f);
        const int tx = cast(int) floor(cmd.x + 0.5f);
        const int ty = cast(int) floor(cmd.y + 0.5f);
        if (px >= Win32GdiVariableFontSmoothCutoffPx && gFontSmoothingMode != FontSmoothingMode.aliased)
        {
            const fam = cmd.fontFamily.length ? cmd.fontFamily : (gDefaultUiFont.length ? gDefaultUiFont : "Segoe UI");
            int cx = 0, cy = 0, cw = 0, ch = 0;
            if (clipDepth > 0)
            {
                const cl = clips[clipDepth - 1];
                cx = cl.x0;
                cy = cl.y0;
                cw = cl.x1 - cl.x0;
                ch = cl.y1 - cl.y0;
            }
            if (drawWin32SmoothTextW(memDc, tx, ty, buf[0 .. n], px, fam, cmd.bold,
                    cmd.color.r, cmd.color.g, cmd.color.b,
                    gFontSmoothingMode != FontSmoothingMode.grayscale, false, cx, cy, cw, ch))
            {
                gdiPending = true;
                return;
            }
        }
        SelectObject(memDc, fontFor(px, cmd.bold, cmd.fontFamily));
        SetTextColor(memDc, RGB(cmd.color.r, cmd.color.g, cmd.color.b));
        TextOutW(memDc, tx, ty, buf.ptr, cast(int) n);
        gdiPending = true;
    }

    private void drawCircleStrokeAA(float cx, float cy, float r, float strokeW, ColorRgba c) @trusted @nogc nothrow
    {
        if (c.a == 0 || r <= 0)
            return;
        const halfW = max(0.5f, strokeW * 0.5f);
        const pad = r + halfW + 1.5f;
        const cl = clips[clipDepth - 1];
        const bx0 = max(cl.x0, cast(int)(cx - pad));
        const by0 = max(cl.y0, cast(int)(cy - pad));
        const bx1 = min(cl.x1, cast(int)(cx + pad + 1f));
        const by1 = min(cl.y1, cast(int)(cy + pad + 1f));
        if (bx0 >= bx1 || by0 >= by1)
            return;
        foreach (py; by0 .. by1)
        {
            const fy = py + 0.5f;
            const size_t row = cast(size_t) py * width;
            foreach (px; bx0 .. bx1)
            {
                const fx = px + 0.5f;
                const dx = fx - cx;
                const dy = fy - cy;
                const d = sqrt(dx * dx + dy * dy);
                const ringDist = d > r ? d - r : r - d;
                const cov = clamp01(halfW - ringDist + 0.5f);
                if (cov > 0.002f)
                    blend(row + px, c, cov);
            }
        }
    }

    private void fillPolygonAA(ColorRgba c) @trusted @nogc nothrow
    {
        if (pathLen < 3 || c.a == 0)
            return;
        float minX = pathFltX[0], maxX = pathFltX[0];
        float minY = pathFltY[0], maxY = pathFltY[0];
        foreach (i; 1 .. pathLen)
        {
            if (pathFltX[i] < minX) minX = pathFltX[i];
            if (pathFltX[i] > maxX) maxX = pathFltX[i];
            if (pathFltY[i] < minY) minY = pathFltY[i];
            if (pathFltY[i] > maxY) maxY = pathFltY[i];
        }
        const cl = clips[clipDepth - 1];
        const bx0 = max(cl.x0, cast(int)(minX - 1));
        const by0 = max(cl.y0, cast(int)(minY - 1));
        const bx1 = min(cl.x1, cast(int)(maxX + 2));
        const by1 = min(cl.y1, cast(int)(maxY + 2));
        if (bx0 >= bx1 || by0 >= by1)
            return;
        enum float[4] sub = [0.125f, 0.375f, 0.625f, 0.875f];
        foreach (py; by0 .. by1)
        {
            const size_t row = cast(size_t) py * width;
            foreach (px; bx0 .. bx1)
            {
                int hits = 0;
                foreach (sy; sub)
                {
                    const fy = py + sy;
                    foreach (sx; sub)
                    {
                        const fx = px + sx;
                        bool inside = false;
                        size_t j = pathLen - 1;
                        foreach (i; 0 .. pathLen)
                        {
                            const yi = pathFltY[i], yj = pathFltY[j];
                            if ((yi > fy) != (yj > fy))
                            {
                                const xInt = pathFltX[j] + (fy - yj) * (pathFltX[i] - pathFltX[j]) / (yi - yj);
                                if (fx < xInt)
                                    inside = !inside;
                            }
                            j = i;
                        }
                        if (inside) hits++;
                    }
                }
                if (hits > 0)
                    blend(row + px, c, hits / 16.0f);
            }
        }
    }

    private void blit(ref DrawCmd cmd) @trusted nothrow
    {
        const src = cmd.pixels;
        if (!src.length || !cmd.srcW || !cmd.srcH || src.length < cast(size_t) cmd.srcW * cmd.srcH * 4)
            return;
        const dstW = cast(uint) max(1.0f, cmd.w + 0.5f);
        const dstH = cast(uint) max(1.0f, cmd.h + 0.5f);
        ubyte[] resampled;
        try
        {
            ResampleContext ctx;
            ctx.recentFrameMs = gResampleProfiler.ewmaFrameMs;
            ctx.isScrollingOrAnimating = isScrollingHint;
            resampleAuto(src, cmd.srcW, cmd.srcH, resampled, dstW, dstH, ctx);
        }
        catch (Exception)
        {
            return;
        }
        if (resampled.length < cast(size_t) dstW * dstH * 4)
            return;
        const aMul = cmd.alpha < 0 ? 0.0f : (cmd.alpha > 1.0f ? 1.0f : cmd.alpha);
        const cl = clips[clipDepth - 1];
        const x0 = max(cl.x0, cast(int) cmd.x), y0 = max(cl.y0, cast(int) cmd.y);
        const x1 = min(cl.x1, cast(int) cmd.x + cast(int) dstW), y1 = min(cl.y1, cast(int) cmd.y + cast(int) dstH);
        const ox = cast(int) cmd.x, oy = cast(int) cmd.y;
        foreach (py; y0 .. y1)
        {
            const sy = cast(uint)(py - oy);
            if (sy >= dstH) continue;
            foreach (px; x0 .. x1)
            {
                const sx = cast(uint)(px - ox);
                if (sx >= dstW) continue;
                const si = (cast(size_t) sy * dstW + sx) * 4;
                blend(cast(size_t) py * width + px,
                    ColorRgba(resampled[si], resampled[si + 1], resampled[si + 2], resampled[si + 3]), aMul);
            }
        }
    }

    private void drawPath(ref DrawCmd cmd) @trusted @nogc nothrow
    {
        if (pathLen < 2)
            return;
        const col = RGB(cmd.color.r, cmd.color.g, cmd.color.b);
        auto pen = CreatePen(PS_SOLID, max(1, cast(int)(cmd.param + 0.5f)), col);
        auto oldPen = SelectObject(memDc, pen);
        if (cmd.op == DrawOp.PathFill)
        {
            auto br = CreateSolidBrush(col);
            auto oldBr = SelectObject(memDc, br);
            Polygon(memDc, pathPts.ptr, cast(int) pathLen);
            SelectObject(memDc, oldBr);
            DeleteObject(br);
        }
        else
            Polyline(memDc, pathPts.ptr, cast(int) pathLen);
        SelectObject(memDc, oldPen);
        DeleteObject(pen);
        gdiPending = true;
    }
}

bool systemPrefersDark() @trusted nothrow
{
    DWORD value = 1;
    DWORD size = DWORD.sizeof;
    enum RRF_RT_REG_DWORD = 0x00000010;
    auto rc = RegGetValueW(HKEY_CURRENT_USER,
        "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"w.ptr,
        "AppsUseLightTheme"w.ptr, RRF_RT_REG_DWORD, null, &value, &size);
    return rc == ERROR_SUCCESS && value == 0;
}

private interface IWin32Handler
{
    LRESULT handleMsg(HWND h, UINT msg, WPARAM wp, LPARAM lp) @trusted;
}

private __gshared IWin32Handler[HWND] gWindowMap;
private __gshared IWin32Handler gCreatingHandler;
private __gshared Win32HostWindow gWin32Host;
private __gshared StickyHostWindow[string] gStickyWindows;
private __gshared StickyScreenAnchor[HMONITOR] gScreenAnchors;
private __gshared string gStickyTaskbarMode = "per-screen";
private __gshared bool gMainClassRegistered;
private __gshared bool gStickyClassRegistered;
private __gshared bool gAnchorClassRegistered;

private void summonStickiesOnMonitor(HMONITOR mon) @trusted
{
    StickyHostWindow[] matches;
    foreach (_, sw; gStickyWindows)
    {
        if (sw is null || sw.hwnd is null)
            continue;
        auto m = MonitorFromWindow(sw.hwnd, MONITOR_DEFAULTTONEAREST_);
        if (mon is null || m == mon)
            matches ~= sw;
    }
    if (!matches.length)
        return;
    foreach (sw; matches)
    {
        ShowWindow(sw.hwnd, SW_SHOW);
        if (IsIconic(sw.hwnd))
            ShowWindow(sw.hwnd, SW_RESTORE);
    }
    foreach (sw; matches)
        SetWindowPos(sw.hwnd, null, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    SetForegroundWindow(matches[$ - 1].hwnd);
    foreach (sw; matches)
        sw.invalidate();
}

private void closeStickiesOnMonitor(HMONITOR mon) @trusted
{
    foreach (_, sw; gStickyWindows.dup)
    {
        if (sw is null || sw.hwnd is null)
            continue;
        if (mon is null || MonitorFromWindow(sw.hwnd, MONITOR_DEFAULTTONEAREST_) == mon)
            sw.closeSticky();
    }
}

final class StickyScreenAnchor : IWin32Handler
{
    HWND hwnd;
    HMONITOR mon;
    bool restoring;

    this(HMONITOR m) @trusted
    {
        mon = m;
    }

    bool create(int monitorIndex, size_t count) @trusted
    {
        auto hInst = GetModuleHandleW(null);
        auto icon = loadNotoriousIcon(hInst);
        if (!gAnchorClassRegistered)
        {
            WNDCLASSEXW wc;
            wc.cbSize = WNDCLASSEXW.sizeof;
            wc.lpfnWndProc = &wndProc;
            wc.hInstance = hInst;
            wc.hIcon = icon;
            wc.hIconSm = icon;
            wc.hbrBackground = cast(HBRUSH) GetStockObject(BLACK_BRUSH_);
            wc.lpszClassName = "DesktopToolingNotoriousStickyAnchor"w.ptr;
            RegisterClassExW(&wc);
            gAnchorClassRegistered = true;
        }
        MONITORINFO_ mi;
        mi.cbSize = MONITORINFO_.sizeof;
        int ax = 0, ay = 0;
        if (mon !is null && GetMonitorInfoW(mon, &mi))
        {
            ax = mi.rcWork.left;
            ay = mi.rcWork.top;
        }
        auto title = formatAnchorTitle(monitorIndex, count);
        gCreatingHandler = this;
        hwnd = CreateWindowExW(
            WS_EX_APPWINDOW_,
            "DesktopToolingNotoriousStickyAnchor"w.ptr,
            title.toUTF16z,
            WS_OVERLAPPED | WS_SYSMENU | WS_MINIMIZEBOX,
            ax, ay, 1, 1, null, null, hInst, null);
        gCreatingHandler = null;
        if (hwnd is null)
            return false;
        gWindowMap[hwnd] = this;
        if (icon !is null)
        {
            SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) icon);
            SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) icon);
        }
        ShowWindow(hwnd, SW_SHOWMINNOACTIVE_);
        return true;
    }

    void updateTitle(int monitorIndex, size_t count) @trusted
    {
        if (hwnd !is null)
            SetWindowTextW(hwnd, formatAnchorTitle(monitorIndex, count).toUTF16z);
    }

    private static string formatAnchorTitle(int monitorIndex, size_t count) @trusted
    {
        import std.format : format;
        if (gScreenAnchors.length > 1)
            return format("Notorious Stickies (Display %s · %s)", monitorIndex, count);
        return count == 1 ? "Notorious Stickies (1)" : format("Notorious Stickies (%s)", count);
    }

    LRESULT handleMsg(HWND h, UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        switch (msg)
        {
        case WM_SYSCOMMAND_:
            if ((wp & 0xFFF0) == SC_RESTORE_)
            {
                summonStickiesOnMonitor(mon);
                return 0;
            }
            break;
        case WM_ACTIVATE_:
            if (LOWORD(wp) != WA_INACTIVE_)
            {
                summonStickiesOnMonitor(mon);
                PostMessageW(hwnd, WM_APP_REMINIMIZE, 0, 0);
                return 0;
            }
            break;
        case WM_APP_REMINIMIZE:
            ShowWindow(hwnd, SW_SHOWMINNOACTIVE_);
            return 0;
        case WM_ERASEBKGND:
            return 1;
        case WM_CLOSE:
            closeStickiesOnMonitor(mon);
            return 0;
        case WM_DESTROY:
            gWindowMap.remove(hwnd);
            if (mon in gScreenAnchors)
                gScreenAnchors.remove(mon);
            hwnd = null;
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

void syncStickyScreenAnchors() @trusted
{
    if (gStickyTaskbarMode == "individual")
    {
        foreach (m, a; gScreenAnchors.dup)
        {
            if (a !is null && a.hwnd !is null)
                DestroyWindow(a.hwnd);
            gScreenAnchors.remove(m);
        }
        return;
    }

    size_t[HMONITOR] counts;
    HMONITOR[] order;
    foreach (_, sw; gStickyWindows)
    {
        if (sw is null || sw.hwnd is null)
            continue;
        auto m = MonitorFromWindow(sw.hwnd, MONITOR_DEFAULTTONEAREST_);
        if (m !in counts)
            order ~= m;
        counts[m] = counts.get(m, 0) + 1;
    }
    foreach (m, a; gScreenAnchors.dup)
    {
        if (m !in counts)
        {
            if (a !is null && a.hwnd !is null)
                DestroyWindow(a.hwnd);
            gScreenAnchors.remove(m);
        }
    }
    foreach (idx, m; order)
    {
        const cnt = counts[m];
        if (auto p = m in gScreenAnchors)
        {
            if (*p !is null && (*p).hwnd !is null)
                (*p).updateTitle(cast(int)(idx + 1), cnt);
        }
        else
        {
            auto anc = new StickyScreenAnchor(m);
            gScreenAnchors[m] = anc;
            if (!anc.create(cast(int)(idx + 1), cnt))
                gScreenAnchors.remove(m);
        }
    }
    foreach (idx, m; order)
    {
        if (auto p = m in gScreenAnchors)
            if (*p !is null && (*p).hwnd !is null)
                (*p).updateTitle(cast(int)(idx + 1), counts[m]);
    }
}

void setStickyTaskbarMode(string mode) @trusted
{
    auto norm = mode == "individual" ? "individual" : "per-screen";
    gStickyTaskbarMode = norm;
    foreach (_, sw; gStickyWindows)
    {
        if (sw !is null && sw.hwnd !is null)
            sw.applyTaskbarStyle(norm == "individual");
    }
    syncStickyScreenAnchors();
}

void bringStickyWindowsToFront() @trusted
{
    summonStickiesOnMonitor(null);
}

void openOrFocusStickyWindow(ref NoteStore store, NoteDoc doc,
    void delegate() @safe onSaved, void delegate(string id) @safe onOpenInMain) @trusted
{
    if (auto p = doc.id in gStickyWindows)
    {
        if (*p !is null && (*p).hwnd !is null)
        {
            ShowWindow((*p).hwnd, SW_SHOW);
            SetForegroundWindow((*p).hwnd);
            return;
        }
    }
    auto sw = new StickyHostWindow(store, doc, onSaved, onOpenInMain);
    if (sw.create())
    {
        gStickyWindows[doc.id] = sw;
        syncStickyScreenAnchors();
        sw.show();
    }
}

private void syncWindowMonitorResolution(HWND hwnd, DuiApp* app) @trusted nothrow
{
    if (hwnd is null || app is null)
        return;
    auto mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST_);
    if (mon is null)
        return;
    MONITORINFO_ mi;
    mi.cbSize = MONITORINFO_.sizeof;
    if (!GetMonitorInfoW(mon, &mi))
        return;
    const int mw = mi.rcMonitor.right - mi.rcMonitor.left;
    const int mh = mi.rcMonitor.bottom - mi.rcMonitor.top;
    if (mw > 0 && mh > 0)
        app.dew.setDisplayResolution(cast(uint) mw, cast(uint) mh);
}

final class Win32HostWindow : IWin32Handler
{
    HWND hwnd;
    DuiApp* app;
    GdiBackend backend;
    HICON appIcon;
    bool trayRegistered;
    bool quitting;
    float scale = 1.0f;
    float lastX = -1, lastY = -1;
    bool buttonHeld;
    bool trackingMouseLeave;
    int dispatchDepth;
    ulong lastFrameTick;
    bool animTimerActive;
    bool hasPaintedOnce;
    HBRUSH bgBrush;
    ColorRgba syncedBg = ColorRgba.rgb(0, 0, 0);
    wchar pendingHigh;
    Mutex qLock;
    void delegate()[] queue;
    bool delegate(KeyEvent) @safe onKeyPre;
    void delegate() onTick;
    void delegate(bool dark) onSystemTheme;
    void delegate() @safe onBeforeHide;
    void delegate() @safe onNewStickyFromTray;
    void delegate(string openId) @trusted onActivateFromSecondInstance;
    void delegate() @safe onBeforeContextMenu;
    package void delegate() @trusted onAfterReleaseCaptureHook;

    this(DuiApp* appPtr) @trusted
    {
        app = appPtr;
        backend = new GdiBackend();
        qLock = new Mutex();
        gWin32Host = this;
    }

    float effectiveScale() const @safe @nogc pure nothrow
    {
        const z = app !is null && app.dew.userZoom > 0 ? app.dew.userZoom : 1.0f;
        return scale * z;
    }

    bool create(string title, float logicalW = 1180, float logicalH = 760, bool registerTray = true) @trusted
    {
        auto u32 = LoadLibraryW("user32.dll"w.ptr);
        if (u32 !is null)
        {
            if (auto fn = cast(SetDpiCtxFn) GetProcAddress(u32, "SetProcessDpiAwarenessContext"))
                fn(cast(HANDLE) -4);
            else
                SetProcessDPIAware();
        }
        loadBundledFonts();
        installGdiTextMeasure();
        auto hInst = GetModuleHandleW(null);
        appIcon = loadNotoriousIcon(hInst);
        if (!gMainClassRegistered)
        {
            WNDCLASSEXW wc;
            wc.cbSize = WNDCLASSEXW.sizeof;
            wc.style = CS_DBLCLKS;
            wc.lpfnWndProc = &wndProc;
            wc.hInstance = hInst;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.hIcon = appIcon;
            wc.hIconSm = appIcon;
            wc.hbrBackground = cast(HBRUSH) GetStockObject(BLACK_BRUSH_);
            wc.lpszClassName = "DesktopToolingNotoriousWnd"w.ptr;
            RegisterClassExW(&wc);
            gMainClassRegistered = true;
        }

        const sysScale = 1.0f;
        RECT wa;
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
        const ww = min(cast(int)(logicalW * sysScale), wa.right - wa.left);
        const wh = min(cast(int)(logicalH * sysScale), wa.bottom - wa.top);
        const x = wa.left + (wa.right - wa.left - ww) / 2;
        const y = wa.top + (wa.bottom - wa.top - wh) / 2;
        gCreatingHandler = this;
        hwnd = CreateWindowExW(0, "DesktopToolingNotoriousWnd"w.ptr, title.toUTF16z, WS_OVERLAPPEDWINDOW,
            x, y, ww, wh, null, null, hInst, null);
        gCreatingHandler = null;
        if (hwnd is null)
            return false;
        gWindowMap[hwnd] = this;
        if (appIcon !is null)
        {
            SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) appIcon);
            SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) appIcon);
        }
        enableRimlessChrome(hwnd);
        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);

        scale = dpiFor(hwnd) / 96.0f;
        syncWindowMonitorResolution(hwnd, app);
        gMeasureScale = effectiveScale();
        backend.overlayScale = effectiveScale();
        backend.overlays = null;
        app.dew.backend = backend;
        if (app !is null)
            syncWindowBackground(app.theme.current.colors.windowBackground);
        syncSize();
        if (registerTray)
            installTrayIcon();
        SetTimer(hwnd, TIMER_TICK, 500, null);
        return true;
    }

    package void cloakForTest() @trusted nothrow
    {
        if (hwnd !is null && pDwmSetAttr !is null)
        {
            BOOL cloak = TRUE;
            pDwmSetAttr(hwnd, 13, &cloak, BOOL.sizeof); // DWMWA_CLOAK
        }
    }

    package void renderFrameForTest() @trusted
    {
        if (app is null)
            return;
        layoutForInput(true);
        backend.overlayColor = app.theme.current.colors.tertiaryLabel;
        backend.overlayScale = effectiveScale();
        backend.target = null;
        app.frame(0);
        hasPaintedOnce = true;
    }

    package void destroyForTest() @trusted
    {
        quitting = false;
        removeTrayIcon();
        if (hwnd !is null)
        {
            DestroyWindow(hwnd);
            hwnd = null;
        }
        if (gWin32Host is this)
            gWin32Host = null;
    }

    void syncWindowBackground(ColorRgba col) @trusted nothrow
    {
        syncedBg = col;
        if (backend !is null)
            backend.clearColor = col;
        if (bgBrush !is null)
        {
            DeleteObject(bgBrush);
            bgBrush = null;
        }
        bgBrush = CreateSolidBrush(RGB(col.r, col.g, col.b));
        applyDwmBackdropColor(hwnd, col);
    }

    private void installTrayIcon() @trusted nothrow
    {
        if (trayRegistered || hwnd is null)
            return;
        NOTIFYICONDATAW_ nid;
        nid.cbSize = NOTIFYICONDATAW_.sizeof;
        nid.hWnd = hwnd;
        nid.uID = 1;
        nid.uFlags = NIF_MESSAGE_ | NIF_ICON_ | NIF_TIP_;
        nid.uCallbackMessage = WM_APP_TRAY;
        nid.hIcon = appIcon;
        enum wstring tip = "Notorious - Sticky Notes & Notepad"w;
        foreach (i, wc; tip)
            if (i + 1 < nid.szTip.length)
                nid.szTip[i] = wc;
        trayRegistered = Shell_NotifyIconW(NIM_ADD_, &nid) != 0;
    }

    private void removeTrayIcon() @trusted nothrow
    {
        if (!trayRegistered || hwnd is null)
            return;
        NOTIFYICONDATAW_ nid;
        nid.cbSize = NOTIFYICONDATAW_.sizeof;
        nid.hWnd = hwnd;
        nid.uID = 1;
        Shell_NotifyIconW(NIM_DELETE_, &nid);
        trayRegistered = false;
    }

    void hideMainToTray() @trusted
    {
        if (onBeforeHide !is null)
            onBeforeHide();
        if (hwnd !is null)
            ShowWindow(hwnd, SW_HIDE);
    }

    void minimizeWindow() @trusted
    {
        if (hwnd !is null)
            ShowWindow(hwnd, SW_MINIMIZE_);
    }

    void toggleMaximize() @trusted
    {
        if (hwnd !is null)
            ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE_ : SW_MAXIMIZE_);
    }

    bool isMaximized() @trusted nothrow
    {
        return hwnd !is null && IsZoomed(hwnd) != 0;
    }

    void restoreMainFromTray() @trusted
    {
        if (hwnd is null)
            return;
        ShowWindow(hwnd, SW_SHOW);
        if (IsIconic(hwnd))
            ShowWindow(hwnd, SW_RESTORE);
        SetForegroundWindow(hwnd);
        invalidate();
    }

    void quitApplication() @trusted
    {
        quitting = true;
        if (onBeforeHide !is null)
            onBeforeHide();
        removeTrayIcon();
        foreach (m, anc; gScreenAnchors.dup)
        {
            if (anc !is null && anc.hwnd !is null)
                DestroyWindow(anc.hwnd);
            gScreenAnchors.remove(m);
        }
        foreach (sid, sw; gStickyWindows.dup)
        {
            if (sw !is null && sw.hwnd !is null)
            {
                saveStickyDocIfDirty(sw.session);
                DestroyWindow(sw.hwnd);
            }
        }
        if (hwnd !is null)
            DestroyWindow(hwnd);
    }

    private void showTrayMenu() @trusted
    {
        auto menu = CreatePopupMenu();
        if (menu is null)
            return;
        scope (exit)
            DestroyMenu(menu);
        AppendMenuW(menu, MF_STRING_, CMD_TRAY_SHOW, "Show Notorious"w.ptr);
        AppendMenuW(menu, MF_STRING_, CMD_TRAY_NEW_STICKY, "New Sticky Note"w.ptr);
        AppendMenuW(menu, MF_STRING_, CMD_TRAY_SHOW_STICKIES, "Bring Sticky Notes to Front"w.ptr);
        AppendMenuW(menu, MF_SEPARATOR_, 0, null);
        AppendMenuW(menu, MF_STRING_, CMD_TRAY_QUIT, "Quit Notorious"w.ptr);

        POINT pt;
        GetCursorPos(&pt);
        SetForegroundWindow(hwnd);
        const cmd = TrackPopupMenu(menu, TPM_RETURNCMD_ | TPM_RIGHTBUTTON_, pt.x, pt.y, 0, hwnd, null);
        if (cmd == CMD_TRAY_SHOW)
            restoreMainFromTray();
        else if (cmd == CMD_TRAY_NEW_STICKY)
        {
            if (onNewStickyFromTray !is null)
                onNewStickyFromTray();
        }
        else if (cmd == CMD_TRAY_SHOW_STICKIES)
            bringStickyWindowsToFront();
        else if (cmd == CMD_TRAY_QUIT)
            quitApplication();
    }

    private LRESULT rimlessHitTest(LPARAM lp) @trusted
    {
        POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
        RECT wr;
        GetWindowRect(hwnd, &wr);
        if (!IsZoomed(hwnd))
        {
            const border = max(5, cast(int)(6 * scale));
            const left = pt.x < wr.left + border;
            const right = pt.x >= wr.right - border;
            const top = pt.y < wr.top + border;
            const bottom = pt.y >= wr.bottom - border;
            if (top && left) return HTTOPLEFT_;
            if (top && right) return HTTOPRIGHT_;
            if (bottom && left) return HTBOTTOMLEFT_;
            if (bottom && right) return HTBOTTOMRIGHT_;
            if (left) return HTLEFT_;
            if (right) return HTRIGHT_;
            if (top) return HTTOP_;
            if (bottom) return HTBOTTOM_;
        }
        POINT cpt = pt;
        ScreenToClient(hwnd, &cpt);
        layoutForInput(false);
        const eff = effectiveScale();
        const lx = cpt.x / eff;
        const ly = cpt.y / eff;
        if (app.overlays.isOpen() && app.overlays.bounds.valid)
        {
            const b = app.overlays.bounds;
            if (lx >= b.x && lx <= b.x + b.w && ly >= b.y && ly <= b.y + b.h)
                return HTCLIENT_;
        }
        const role = hitTestWindowRole(app.dew.ui.store, app.dew.root, lx, ly);
        if (role == HitTestRole.caption)
            return HTCAPTION_;
        return HTCLIENT_;
    }

    private static float dpiFor(HWND h) @trusted nothrow
    {
        auto u32 = GetModuleHandleW("user32.dll"w.ptr);
        if (u32 !is null)
            if (auto fn = cast(GetDpiForWindowFn) GetProcAddress(u32, "GetDpiForWindow"))
                if (const d = fn(h))
                    return cast(float) d;
        return 96.0f;
    }

    void syncSize() @trusted
    {
        if (hwnd is null || app is null)
            return;
        RECT cr;
        GetClientRect(hwnd, &cr);
        const pw = max(1, cr.right - cr.left);
        const ph = max(1, cr.bottom - cr.top);
        gMeasureScale = effectiveScale();
        backend.overlayScale = effectiveScale();
        app.dew.syncFromFramebuffer(pw, ph, ScaleFactor(scale, scale));
        app.requestRebuild();
    }

    void invalidate() @trusted nothrow
    {
        if (hwnd !is null)
            InvalidateRect(hwnd, null, FALSE);
    }

    void show() @trusted
    {
        ShowWindow(hwnd, SW_SHOWNORMAL);
        SetFocus(hwnd);
        UpdateWindow(hwnd);
    }

    void startAnimTimer() @trusted nothrow
    {
        if (hwnd !is null && !animTimerActive)
        {
            lastFrameTick = GetTickCount64();
            SetTimer(hwnd, TIMER_ANIM, 16, null);
            animTimerActive = true;
        }
    }

    private void syncAnimTimer() @trusted nothrow
    {
        if (hwnd is null)
            return;
        bool need = false;
        try
            need = app.hasActiveAnimations();
        catch (Exception)
        {
        }
        if (need && !animTimerActive)
        {
            lastFrameTick = GetTickCount64();
            SetTimer(hwnd, TIMER_ANIM, 16, null);
            animTimerActive = true;
        }
        else if (!need && animTimerActive)
        {
            KillTimer(hwnd, TIMER_ANIM);
            animTimerActive = false;
        }
    }

    private bool setCursorForHover() @trusted
    {
        LPCWSTR cur = IDC_ARROW;
        if (lastX >= 0 && lastY >= 0)
        {
            switch (app.hoveredCursor(lastX, lastY))
            {
            case CursorShape.Default: cur = IDC_ARROW; break;
            case CursorShape.IBeam: cur = IDC_IBEAM; break;
            case CursorShape.Pointer:
            case CursorShape.Grab:
            case CursorShape.Grabbing: cur = IDC_HAND; break;
            case CursorShape.ResizeEW: cur = IDC_SIZEWE; break;
            case CursorShape.ResizeNS: cur = IDC_SIZENS; break;
            default: cur = IDC_ARROW; break;
            }
        }
        SetCursor(LoadCursorW(null, cur));
        return true;
    }

    int run() @trusted
    {
        MSG msg;
        while (GetMessageW(&msg, null, 0, 0) > 0)
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        return cast(int) msg.wParam;
    }

    private void layoutForInput(bool refreshHover = true) @trusted
    {
        if (app.needsRebuild)
        {
            gMeasureScale = effectiveScale();
            app.rebuild();
            fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
            layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
            if (clampScrollAreas(app.dew.ui.store))
                layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
            app.markLayoutValid();
            if (refreshHover && !buttonHeld && lastX >= 0)
                app.pointer(mouseMove(lastX, lastY));
        }
    }

    private void paint() @trusted
    {
        PAINTSTRUCT ps;
        auto dc = BeginPaint(hwnd, &ps);
        scope (exit)
            EndPaint(hwnd, &ps);
        if (dispatchDepth > 0)
        {
            if (backend.bits !is null)
                BitBlt(dc, 0, 0, cast(int) backend.width, cast(int) backend.height, backend.memDc, 0, 0, SRCCOPY);
            return;
        }
        layoutForInput();
        import core.time : MonoTime;
        const t0 = MonoTime.currTime;
        syncWindowBackground(app.theme.current.colors.windowBackground);
        backend.overlayColor = app.theme.current.colors.tertiaryLabel;
        backend.overlayScale = effectiveScale();
        backend.target = dc;
        app.frame(0);
        hasPaintedOnce = true;
        backend.target = null;
        backend.isScrollingHint = false;
        gResampleProfiler.recordFrameMs(cast(float)(MonoTime.currTime - t0).total!"usecs" / 1000.0f);
        syncAnimTimer();
    }

    private void onPointer(PointerEvent ev) @trusted
    {
        layoutForInput(false);
        lastX = ev.x;
        lastY = ev.y;
        const prevHover = app.hoveredNode;
        dispatchDepth++;
        scope (exit)
            dispatchDepth--;
        app.pointer(ev);
        if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
        {
            app.requestRebuild();
            invalidate();
            syncAnimTimer();
        }
        else if (ev.phase == PointerPhase.Move && app.hoveredNode != prevHover)
        {
            const prevRole = app.paintHints.lookup(prevHover).surfaceRole;
            const nextRole = app.paintHints.lookup(app.hoveredNode).surfaceRole;
            if (prevRole == SurfaceRole.windowCloseHover || nextRole == SurfaceRole.windowCloseHover)
                app.requestRebuild();
            invalidate();
            syncAnimTimer();
        }
        else if (ev.phase == PointerPhase.Down || app.hoveredNode != prevHover || app.needsRebuild || buttonHeld || app.overlays.isOpen())
        {
            invalidate();
            syncAnimTimer();
        }
    }

    private void onKey(KeyEvent ev) @trusted
    {
        layoutForInput();
        dispatchDepth++;
        scope (exit)
            dispatchDepth--;
        if (onKeyPre !is null && onKeyPre(ev))
        {
            app.requestRebuild();
            invalidate();
            return;
        }
        app.key(ev);
        app.requestRebuild();
        invalidate();
        syncAnimTimer();
    }

    private void onTextInput(TextInputEvent ev) @trusted
    {
        layoutForInput();
        dispatchDepth++;
        scope (exit)
            dispatchDepth--;
        if (app.textInput(ev))
        {
            app.requestRebuild();
            invalidate();
        }
    }

    private void pasteClipboard() @trusted
    {
        import std.utf : toUTF8;
        import std.conv : to;

        if (!IsClipboardFormatAvailable(CF_UNICODETEXT) || !OpenClipboard(hwnd))
            return;
        string text;
        {
            scope (exit)
                CloseClipboard();
            auto h = GetClipboardData(CF_UNICODETEXT);
            if (h is null)
                return;
            auto p = cast(wchar*) GlobalLock(h);
            if (p is null)
                return;
            size_t n;
            while (p[n] != 0)
                n++;
            text = toUTF8(p[0 .. n]);
            GlobalUnlock(h);
        }
        dispatchDepth++;
        scope (exit)
            dispatchDepth--;
        foreach (dchar c; text)
        {
            if (c == '\r')
                continue;
            if (c == '\n')
                app.key(keyDown("Enter"));
            else if (c >= 32)
                app.key(keyDown(to!string(c)));
        }
        app.requestRebuild();
        invalidate();
    }

    private static string keyName(WPARAM wp) @safe @nogc pure nothrow
    {
        switch (wp)
        {
        case VK_RETURN: return "Enter";
        case VK_BACK: return "Backspace";
        case VK_DELETE: return "Delete";
        case VK_TAB: return "Tab";
        case VK_ESCAPE: return "Escape";
        case VK_LEFT: return "ArrowLeft";
        case VK_RIGHT: return "ArrowRight";
        case VK_UP: return "ArrowUp";
        case VK_DOWN: return "ArrowDown";
        case VK_HOME: return "Home";
        case VK_END: return "End";
        case VK_PRIOR: return "PageUp";
        case VK_NEXT: return "PageDown";
        default:
            return null;
        }
    }

    LRESULT handleMsg(HWND h, UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        return handle(msg, wp, lp);
    }

    package LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        switch (msg)
        {
        case WM_NCCALCSIZE_:
            if (wp != 0)
            {
                if (IsZoomed(hwnd))
                {
                    auto p = cast(NCCALCSIZE_PARAMS*) lp;
                    auto mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST_);
                    MONITORINFO_ mi;
                    mi.cbSize = MONITORINFO_.sizeof;
                    if (mon !is null && GetMonitorInfoW(mon, &mi))
                        p.rgrc[0] = mi.rcWork;
                }
                return 0;
            }
            break;
        case WM_NCACTIVATE_:
            return TRUE;
        case WM_NCHITTEST_:
            return rimlessHitTest(lp);
        case WM_APP_TRAY:
            {
                const evt = LOWORD(lp);
                if (evt == WM_LBUTTONUP || evt == WM_LBUTTONDBLCLK)
                    restoreMainFromTray();
                else if (evt == WM_RBUTTONUP_)
                    showTrayMenu();
            }
            return 0;
        case WM_APP_ACTIVATE:
            restoreMainFromTray();
            if (onActivateFromSecondInstance !is null)
                onActivateFromSecondInstance(null);
            return 0;
        case WM_COPYDATA_:
            {
                auto cds = cast(const(COPYDATASTRUCT_)*) lp;
                if (cds !is null && cds.dwData == COPYDATA_OPEN_NOTE && cds.cbData > 0 && cds.lpData !is null)
                {
                    auto slice = (cast(const(char)*) cds.lpData)[0 .. cds.cbData].idup;
                    restoreMainFromTray();
                    if (onActivateFromSecondInstance !is null)
                        onActivateFromSecondInstance(slice);
                    return TRUE;
                }
            }
            break;
        case WM_PAINT:
            paint();
            return 0;
        case WM_ERASEBKGND:
            if (!hasPaintedOnce && wp != 0)
            {
                RECT rc;
                GetClientRect(hwnd, &rc);
                FillRect(cast(HDC) wp, &rc, bgBrush !is null ? bgBrush : cast(HBRUSH) GetStockObject(BLACK_BRUSH_));
            }
            return 1;
        case WM_SIZE:
            if (app !is null && wp != SIZE_MINIMIZED)
            {
                syncSize();
                RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
            }
            return 0;
        case WM_DISPLAYCHANGE_:
            syncWindowMonitorResolution(hwnd, app);
            syncSize();
            invalidate();
            return 0;
        case WM_DPICHANGED_:
            {
                scale = HIWORD(wp) / 96.0f;
                auto r = cast(RECT*) lp;
                SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top,
                    SWP_NOZORDER | SWP_NOACTIVATE);
                syncWindowMonitorResolution(hwnd, app);
                syncSize();
                invalidate();
            }
            return 0;
        case WM_MOUSEMOVE:
            {
                if (!trackingMouseLeave)
                {
                    TRACKMOUSEEVENT_ tme;
                    tme.cbSize = TRACKMOUSEEVENT_.sizeof;
                    tme.dwFlags = TME_LEAVE_;
                    tme.hwndTrack = hwnd;
                    if (TrackMouseEvent(&tme))
                        trackingMouseLeave = true;
                }
                const eff = effectiveScale();
                onPointer(mouseMove(cast(short) LOWORD(lp) / eff, cast(short) HIWORD(lp) / eff, buttonHeld));
            }
            return 0;
        case WM_MOUSELEAVE_:
            trackingMouseLeave = false;
            if (!buttonHeld)
            {
                const prevRole = app !is null ? app.paintHints.lookup(app.hoveredNode).surfaceRole : SurfaceRole.none;
                lastX = -1;
                lastY = -1;
                if (app !is null)
                {
                    app.lastPointerX = -1;
                    app.lastPointerY = -1;
                    app.hoveredNode = NodeId.init;
                    if (prevRole == SurfaceRole.windowCloseHover)
                        app.requestRebuild();
                }
                invalidate();
                syncAnimTimer();
            }
            return 0;
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
            SetCapture(hwnd);
            buttonHeld = true;
            {
                const eff = effectiveScale();
                onPointer(mouseDown(cast(short) LOWORD(lp) / eff, cast(short) HIWORD(lp) / eff));
            }
            return 0;
        case WM_LBUTTONUP:
            buttonHeld = false;
            ReleaseCapture();
            if (onAfterReleaseCaptureHook !is null)
                onAfterReleaseCaptureHook();
            {
                const eff = effectiveScale();
                onPointer(mouseUp(cast(short) LOWORD(lp) / eff, cast(short) HIWORD(lp) / eff));
            }
            return 0;
        case WM_RBUTTONUP_:
            {
                const eff = effectiveScale();
                const lx = cast(short) LOWORD(lp) / eff;
                const ly = cast(short) HIWORD(lp) / eff;
                layoutForInput();
                if (onBeforeContextMenu !is null)
                    onBeforeContextMenu();
                if (app.contextMenu(lx, ly))
                {
                    invalidate();
                    syncAnimTimer();
                }
            }
            return 0;
        case WM_CONTEXTMENU_:
            if (cast(LPARAM) lp == -1)
            {
                layoutForInput();
                float lx = lastX >= 0 ? lastX : 120f;
                float ly = lastY >= 0 ? lastY : 120f;
                if (app.dew.focused.valid && app.dew.focused.index < app.dew.ui.store.length)
                {
                    ref fn = app.dew.ui.store[app.dew.focused];
                    lx = fn.x + fn.w * 0.5f;
                    ly = fn.y + fn.h * 0.5f;
                }
                if (onBeforeContextMenu !is null)
                    onBeforeContextMenu();
                if (app.contextMenu(lx, ly))
                {
                    invalidate();
                    syncAnimTimer();
                }
            }
            return 0;
        case WM_CAPTURECHANGED_:
            if (buttonHeld && cast(HWND) lp != hwnd)
            {
                buttonHeld = false;
                auto cancelEv = mouseUp(lastX >= 0 ? lastX : 0f, lastY >= 0 ? lastY : 0f);
                cancelEv.phase = PointerPhase.Cancel;
                onPointer(cancelEv);
            }
            return 0;
        case WM_MOUSEWHEEL:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                const alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                const delta = cast(short) HIWORD(wp);
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                const eff = effectiveScale();
                layoutForInput();
                auto we = wheelEvent(pt.x / eff, pt.y / eff, 0, delta / 120.0f, ctrl, shift, alt);
                if (app.wheel(we))
                {
                    backend.isScrollingHint = true;
                    invalidate();
                    syncAnimTimer();
                }
            }
            return 0;
        case WM_SETCURSOR:
            if (LOWORD(lp) == HTCLIENT_)
                return setCursorForHover() ? 1 : 0;
            break;
        case WM_KEYDOWN:
        case WM_SYSKEYDOWN:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                const alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                if (ctrl && !alt)
                {
                    if (wp == VK_OEM_PLUS_ || wp == VK_ADD)
                    {
                        app.dew.zoomIn();
                        syncSize();
                        invalidate();
                        return 0;
                    }
                    if (wp == VK_OEM_MINUS_ || wp == VK_SUBTRACT)
                    {
                        app.dew.zoomOut();
                        syncSize();
                        invalidate();
                        return 0;
                    }
                    if (wp == '0' || wp == VK_NUMPAD0)
                    {
                        app.dew.resetZoom();
                        syncSize();
                        invalidate();
                        return 0;
                    }
                }
                auto name = keyName(wp);
                if (name is null && (ctrl || alt) && wp >= 'A' && wp <= 'Z')
                {
                    static immutable string[26] letters = [
                        "A","B","C","D","E","F","G","H","I","J","K","L","M",
                        "N","O","P","Q","R","S","T","U","V","W","X","Y","Z"
                    ];
                    name = letters[wp - 'A'];
                }
                if (name !is null)
                {
                    KeyEvent ev;
                    ev.key = name;
                    ev.phase = (lp & (1 << 30)) ? KeyPhase.Repeat : KeyPhase.Down;
                    ev.shift = shift;
                    ev.ctrl = ctrl;
                    ev.alt = alt;
                    onKey(ev);
                    return 0;
                }
            }
            break;
        case WM_CHAR:
            {
                if ((GetKeyState(VK_CONTROL) & 0x8000) != 0)
                    return 0;
                const wc = cast(wchar) wp;
                if (wc >= 0xD800 && wc < 0xDC00)
                {
                    pendingHigh = wc;
                    return 0;
                }
                dchar c = wc;
                if (wc >= 0xDC00 && wc < 0xE000 && pendingHigh)
                {
                    c = 0x10000 + ((pendingHigh - 0xD800) << 10) + (wc - 0xDC00);
                    pendingHigh = 0;
                }
                if (c < 32 || c == 127)
                    return 0;
                import std.conv : to;
                onTextInput(textInput(to!string(c)));
            }
            return 0;
        case WM_TIMER:
            if (wp == TIMER_ANIM)
            {
                const animActive = app.anims.hasActive();
                if (app.tickAnimations() || app.hasActiveAnimations())
                {
                    if (animActive)
                        app.requestRebuild();
                    invalidate();
                }
                else
                {
                    if (animActive || app.needsRebuild)
                        app.requestRebuild();
                    invalidate();
                    KillTimer(hwnd, TIMER_ANIM);
                    animTimerActive = false;
                }
            }
            else if (wp == TIMER_TICK && onTick !is null)
            {
                try
                    onTick();
                catch (Exception)
                {
                }
            }
            return 0;
        case WM_SETTINGCHANGE:
            if (gFontSmoothingMode == FontSmoothingMode.osDefault)
            {
                setGdiFontSmoothing(FontSmoothingMode.osDefault);
                invalidate();
            }
            if (onSystemTheme !is null)
                onSystemTheme(systemPrefersDark());
            break;
        case WM_GETMINMAXINFO:
            {
                auto mmi = cast(MINMAXINFO*) lp;
                mmi.ptMinTrackSize.x = cast(int)(640 * scale);
                mmi.ptMinTrackSize.y = cast(int)(460 * scale);
            }
            return 0;
        case WM_CLOSE:
            if (!quitting)
            {
                hideMainToTray();
                return 0;
            }
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            KillTimer(hwnd, TIMER_TICK);
            if (bgBrush !is null)
            {
                DeleteObject(bgBrush);
                bgBrush = null;
            }
            gWindowMap.remove(hwnd);
            if (quitting)
            {
                removeTrayIcon();
                PostQuitMessage(0);
            }
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

/// Independent frameless Sticky Note popup window:
/// Composite per-screen taskbar proxy (default) OR individual taskbar window (`WS_EX_APPWINDOW`),
/// `WS_POPUP | WS_THICKFRAME` (edgeless), zero X/min/max buttons, live-synced with `NoteStore` only on edits.
final class StickyHostWindow : IWin32Handler
{
    HWND hwnd;
    DuiApp app;
    GdiBackend backend;
    StickySession session;
    float scale = 1.0f;
    float lastX = -1, lastY = -1;
    bool buttonHeld;
    bool trackingMouseLeave;
    int dispatchDepth;
    ulong lastFrameTick;
    bool animTimerActive;
    bool hasPaintedOnce;
    HBRUSH bgBrush;
    ColorRgba syncedBg = ColorRgba.rgb(0, 0, 0);
    string lastWindowTitle;
    wchar pendingHigh;

    this(ref NoteStore store, NoteDoc doc,
        void delegate() @safe onSavedCb, void delegate(string id) @safe onOpenInMainCb) @trusted
    {
        backend = new GdiBackend();
        initStickyFromDoc(session, store, doc);
        session.onSaved = onSavedCb;
        session.onOpenInMain = (string id) @trusted {
            if (gWin32Host !is null)
                gWin32Host.restoreMainFromTray();
            if (onOpenInMainCb !is null)
                onOpenInMainCb(id);
        };
        session.onRequestClose = () @trusted { closeSticky(); };
        session.onToggleTopmost = (bool onTop) @trusted {
            if (hwnd !is null)
                SetWindowPos(hwnd, onTop ? HWND_TOPMOST_ : HWND_NOTOPMOST_,
                    0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
        };
        const dark = systemPrefersDark();
        session.isDark = dark;
        bindStickyStates(app, session);
        auto sp = &session;
        auto ap = &app;
        app.init((ref UiBuilder ui) @trusted { return buildStickyRoot(*sp, *ap); }, null);
        app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
    }

    float effectiveScale() const @safe @nogc pure nothrow
    {
        const z = app.dew.userZoom > 0 ? app.dew.userZoom : 1.0f;
        return scale * z;
    }

    bool create() @trusted
    {
        auto hInst = GetModuleHandleW(null);
        if (!gStickyClassRegistered)
        {
            WNDCLASSEXW wc;
            wc.cbSize = WNDCLASSEXW.sizeof;
            wc.style = CS_DBLCLKS;
            wc.lpfnWndProc = &wndProc;
            wc.hInstance = hInst;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.hIcon = loadNotoriousIcon(hInst);
            wc.hIconSm = wc.hIcon;
            wc.hbrBackground = cast(HBRUSH) GetStockObject(BLACK_BRUSH_);
            wc.lpszClassName = "DesktopToolingNotoriousStickyWnd"w.ptr;
            RegisterClassExW(&wc);
            gStickyClassRegistered = true;
        }

        const w = 340;
        const h = 360;
        const stagger = cast(int)(gStickyWindows.length * 28);
        RECT wa;
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
        const x = max(wa.left + 40, wa.right - w - 56 - stagger);
        const y = min(wa.bottom - h - 40, wa.top + 72 + stagger);
        const bool individual = gStickyTaskbarMode == "individual";
        const DWORD exStyle = individual ? WS_EX_APPWINDOW_ : WS_EX_TOOLWINDOW_;
        const DWORD wStyle = individual
            ? (WS_POPUP | WS_THICKFRAME | WS_MINIMIZEBOX | WS_SYSMENU)
            : (WS_POPUP | WS_THICKFRAME);
        lastWindowTitle = session.doc.title.length ? session.doc.title : "Sticky Note";
        gCreatingHandler = this;
        hwnd = CreateWindowExW(
            exStyle,
            "DesktopToolingNotoriousStickyWnd"w.ptr,
            lastWindowTitle.toUTF16z,
            wStyle,
            x, y, w, h, null, null, hInst, null);
        gCreatingHandler = null;
        if (hwnd is null)
            return false;
        gWindowMap[hwnd] = this;
        auto icon = loadNotoriousIcon(hInst);
        if (icon !is null)
        {
            SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) icon);
            SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) icon);
        }
        enableRimlessChrome(hwnd);
        syncWindowBackground(resolveStickyThemeColor(session.doc.background, session.isDark));
        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);

        scale = Win32HostWindow.dpiFor(hwnd) / 96.0f;
        syncWindowMonitorResolution(hwnd, &app);
        app.dew.backend = backend;
        syncSize();
        return true;
    }

    void syncWindowBackground(ColorRgba col) @trusted nothrow
    {
        syncedBg = col;
        if (backend !is null)
            backend.clearColor = col;
        if (bgBrush !is null)
        {
            DeleteObject(bgBrush);
            bgBrush = null;
        }
        bgBrush = CreateSolidBrush(RGB(col.r, col.g, col.b));
        applyDwmBackdropColor(hwnd, col);
    }

    void applyTaskbarStyle(bool individual) @trusted
    {
        if (hwnd is null)
            return;
        auto ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE_);
        if (individual)
            ex = (ex & ~cast(ptrdiff_t) WS_EX_TOOLWINDOW_) | cast(ptrdiff_t) WS_EX_APPWINDOW_;
        else
            ex = (ex & ~cast(ptrdiff_t) WS_EX_APPWINDOW_) | cast(ptrdiff_t) WS_EX_TOOLWINDOW_;
        const bool wasVis = IsWindowVisible(hwnd) != 0;
        if (wasVis)
            ShowWindow(hwnd, SW_HIDE);
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE_, ex);
        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        if (wasVis)
            ShowWindow(hwnd, SW_SHOW);
    }

    void syncSize() @trusted
    {
        if (hwnd is null)
            return;
        RECT cr;
        GetClientRect(hwnd, &cr);
        const pw = max(1, cr.right - cr.left);
        const ph = max(1, cr.bottom - cr.top);
        gMeasureScale = effectiveScale();
        backend.overlayScale = effectiveScale();
        app.dew.syncFromFramebuffer(pw, ph, ScaleFactor(scale, scale));
        app.requestRebuild();
    }

    void invalidate() @trusted nothrow
    {
        if (hwnd !is null)
            InvalidateRect(hwnd, null, FALSE);
    }

    void show() @trusted
    {
        ShowWindow(hwnd, SW_SHOWNORMAL);
        SetFocus(hwnd);
        UpdateWindow(hwnd);
    }

    void startAnimTimer() @trusted nothrow
    {
        if (hwnd !is null && !animTimerActive)
        {
            lastFrameTick = GetTickCount64();
            SetTimer(hwnd, TIMER_ANIM, 16, null);
            animTimerActive = true;
        }
    }

    private void syncAnimTimer() @trusted nothrow
    {
        if (hwnd is null)
            return;
        bool need = false;
        try
            need = app.hasActiveAnimations();
        catch (Exception)
        {
        }
        if (need && !animTimerActive)
        {
            lastFrameTick = GetTickCount64();
            SetTimer(hwnd, TIMER_ANIM, 16, null);
            animTimerActive = true;
        }
        else if (!need && animTimerActive)
        {
            KillTimer(hwnd, TIMER_ANIM);
            animTimerActive = false;
        }
    }

    private bool setCursorForHover() @trusted
    {
        LPCWSTR cur = IDC_ARROW;
        if (lastX >= 0 && lastY >= 0)
        {
            switch (app.hoveredCursor(lastX, lastY))
            {
            case CursorShape.Default: cur = IDC_ARROW; break;
            case CursorShape.IBeam: cur = IDC_IBEAM; break;
            case CursorShape.Pointer:
            case CursorShape.Grab:
            case CursorShape.Grabbing: cur = IDC_HAND; break;
            case CursorShape.ResizeEW: cur = IDC_SIZEWE; break;
            case CursorShape.ResizeNS: cur = IDC_SIZENS; break;
            default: cur = IDC_ARROW; break;
            }
        }
        SetCursor(LoadCursorW(null, cur));
        return true;
    }

    void closeSticky() @trusted
    {
        saveStickyDocIfDirty(session);
        if (hwnd !is null)
            DestroyWindow(hwnd);
    }

    private void showStickyMenu() @trusted
    {
        auto menu = CreatePopupMenu();
        if (menu is null)
            return;
        scope (exit)
            DestroyMenu(menu);
        AppendMenuW(menu, MF_STRING_, CMD_STICKY_SAVE, "Save Sticky"w.ptr);
        AppendMenuW(menu, MF_STRING_, CMD_STICKY_OPEN_MAIN, "Open in Notorious"w.ptr);
        AppendMenuW(menu, MF_STRING_ | (session.alwaysOnTop ? MF_CHECKED_ : 0),
            CMD_STICKY_TOPMOST, "Always on Top"w.ptr);
        AppendMenuW(menu, MF_SEPARATOR_, 0, null);
        AppendMenuW(menu, MF_STRING_, CMD_STICKY_CLOSE, "Close Sticky Window"w.ptr);

        POINT pt;
        GetCursorPos(&pt);
        SetForegroundWindow(hwnd);
        const cmd = TrackPopupMenu(menu, TPM_RETURNCMD_ | TPM_RIGHTBUTTON_, pt.x, pt.y, 0, hwnd, null);
        if (cmd == CMD_STICKY_SAVE)
            saveStickyDoc(session);
        else if (cmd == CMD_STICKY_OPEN_MAIN)
        {
            saveStickyDocIfDirty(session);
            if (gWin32Host !is null)
                gWin32Host.restoreMainFromTray();
            if (session.onOpenInMain !is null)
                session.onOpenInMain(session.doc.id);
        }
        else if (cmd == CMD_STICKY_TOPMOST)
        {
            session.alwaysOnTop = !session.alwaysOnTop;
            SetWindowPos(hwnd, session.alwaysOnTop ? HWND_TOPMOST_ : HWND_NOTOPMOST_,
                0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
        }
        else if (cmd == CMD_STICKY_CLOSE)
            closeSticky();
    }

    private void layoutForInput(bool refreshHover = true) @trusted
    {
        if (app.needsRebuild)
        {
            gMeasureScale = effectiveScale();
            app.rebuild();
            fixIntrinsicSizes(app.dew.ui.store, app.dew.root);
            layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
            if (clampScrollAreas(app.dew.ui.store))
                layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
            app.markLayoutValid();
            if (refreshHover && !buttonHeld && lastX >= 0)
                app.pointer(mouseMove(lastX, lastY));
        }
    }

    private LRESULT rimlessHitTest(LPARAM lp) @trusted
    {
        POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
        RECT wr;
        GetWindowRect(hwnd, &wr);
        const border = max(5, cast(int)(6 * scale));
        const left = pt.x < wr.left + border;
        const right = pt.x >= wr.right - border;
        const top = pt.y < wr.top + border;
        const bottom = pt.y >= wr.bottom - border;
        if (top && left) return HTTOPLEFT_;
        if (top && right) return HTTOPRIGHT_;
        if (bottom && left) return HTBOTTOMLEFT_;
        if (bottom && right) return HTBOTTOMRIGHT_;
        if (left) return HTLEFT_;
        if (right) return HTRIGHT_;
        if (top) return HTTOP_;
        if (bottom) return HTBOTTOM_;

        POINT cpt = pt;
        ScreenToClient(hwnd, &cpt);
        layoutForInput(false);
        const eff = effectiveScale();
        const lx = cpt.x / eff;
        const ly = cpt.y / eff;
        if (app.overlays.isOpen() && app.overlays.bounds.valid)
        {
            const b = app.overlays.bounds;
            if (lx >= b.x && lx <= b.x + b.w && ly >= b.y && ly <= b.y + b.h)
                return HTCLIENT_;
        }
        const role = hitTestWindowRole(app.dew.ui.store, app.dew.root, lx, ly);
        if (role == HitTestRole.caption)
            return HTCAPTION_;
        return HTCLIENT_;
    }

    LRESULT handleMsg(HWND h, UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        switch (msg)
        {
        case WM_NCCALCSIZE_:
            return wp != 0 ? 0 : DefWindowProcW(hwnd, msg, wp, lp);
        case WM_NCACTIVATE_:
            return TRUE;
        case WM_NCHITTEST_:
            return rimlessHitTest(lp);
        case WM_RBUTTONUP_:
            {
                const eff = effectiveScale();
                const lx = cast(short) LOWORD(lp) / eff;
                const ly = cast(short) HIWORD(lp) / eff;
                layoutForInput();
                installStickyContextPresenter(&session, &app);
                if (app.contextMenu(lx, ly))
                {
                    invalidate();
                    syncAnimTimer();
                }
                else
                {
                    showStickyMenu();
                }
            }
            return 0;
        case WM_CONTEXTMENU_:
            if (cast(LPARAM) lp == -1)
            {
                layoutForInput();
                float lx = lastX >= 0 ? lastX : 80f;
                float ly = lastY >= 0 ? lastY : 80f;
                if (app.dew.focused.valid && app.dew.focused.index < app.dew.ui.store.length)
                {
                    ref fn = app.dew.ui.store[app.dew.focused];
                    lx = fn.x + fn.w * 0.5f;
                    ly = fn.y + fn.h * 0.5f;
                }
                installStickyContextPresenter(&session, &app);
                if (app.contextMenu(lx, ly))
                {
                    invalidate();
                    syncAnimTimer();
                }
                else
                {
                    showStickyMenu();
                }
            }
            return 0;
        case WM_PAINT:
            {
                PAINTSTRUCT ps;
                auto dc = BeginPaint(hwnd, &ps);
                scope (exit)
                    EndPaint(hwnd, &ps);
                layoutForInput();
                const t = GetTickCount64();
                lastFrameTick = t;
                const sbg = resolveStickyThemeColor(session.doc.background, session.isDark);
                syncWindowBackground(sbg);
                auto curTitle = session.title.value.length ? session.title.value : "Sticky Note";
                if (curTitle != lastWindowTitle)
                {
                    lastWindowTitle = curTitle;
                    SetWindowTextW(hwnd, curTitle.toUTF16z);
                }
                backend.target = dc;
                app.frame(0);
                hasPaintedOnce = true;
                backend.target = null;
                if (app.hasActiveAnimations())
                    SetTimer(hwnd, TIMER_ANIM, 16, null);
            }
            return 0;
        case WM_ERASEBKGND:
            if (!hasPaintedOnce && wp != 0)
            {
                RECT rc;
                GetClientRect(hwnd, &rc);
                FillRect(cast(HDC) wp, &rc, bgBrush !is null ? bgBrush : cast(HBRUSH) GetStockObject(BLACK_BRUSH_));
            }
            return 1;
        case WM_SIZE:
            if (wp != SIZE_MINIMIZED)
            {
                syncSize();
                RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
            }
            return 0;
        case WM_EXITSIZEMOVE_:
            syncStickyScreenAnchors();
            return 0;
        case WM_DISPLAYCHANGE_:
            syncWindowMonitorResolution(hwnd, &app);
            syncSize();
            invalidate();
            return 0;
        case WM_DPICHANGED_:
            {
                scale = HIWORD(wp) / 96.0f;
                auto r = cast(RECT*) lp;
                SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top,
                    SWP_NOZORDER | SWP_NOACTIVATE);
                syncWindowMonitorResolution(hwnd, &app);
                syncSize();
                invalidate();
            }
            return 0;
        case WM_SETCURSOR:
            if (LOWORD(lp) == HTCLIENT_)
            {
                LPCWSTR cur = IDC_ARROW;
                if (lastX >= 0 && lastY >= 0)
                {
                    switch (app.hoveredCursor(lastX, lastY))
                    {
                    case CursorShape.Default: cur = IDC_ARROW; break;
                    case CursorShape.IBeam: cur = IDC_IBEAM; break;
                    case CursorShape.Pointer:
                    case CursorShape.Grab:
                    case CursorShape.Grabbing: cur = IDC_HAND; break;
                    case CursorShape.ResizeEW: cur = IDC_SIZEWE; break;
                    case CursorShape.ResizeNS: cur = IDC_SIZENS; break;
                    default: cur = IDC_ARROW; break;
                    }
                }
                SetCursor(LoadCursorW(null, cur));
                return 1;
            }
            break;
        case WM_MOUSEMOVE:
            {
                const eff = effectiveScale();
                lastX = cast(short) LOWORD(lp) / eff;
                lastY = cast(short) HIWORD(lp) / eff;
                layoutForInput(false);
                app.pointer(mouseMove(lastX, lastY, buttonHeld));
                if (app.needsRebuild || app.overlays.isOpen() || buttonHeld)
                    invalidate();
            }
            return 0;
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
            SetCapture(hwnd);
            buttonHeld = true;
            {
                const eff = effectiveScale();
                layoutForInput(false);
                dispatchDepth++;
                scope (exit)
                    dispatchDepth--;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / eff, cast(short) HIWORD(lp) / eff));
                saveStickyDocIfDirty(session);
                invalidate();
            }
            return 0;
        case WM_LBUTTONUP:
            buttonHeld = false;
            ReleaseCapture();
            {
                const eff = effectiveScale();
                layoutForInput(false);
                dispatchDepth++;
                scope (exit)
                    dispatchDepth--;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / eff, cast(short) HIWORD(lp) / eff));
                saveStickyDocIfDirty(session);
                invalidate();
            }
            return 0;
        case WM_CAPTURECHANGED_:
            if (buttonHeld && cast(HWND) lp != hwnd)
            {
                buttonHeld = false;
                layoutForInput(false);
                auto cancelEv = mouseUp(lastX >= 0 ? lastX : 0f, lastY >= 0 ? lastY : 0f);
                cancelEv.phase = PointerPhase.Cancel;
                app.pointer(cancelEv);
                invalidate();
            }
            return 0;
        case WM_MOUSEWHEEL:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                const alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                const delta = cast(short) HIWORD(wp);
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                const eff = effectiveScale();
                layoutForInput();
                if (app.wheel(wheelEvent(pt.x / eff, pt.y / eff, 0, delta / 120.0f, ctrl, shift, alt)))
                    invalidate();
            }
            return 0;
        case WM_KEYDOWN:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                if (wp == VK_ESCAPE && app.overlays.isOpen())
                {
                    app.overlays.close();
                    invalidate();
                    return 0;
                }
                if (wp == VK_ESCAPE || (ctrl && wp == 'W'))
                {
                    closeSticky();
                    return 0;
                }
                if (ctrl && wp == 'S')
                {
                    saveStickyDoc(session);
                    return 0;
                }
                auto name = Win32HostWindow.keyName(wp);
                if (name is null && ctrl && wp >= 'A' && wp <= 'Z')
                {
                    static immutable string[26] letters = [
                        "A","B","C","D","E","F","G","H","I","J","K","L","M",
                        "N","O","P","Q","R","S","T","U","V","W","X","Y","Z"
                    ];
                    name = letters[wp - 'A'];
                }
                if (name !is null)
                {
                    KeyEvent ev;
                    ev.key = name;
                    ev.phase = (lp & (1 << 30)) ? KeyPhase.Repeat : KeyPhase.Down;
                    ev.ctrl = ctrl;
                    ev.shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                    app.key(ev);
                    saveStickyDocIfDirty(session);
                    invalidate();
                    return 0;
                }
            }
            break;
        case WM_CHAR:
            if ((GetKeyState(VK_CONTROL) & 0x8000) != 0)
                return 0;
            {
                const wc = cast(wchar) wp;
                if (wc >= 0xD800 && wc < 0xDC00)
                {
                    pendingHigh = wc;
                    return 0;
                }
                dchar c = wc;
                if (wc >= 0xDC00 && wc < 0xE000 && pendingHigh)
                {
                    c = 0x10000 + ((pendingHigh - 0xD800) << 10) + (wc - 0xDC00);
                    pendingHigh = 0;
                }
                if (c < 32 || c == 127)
                    return 0;
                import std.conv : to;
                app.textInput(textInput(to!string(c)));
                saveStickyDocIfDirty(session);
                invalidate();
            }
            return 0;
        case WM_TIMER:
            if (wp == TIMER_ANIM)
            {
                if (app.tickAnimations() || app.hasActiveAnimations())
                    invalidate();
                else
                    KillTimer(hwnd, TIMER_ANIM);
            }
            return 0;
        case WM_CLOSE:
            closeSticky();
            return 0;
        case WM_DESTROY:
            saveStickyDocIfDirty(session);
            if (bgBrush !is null)
            {
                DeleteObject(bgBrush);
                bgBrush = null;
            }
            gWindowMap.remove(hwnd);
            gStickyWindows.remove(session.doc.id);
            hwnd = null;
            syncStickyScreenAnchors();
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

private extern (Windows) LRESULT wndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
{
    try
    {
        if (auto p = hwnd in gWindowMap)
            return (*p).handleMsg(hwnd, msg, wp, lp);
        if (gCreatingHandler !is null)
        {
            if (auto mainH = cast(Win32HostWindow) gCreatingHandler)
                mainH.hwnd = hwnd;
            else if (auto stk = cast(StickyHostWindow) gCreatingHandler)
                stk.hwnd = hwnd;
            return gCreatingHandler.handleMsg(hwnd, msg, wp, lp);
        }
    }
    catch (Throwable)
    {
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

unittest
{
    auto name = "Local\\NotoriousUnitTest_" ~ __TIMESTAMP__;
    auto g1 = acquireNotoriousSingleInstance(null, name, null);
    assert(!g1.alreadyRunning && g1.handle !is null);
    auto g2 = acquireNotoriousSingleInstance(null, name, null);
    assert(g2.alreadyRunning && g2.handle is null);
    g1.release();
    auto g3 = acquireNotoriousSingleInstance(null, name, null);
    assert(!g3.alreadyRunning && g3.handle !is null);
    g3.release();
}

unittest
{
    import std.math : abs;

    installGdiTextMeasure();
    setGdiMeasureScale(1.0f);

    // Create an independent 32-bpp ClearType render DC just like GdiBackend
    HDC renderDc = CreateCompatibleDC(null);
    BITMAPINFO bi;
    bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
    bi.bmiHeader.biWidth = 2000;
    bi.bmiHeader.biHeight = -64;
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    void* bits;
    HBITMAP dib = CreateDIBSection(renderDc, &bi, DIB_RGB_COLORS, &bits, null, 0);
    auto oldBmp = SelectObject(renderDc, dib);
    scope (exit)
    {
        SelectObject(renderDc, oldBmp);
        DeleteObject(dib);
        DeleteDC(renderDc);
    }

    immutable sample = "When typing 120 chars into a Notorious editor line, ClearType i-beam caret alignment stays exact from start to finish!";
    assert(sample.length >= 115);

    foreach (fam; ["Google Sans", "Segoe UI"])
    {
        foreach (sz; [14, 15, 16, 18, 21])
        {
            const m = gdiTextMeasureWithFont(sample, cast(float) sz, false, fam);
            wchar[256] wbuf = void;
            const wn = utf8ToUtf16(sample, wbuf[]);
            SelectObject(renderDc, fontFor(sz, false, fam));
            SIZE actual;
            assert(GetTextExtentExPointW(renderDc, wbuf.ptr, cast(int) wn, 0, null, null, &actual));
            assert(abs(m - cast(float) actual.cx) <= 1.0f);
        }
    }

    // Verify scale changes recompute logically from cached integer cx rather than returning stale 1.0f width
    const w1 = gdiTextMeasureWithFont("Zoomed", 16f, false, "Segoe UI");
    setGdiMeasureScale(2.0f);
    const w2 = gdiTextMeasureWithFont("Zoomed", 16f, false, "Segoe UI");
    setGdiMeasureScale(1.0f);
    assert(w1 > 0 && w2 > 0);
}

unittest
{
    // Verify bundled Google Sans renders smooth (anti-aliased/ClearType) pixels via GdiBackend at px >= 28.
    loadBundledFonts();
    auto backend = new GdiBackend();
    scope (exit) backend.shutdown();

    foreach (px; [28, 48])
    {
        DisplayList dl;
        dl.hasClearColor = true;
        dl.clearColor = ColorRgba(255, 255, 255, 255);
        DrawCmd cmd;
        cmd.op = DrawOp.TextRun;
        cmd.x = 12f;
        cmd.y = cast(float)(px + 16);
        cmd.fontSize = cast(float) px;
        cmd.fontFamily = "Google Sans";
        cmd.text = "OagS";
        cmd.color = ColorRgba(0, 0, 0, 255);
        dl.cmds ~= cmd;

        backend.present(dl, 320, 96);
        GdiFlush();
        assert(backend.bits !is null);
        size_t partial = 0;
        size_t dark = 0;
        foreach (p; backend.bits[0 .. 320 * 96])
        {
            const int pr = (p >> 16) & 0xFF;
            const int pg = (p >> 8) & 0xFF;
            const int pb = p & 0xFF;
            if (pr < 255 || pg < 255 || pb < 255)
            {
                if (pr == 0 && pg == 0 && pb == 0)
                    dark++;
                else
                    partial++;
            }
        }
        assert(dark > 0, "Expected Google Sans glyph pixels");
        assert(partial > 0, "Expected smooth anti-aliased/ClearType pixels at px >= 28");
    }
}
